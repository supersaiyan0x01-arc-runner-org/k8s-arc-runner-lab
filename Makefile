# Makefile for the ARC lab.
# Everything is intentionally small so you can read it top to bottom.

SHELL := /bin/bash

# Optional local config. NEVER commit .env (it is gitignored).
-include .env
export

# ---------------------------------------------------------------------------
# Names and versions
# ---------------------------------------------------------------------------
CLUSTER             ?= arc-lab
ARC_VERSION         ?= 0.15.1
CONTROLLER_RELEASE  ?= arc
INSTALLATION_NAME   ?= arc-runner-set
ARC_SYSTEMS_NS      ?= arc-systems
ARC_RUNNERS_NS      ?= arc-runners
GITHUB_SECRET_NAME  ?= arc-github-auth
GITHUB_CONFIG_URL   ?= https://github.com/CHANGE_ME/CHANGE_ME

CONTROLLER_CHART := oci://ghcr.io/actions/actions-runner-controller-charts/gha-runner-scale-set-controller
SCALE_SET_CHART  := oci://ghcr.io/actions/actions-runner-controller-charts/gha-runner-scale-set

.PHONY: help doctor up down reset check-cluster controller secret scale-set install status watch \
        controller-logs listener-logs logs events validate uninstall clean destroy workflow

# ---------------------------------------------------------------------------
# Help
# ---------------------------------------------------------------------------
help:
	@echo "ARC lab - make targets"
	@echo ""
	@echo "  make doctor      Check tools, Docker, and .env"
	@echo "  make up          Create kind cluster '$(CLUSTER)'"
	@echo "  make install     up + controller + secret + scale set (the full lab)"
	@echo "  make controller  Install/upgrade the ARC controller (arc-systems)"
	@echo "  make secret      Create the GitHub auth Secret (arc-runners)"
	@echo "  make scale-set   Install/upgrade runner scale set '$(INSTALLATION_NAME)'"
	@echo "  make status      Helm releases, ARC objects, pods, secret keys"
	@echo "  make watch       Watch runner Pods appear and disappear"
	@echo "  make logs        Recent controller and listener logs"
	@echo "  make events      Recent events in $(ARC_RUNNERS_NS)"
	@echo "  make validate    Render charts offline (no cluster needed)"
	@echo "  make workflow    Print the runs-on label and workflow path"
	@echo "  make uninstall   Remove scale set + controller"
	@echo "  make clean       uninstall + delete ARC namespaces (keeps cluster)"
	@echo "  make down        Delete the kind cluster"
	@echo "  make reset       down + up (clean cluster)"
	@echo ""
	@echo "Config: $(GITHUB_CONFIG_URL)"
	@echo "runs-on label: $(INSTALLATION_NAME)"

# ---------------------------------------------------------------------------
# Pre-flight
# ---------------------------------------------------------------------------
doctor:
	@echo "=== Tools ==="
	@for t in docker kind kubectl helm; do \
		if command -v $$t >/dev/null 2>&1; then echo "  [ok]      $$t"; else echo "  [MISSING] $$t"; fi; \
	done
	@docker info >/dev/null 2>&1 && echo "  [ok]      Docker daemon" || echo "  [MISSING] Docker daemon"
	@echo ""
	@echo "=== Config ==="
	@if [ -f .env ]; then echo "  [ok]      .env exists"; else echo "  [todo]    cp .env.example .env"; fi
	@if echo "$(GITHUB_CONFIG_URL)" | grep -q CHANGE_ME; then \
		echo "  [todo]    set GITHUB_CONFIG_URL in .env"; \
	else \
		echo "  [ok]      GITHUB_CONFIG_URL=$(GITHUB_CONFIG_URL)"; \
	fi
	@if [ -n "$${GITHUB_APP_ID:-}" ]; then \
		echo "  [ok]      auth: GitHub App (app id $${GITHUB_APP_ID})"; \
	elif [ -n "$${GITHUB_TOKEN:-}" ]; then \
		echo "  [ok]      auth: PAT (token set)"; \
	else \
		echo "  [todo]    set GitHub App values or GITHUB_TOKEN in .env"; \
	fi

# ---------------------------------------------------------------------------
# Cluster
# ---------------------------------------------------------------------------
up:
	@if kind get clusters 2>/dev/null | grep -qx "$(CLUSTER)"; then \
		echo "Cluster '$(CLUSTER)' already exists."; \
	else \
		kind create cluster --name $(CLUSTER) --config kind/config.yaml; \
	fi
	kubectl config use-context kind-$(CLUSTER) >/dev/null
	@kubectl get nodes -o wide
	@echo ""
	@echo "Cluster '$(CLUSTER)' is ready."

down:
	-@kind delete cluster --name $(CLUSTER)

reset: down up

# Guard: refuse to install ARC into whatever cluster happens to be current.
check-cluster:
	@current=$$(kubectl config current-context 2>/dev/null || true); \
	if [ "$$current" != "kind-$(CLUSTER)" ]; then \
		echo "ERROR: current context is '$$current', expected 'kind-$(CLUSTER)'."; \
		echo "Run 'make up' first, or switch context with:"; \
		echo "  kubectl config use-context kind-$(CLUSTER)"; \
		exit 1; \
	fi

# ---------------------------------------------------------------------------
# ARC controller (operator + CRDs)
# ---------------------------------------------------------------------------
controller: check-cluster
	helm upgrade --install $(CONTROLLER_RELEASE) $(CONTROLLER_CHART) \
		--version $(ARC_VERSION) \
		--namespace $(ARC_SYSTEMS_NS) \
		--create-namespace \
		-f values/controller-values.yaml \
		--wait --timeout 5m
	@echo ""
	@echo "Controller installed. Checking CRDs:"
	@kubectl get crd | grep -E 'actions.github.com' || true

# ---------------------------------------------------------------------------
# GitHub authentication Secret
# ---------------------------------------------------------------------------
secret: check-cluster
	bash scripts/create-github-secret.sh

# Depends on controller + secret so the order is always correct.
scale-set: controller secret
	@if [ "$(GITHUB_CONFIG_URL)" = "https://github.com/CHANGE_ME/CHANGE_ME" ]; then \
		echo "ERROR: edit GITHUB_CONFIG_URL in .env first (copy .env.example if needed)."; \
		exit 1; \
	fi
	helm upgrade --install $(INSTALLATION_NAME) $(SCALE_SET_CHART) \
		--version $(ARC_VERSION) \
		--namespace $(ARC_RUNNERS_NS) \
		--create-namespace \
		-f values/runner-scale-set.yaml \
		--set-string githubConfigUrl="$(GITHUB_CONFIG_URL)" \
		--set-string githubConfigSecret="$(GITHUB_SECRET_NAME)" \
		--set-string controllerServiceAccount.namespace="$(ARC_SYSTEMS_NS)" \
		--set-string controllerServiceAccount.name="$(CONTROLLER_RELEASE)-gha-rs-controller" \
		--timeout 5m
	@echo ""
	@echo "Scale set '$(INSTALLATION_NAME)' requested."
	@echo "Use  runs-on: $(INSTALLATION_NAME)  in your workflow."

# Full install. Dependencies guarantee the order.
install: up scale-set

# ---------------------------------------------------------------------------
# Observability of the lab itself
# ---------------------------------------------------------------------------
status: 
	@echo "=== Helm releases ==="
	@helm list -A
	@echo ""
	@echo "=== Controller pods ($(ARC_SYSTEMS_NS)) ==="
	@kubectl -n $(ARC_SYSTEMS_NS) get pods -o wide 2>/dev/null || echo "  not installed yet"
	@echo ""
	@echo "=== AutoscalingRunnerSet ($(ARC_RUNNERS_NS)) ==="
	@kubectl get autoscalingrunnersets -n $(ARC_RUNNERS_NS) 2>/dev/null || echo "  none yet"
	@echo ""
	@echo "=== EphemeralRunnerSets ($(ARC_RUNNERS_NS)) ==="
	@kubectl get ephemeralrunnersets -n $(ARC_RUNNERS_NS) 2>/dev/null || echo "  none yet"
	@echo ""
	@echo "=== Runner pods ($(ARC_RUNNERS_NS)) ==="
	@kubectl -n $(ARC_RUNNERS_NS) get pods -o wide 2>/dev/null || echo "  none yet"
	@echo ""
	@echo "=== Secret keys ($(GITHUB_SECRET_NAME)) ==="
	@kubectl -n $(ARC_RUNNERS_NS) describe secret $(GITHUB_SECRET_NAME) 2>/dev/null | grep -E '^  [a-z_]+:' || echo "  secret not found"
	@echo ""
	@echo "Next: use  runs-on: $(INSTALLATION_NAME)  and run a workflow."

watch:
	kubectl -n $(ARC_RUNNERS_NS) get pods -o wide --watch

controller-logs:
	-kubectl -n $(ARC_SYSTEMS_NS) logs deploy/$(CONTROLLER_RELEASE)-gha-rs-controller --tail=100

listener-logs:
	@pod=$$(kubectl -n $(ARC_RUNNERS_NS) get pods -o name 2>/dev/null | grep -m1 listener || true); \
	if [ -n "$$pod" ]; then \
		kubectl -n $(ARC_RUNNERS_NS) logs "$$pod" --tail=100; \
	else \
		echo "No listener Pod yet. Run 'make status' first."; \
	fi

logs: controller-logs listener-logs

events:
	-kubectl -n $(ARC_RUNNERS_NS) get events --sort-by=.lastTimestamp | tail -30

# Render charts without a cluster. Good for checking edits.
validate:
	helm template test-controller $(CONTROLLER_CHART) \
		--version $(ARC_VERSION) \
		-f values/controller-values.yaml >/dev/null
	helm template test-scale-set $(SCALE_SET_CHART) \
		--version $(ARC_VERSION) \
		--namespace $(ARC_RUNNERS_NS) \
		-f values/runner-scale-set.yaml \
		--set-string githubConfigUrl="https://github.com/example/example" \
		--set-string githubConfigSecret=$(GITHUB_SECRET_NAME) \
		--set-string controllerServiceAccount.namespace="$(ARC_SYSTEMS_NS)" \
		--set-string controllerServiceAccount.name="$(CONTROLLER_RELEASE)-gha-rs-controller" >/dev/null
	@echo "Both charts render successfully."

workflow:
	@echo "Workflow file: .github/workflows/arc-smoke-test.yaml"
	@echo "Use this label:"
	@echo ""
	@echo "  runs-on: $(INSTALLATION_NAME)"
	@echo ""
	@echo "Change INSTALLATION_NAME in .env if you want a different label."

# ---------------------------------------------------------------------------
# Cleanup
# ---------------------------------------------------------------------------
uninstall:
	-helm uninstall $(INSTALLATION_NAME) -n $(ARC_RUNNERS_NS) --ignore-not-found
	-helm uninstall $(CONTROLLER_RELEASE) -n $(ARC_SYSTEMS_NS) --ignore-not-found

clean: uninstall
	-kubectl delete namespace $(ARC_RUNNERS_NS) --ignore-not-found
	-kubectl delete namespace $(ARC_SYSTEMS_NS) --ignore-not-found
	@echo "ARC removed. The kind cluster is still running."

destroy: down

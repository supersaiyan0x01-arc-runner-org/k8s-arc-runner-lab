# 03 - IaC and ARC: what is what

> Time: ~15 minutes | Read after you have a working lab

## Short answer

ARC is **not** Infrastructure as Code. It is a Kubernetes **workload** that runs CI jobs.

But the way you install and configure it is declarative and can absolutely be IaC:

| Thing | Is it IaC? | Why |
|-------|------------|-----|
| Terraform module creating the kind or EKS cluster | Yes | infrastructure |
| Helm chart installing the ARC controller | Yes | declarative package of resources |
| Terraform `helm_release` doing the same | Yes | same thing, different tool |
| `AutoscalingRunnerSet` CR | Yes | desired state for the operator |
| Runner Pods created per job | No | runtime objects, reconciled by the controller |
| `.github/workflows/*.yml` | Pipeline as code | not infrastructure |

The mental model is the same one from the Kubernetes course:

> You write down what you want. A controller keeps reality matching it.

For ARC, the "wanted" thing is: *"this GitHub URL should have a scale set with these labels and these min/max runners."* The controller creates listeners and deletes runner Pods to make that true. Terraform is not involved at that layer.

## Where IaC stops and runtime begins

```
Terraform / Helm                         ARC controller (runtime)
─────────────────                        ────────────────────────
cluster, namespaces, CRDs         ──▶    watches CRs
controller Deployment             ──▶    creates listener Pod
AutoscalingRunnerSet CR           ──▶    creates EphemeralRunnerSet
secret reference (Vault -> ESO)   ──▶    creates/deletes runner Pods
                                          │
                                          └─ Terraform never sees these Pods
```

If you put the runner Pods in Terraform, you would fight the controller: it would delete them after each job. **Do not manage runtime children with IaC.** Manage the desired-state parent.

## Same pattern as your other labs

Your `cdc_observability_platform` and `k8s-otel-observability-lab` already use this shape:

```
01-cluster        -> kind cluster
02-security       -> Vault + External Secrets Operator
03-...            -> Helm releases for the workload
04-...            -> more Helm releases that depend on earlier outputs
```

An ARC version would look like:

```
live/local-kind/
├── 01-cluster/            kind cluster (or reuse an existing one)
├── 02-arc-controller/     helm_release: gha-runner-scale-set-controller
├── 03-github-auth/        Vault + ESO -> Secret arc-github-auth
└── 04-runner-scale-set/   helm_release: gha-runner-scale-set
```

`04` depends on `02` (controller CRDs) and `03` (secret), exactly like your other layers.

## A Terraform sketch

This is illustrative, not applied by the lab. Helm provider syntax for OCI charts varies by provider version, so check the provider docs for your version.

```hcl
resource "helm_release" "arc_controller" {
  name             = "arc"
  namespace        = "arc-systems"
  create_namespace = true

  repository = "oci://ghcr.io/actions/actions-runner-controller-charts"
  chart      = "gha-runner-scale-set-controller"
  version    = "0.15.1"

  values = [file("${path.module}/controller-values.yaml")]
}

resource "helm_release" "arc_runner_set" {
  name             = "arc-runner-set"
  namespace        = "arc-runners"
  create_namespace = true

  repository = "oci://ghcr.io/actions/actions-runner-controller-charts"
  chart      = "gha-runner-scale-set"
  version    = "0.15.1"

  values = [file("${path.module}/runner-scale-set-values.yaml")]

  set {
    name  = "githubConfigUrl"
    value = "https://github.com/my-org/my-repo"
  }
  set {
    name  = "githubConfigSecret"
    value = "arc-github-auth"
  }

  # Also depends on the GitHub auth Secret from your security layer
  # (External Secrets -> arc-github-auth). The Secret is referenced by name.
  depends_on = [helm_release.arc_controller]
}
```

The important part is not the exact syntax. It is the dependency graph:

```
cluster -> controller (CRDs) -> secret -> scale set
```

## Secrets: do not put the GitHub key in Terraform

The GitHub App private key is a real credential. In a production-style setup:

1. Store the PEM / PAT in **Vault**.
2. Use **External Secrets Operator** to sync it into `arc-runners` as `arc-github-auth`.
3. Reference the Secret by name in the scale set values.

That is exactly your `02-security` layer pattern. Benefits:

- the key is never in Terraform state
- rotation happens in Vault
- RBAC controls who can read it

A Kubernetes Secret created with `kubectl` (this lab) is fine for learning, but it is only base64-encoded.

## What Terraform can and cannot manage on GitHub

| GitHub thing | Terraform provider? |
|--------------|---------------------|
| Repository settings, branch protection | yes (GitHub provider) |
| Actions secrets/variables | yes |
| Environments | yes |
| GitHub App creation / private key | no - manual UI |
| GitHub App installation ID | manual (or API) |
| Organization runner groups | partially (API-dependent) |
| Runner scale set registration | done by ARC controller, not Terraform |

So a realistic pipeline is:

```
manual: create + install GitHub App, save key in Vault
Terraform: cluster, ESO secret, ARC controller, scale set
ARC: runner registration + ephemeral Pods
GitHub: schedules jobs
```

## Workflow YAML is not infrastructure

A workflow describes **what CI should do**. It is code, and it is versioned, but it is not infrastructure:

```yaml
jobs:
  build:
    runs-on: arc-runner-set
```

The infrastructure (runner scale set, controller, secret, cluster) exists independently. If the workflow is wrong, no amount of Terraform fixes it; if the infra is wrong, the job just queues.

## Your next exercise

Once this lab works, convert it:

1. Move `controller-values.yaml` and `runner-scale-set.yaml` into modules.
2. Replace `make controller` / `make scale-set` with `helm_release` resources.
3. Move the GitHub credential to Vault + ESO.
4. Add Terragrunt layers `01` → `04` like your other repos.
5. Keep the Makefile only for `plan`/`apply`/`destroy` and credential checks.

That is the point where "ARC on Kubernetes" becomes "ARC as a platform you operate."

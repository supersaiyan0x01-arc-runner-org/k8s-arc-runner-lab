# 06 - Exercises: make it break, then explain why

> Do these after `make install` and one successful smoke-test run.

Each exercise has a goal, commands, and what to observe. Write one sentence in your notes about *why* it happened.

---

## 1. Break the label

Change your workflow:

```yaml
runs-on: arc-runner-set-typo
```

Run it. Then:

```bash
make watch
kubectl get autoscalingrunnersets -n arc-runners
```

**Observe:** the job stays queued, no runner Pod appears. The listener never sees a match because GitHub routes by label.

Fix it back to `arc-runner-set`.

Lesson: `runs-on` is a router key, not documentation.

---

## 2. Warm capacity vs scale-to-zero

In `values/runner-scale-set.yaml`:

```yaml
minRunners: 1
```

```bash
make scale-set
make watch
```

**Observe:** an idle runner Pod exists *before* any job. Trigger a job; it starts faster.

Set it back to `0`, `make scale-set`, and watch the idle runner disappear.

Lesson: `minRunners` trades money/RAM for startup latency.

---

## 3. Watch the whole chain

You need two terminals.

Terminal A:

```bash
kubectl get pods -n arc-runners -w
```

Terminal B:

```bash
kubectl get ephemeralrunnersets -n arc-runners -w
kubectl get ephemeralrunners -n arc-runners -w
```

Trigger the workflow.

**Observe:** the chain

```
AutoscalingRunnerSet -> EphemeralRunnerSet -> EphemeralRunner -> Pod
```

appears, then unwinds after the job.

Lesson: this is the operator pattern in motion.

---

## 4. Kill the listener

```bash
kubectl -n arc-runners get pods -o name | grep listener
kubectl -n arc-runners delete pod <that-pod>
```

**Observe:** the controller recreates it within seconds. A new long-poll connection is established. Queued jobs still run once it is back.

Lesson: the listener is a replaceable child, not a pet.

---

## 5. Add a custom label

In values:

```yaml
scaleSetLabels:
  - arc-lab
```

```bash
make scale-set
```

Use both labels in workflows:

```yaml
runs-on: arc-lab
# or
runs-on: [self-hosted, arc-lab]
```

**Observe:** jobs route to the same scale set. The scale set name still works too.

Lesson: labels are the routing API. Keep them deliberate and documented.

---

## 6. Break authentication on purpose

Temporarily corrupt the Secret:

```bash
# edit .env, put an obviously wrong GITHUB_TOKEN or App ID
make secret
kubectl -n arc-runners get pods -o name | grep listener | xargs -r kubectl -n arc-runners delete
make listener-logs
```

**Observe:** `401` or `403` in the listener logs, and jobs stop matching.

Restore `.env`, `make secret`, delete the listener again, and confirm jobs work.

Lesson: auth failures show up in the listener, not in the runner.

---

## 7. Docker-in-Docker (only if you accept the risk)

In values:

```yaml
containerMode:
  type: dind
```

```bash
make scale-set
```

Enable the `docker-check` job in `.github/workflows/arc-smoke-test.yaml` (uncomment it) and run it.

**Observe:** a privileged `dind` sidecar in the runner Pod, and `docker run hello-world` succeeding.

Then read `docs/05-security-and-cost.md` again and decide whether you would allow this in a shared cluster.

---

## 8. Custom runner image

The stock image is minimal. Build one with your tools:

```dockerfile
FROM ghcr.io/actions/actions-runner:latest
USER root
RUN apt-get update && apt-get install -y curl jq && rm -rf /var/lib/apt/lists/*
USER runner
# Keep the entrypoint at /home/runner/run.sh - ARC relies on it.
```

Push it to a registry, then in values:

```yaml
template:
  spec:
    containers:
      - name: runner
        image: your-registry/actions-runner-tools:1.0.0
        command: ["/home/runner/run.sh"]
```

Update resources as needed and `make scale-set`.

Lesson: the runner image is part of your CI supply chain. Pin and scan it.

---

## 9. Cleanup challenge

Remove ARC without deleting the cluster:

```bash
make clean
kubectl get namespaces
kubectl get crd | grep actions.github.com
```

Then reinstall:

```bash
make install
```

**Observe:** CRDs remain after uninstall (Helm does not delete them). The lab still works because they are cluster-scoped definitions, not workloads.

Lesson: CRDs outlive releases. Upgrades and cleanup need to think about them.

---

## When you finish

Explain these out loud without notes:

1. Why no runner Pod exists when idle.
2. Who creates the listener, and who creates the runner Pod.
3. Why the job queues when the label is wrong.
4. What is in Terraform state and what is not.
5. Why a public repo changes the threat model.

If you can do that, you understand ARC, not just this lab.

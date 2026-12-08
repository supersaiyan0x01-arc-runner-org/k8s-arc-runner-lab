# 02 - How ARC works

> Time: ~25 minutes | You should read this before your first job

## The cast

| Component | Where | What it does |
|-----------|-------|--------------|
| **ARC controller** | Deployment in `arc-systems` | The operator. Watches ARC CRDs and creates listeners and runner Pods. It does not run jobs. |
| **AutoscalingRunnerSet** | CR in `arc-runners` | Desired state: "a scale set named X belongs to GitHub URL Y, with min/max runners." Created by the runner scale set Helm chart. |
| **AutoscalingListener** | CR in `arc-runners` | Desired state for the listener Pod. Created by the controller. |
| **Listener Pod** | Pod in `arc-runners` | Long-polls GitHub for "job available" messages and scales the runner set. |
| **EphemeralRunnerSet** | CR in `arc-runners` | Keeps the requested number of runner Pods. Created by the controller. |
| **EphemeralRunner** | CR in `arc-runners` | One runner instance. The controller requests a JIT token for it. |
| **Runner Pod** | Pod in `arc-runners` | Registers with GitHub using the JIT token, runs exactly one job, then is deleted. |

The chain:

```
Helm chart
   └── AutoscalingRunnerSet
          └── AutoscalingListener  -> Listener Pod
          └── EphemeralRunnerSet   -> EphemeralRunner(s)
                                        └── Runner Pod(s)
```

## The job lifecycle

```mermaid
sequenceDiagram
    participant Dev as You
    participant GH as GitHub Actions
    participant L as Listener Pod
    participant C as ARC Controller
    participant K as Kubernetes API
    participant R as Runner Pod

    L->>GH: HTTPS long-poll (authenticated)
    Dev->>GH: workflow queued (runs-on: arc-runner-set)
    GH-->>L: Job Available
    L->>K: patch EphemeralRunnerSet desired replicas
    C->>GH: request JIT runner token
    C->>K: create EphemeralRunner + Pod
    R->>GH: register with JIT token
    GH-->>R: job details
    R->>GH: logs + status during the job
    R->>K: job done; runner exits
    C->>K: delete the runner Pod
```

Numbered version:

1. Helm installs the controller and the runner scale set.
2. The controller creates the listener Pod.
3. The listener authenticates to GitHub and opens a long-poll connection.
4. A workflow with `runs-on: <scale-set-name>` queues a job.
5. GitHub tells the listener a job is available.
6. The listener patches the `EphemeralRunnerSet` so Kubernetes creates a runner.
7. The controller asks GitHub for a JIT token for that runner.
8. The runner Pod starts, registers with the token, and receives the job.
9. The runner streams logs/status to GitHub.
10. When the job finishes, the runner exits.
11. The controller deletes the Pod. Nothing persists inside it.

There is **no inbound connection** to your cluster. That is why ARC works behind NAT and on a laptop.

## Why "ephemeral" matters

Each job gets a fresh Pod and a fresh workspace. That gives you:

- no leftover files between jobs
- no long-lived runner registration to clean up
- a crash does not poison the next job

But it also means:

- tools must be in the runner image (or installed by your workflow)
- caches must use `actions/cache`, artifacts, or your own object storage
- jobs start slower than a warm, always-on runner

## minRunners and maxRunners

`values/runner-scale-set.yaml` uses:

```yaml
minRunners: 0
maxRunners: 2
```

- `minRunners: 0` → scale to zero when idle. First job waits for a Pod to start.
- `maxRunners: 2` → at most two jobs run concurrently; extra jobs queue.
- `minRunners: 1` → one warm runner always running (costs resources even when idle).

The controller creates `minRunners + assigned jobs` runners, capped at `maxRunners`.

## Which label does `runs-on` use?

By default, the **Helm release name** is the runner scale set name and the label:

```yaml
runs-on: arc-runner-set
```

Ways to change it:

- Set `runnerScaleSetName` in values (and use that in workflows).
- Add extra labels with `scaleSetLabels` and use them in `runs-on`.

A mismatch is silent: the job just stays **Queued** and no Pod appears. Check the exact name:

```bash
kubectl get autoscalingrunnersets -n arc-runners
```

## What the runner can and cannot do

Inside a job you get:

- a workspace (`$GITHUB_WORKSPACE`)
- the normal `GITHUB_TOKEN` for the repository
- network access from the Pod
- whatever tools are in the runner image

You do **not** automatically get:

- Docker (unless you enable `containerMode: dind` or Kubernetes mode)
- cluster admin rights
- persistent disk between jobs

The runner Pod uses the `no-permission` ServiceAccount by default. It can reach cluster services over the network, but it has no Kubernetes API permissions. Keep it that way.

## What to observe

```bash
# The desired state
kubectl get autoscalingrunnersets -n arc-runners -o yaml

# The listener
kubectl get pods -n arc-runners
kubectl logs -n arc-runners <listener-pod> --tail=100

# During a job
kubectl get ephemeralrunnersets -n arc-runners
kubectl get ephemeralrunners -n arc-runners
kubectl get pods -n arc-runners -w

# The controller's brain
kubectl -n arc-systems logs deploy/arc-gha-rs-controller --tail=100

# CRD types
kubectl api-resources --api-group=actions.github.com
```

Or use the Makefile:

```bash
make status
make watch
make logs
```

## What ARC is not

- Not a CI server. GitHub still schedules and stores workflows; ARC only runs the job.
- Not a sandbox. A job is code with network access to your cluster.
- Not a way to avoid container images. Runner Pods are still Pods with resource requests.
- Not "free". The compute is yours, and it runs 24/7 unless you scale the cluster itself.

## Next

- [03 - IaC and ARC](03-iac-and-arc.md)
- [04 - Troubleshooting](04-troubleshooting.md)
- [06 - Exercises](06-exercises.md)

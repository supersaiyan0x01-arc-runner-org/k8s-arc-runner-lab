# 04 - Troubleshooting

> Start here when a job is queued forever or a Pod looks unhappy.

## First three commands

```bash
make status     # Helm releases, ARC objects, pods, secret keys
make logs       # controller + listener logs
make events     # recent events in arc-runners
```

If `make status` shows no listener Pod, the problem is before any job can run.

## Symptom table

| Symptom | Most likely cause | Start here |
|---------|-------------------|------------|
| Job stays **Queued** forever | `runs-on` does not match the scale set | `kubectl get autoscalingrunnersets -n arc-runners` |
| No listener Pod | controller not working, bad CRD, no scale set | controller logs, `kubectl get crd \| grep actions` |
| Listener CrashLoop | bad Secret, bad GitHub URL, auth error | listener logs |
| Runner Pod `Pending` | no node capacity / taints / requests too big | `kubectl describe pod -n arc-runners <pod>` |
| Runner Pod `ImagePullBackOff` | image name or network | `kubectl describe pod` |
| Runner starts then exits | job failed or runner registration failed | runner Pod logs + GitHub run logs |
| Docker step fails | no Docker daemon in runner | values: `containerMode` |
| Helm install fails | release names/namespace mismatch, CRDs missing | `helm status`, `helm history` |
| Everything worked before, now queued | cluster/WSL asleep, listener restarted | `make status` |

---

## 1. Job queued, no runner Pod appears

### a. Does the label match exactly?

Workflow:

```yaml
runs-on: arc-runner-set
```

Scale set:

```bash
kubectl get autoscalingrunnersets -n arc-runners
```

The name must match. It is the Helm release name by default (or `runnerScaleSetName` if set). It is case-sensitive.

### b. Is the listener connected?

```bash
kubectl -n arc-runners get pods
kubectl -n arc-runners logs <listener-pod> --tail=100
```

Look for authentication errors or connection problems.

### c. Does GitHub see the scale set?

Repository: **Settings -> Actions -> Runners**
Organization: **Settings -> Actions -> Runners**

You should see a runner scale set / runner group entry. If not, the controller failed to register it; check the listener and controller logs.

### d. Is the job actually targeted at self-hosted runners?

A job with `runs-on: ubuntu-latest` goes to GitHub-hosted runners. Only `runs-on: <your-scale-set>` uses ARC.

---

## 2. Authentication errors

Listener logs often contain the clearest message.

### `401 Unauthorized`

- App ID and installation ID mixed up
- wrong private key
- revoked/expired PAT
- Secret in the wrong namespace (must be `arc-runners`)

### `403 Forbidden`

- GitHub App missing permissions
  - Repository runners: Administration read/write + Metadata read
  - Organization runners: Self-hosted runners read/write
- App not installed on the org/repo
- PAT missing `repo` (repo runners) or `admin:org` (org runners)

### Fix and reload

```bash
make secret
kubectl -n arc-runners get pods -o name | grep listener | xargs -r kubectl -n arc-runners delete
```

The controller recreates the listener with the new Secret.

Verify keys (not values):

```bash
kubectl -n arc-runners describe secret arc-github-auth
```

---

## 3. No listener Pod at all

```bash
kubectl -n arc-systems get pods
kubectl -n arc-systems logs deploy/arc-gha-rs-controller --tail=200
kubectl get autoscalingrunnersets -n arc-runners
```

Common causes:

- controller not installed (Helm failed)
- CRDs not installed / stale
- scale set chart failed because the Secret did not exist
- controller cannot reach the Kubernetes API

If CRDs are missing:

```bash
kubectl get crd | grep actions.github.com
make uninstall
make install
```

For a learning cluster, a clean reinstall is usually faster than forensic debugging.

---

## 4. Runner Pod problems

### Pending

```bash
kubectl -n arc-runners get pods -o wide
kubectl -n arc-runners describe pod <runner-pod>
```

Look at Events:

- `insufficient cpu/memory` → lower runner requests or add capacity
- `untolerated taint` → runner template needs a toleration (only if you tainted nodes)
- `node(s) didn't match` → nodeSelector/affinity in a custom template

### ImagePullBackOff

The runner image cannot be pulled:

```bash
kubectl -n arc-runners describe pod <runner-pod> | grep -A5 Events
```

Check image name/tag and network access to `ghcr.io`.

### Starts then exits quickly

```bash
kubectl -n arc-runners logs <runner-pod>
kubectl -n arc-runners get ephemeralrunners
kubectl -n arc-runners describe ephemeralrunner <name>
```

The job may have failed (check the GitHub run log), or the runner could not register (auth problem).

---

## 5. Docker steps fail

Symptom:

```
Cannot connect to the Docker daemon at unix:///var/run/docker.sock
```

The stock runner image does not run a Docker daemon. Options:

1. **Do not use Docker in this lab.** The smoke test does not need it.
2. Enable Docker-in-Docker in `values/runner-scale-set.yaml`:

```yaml
containerMode:
  type: dind
```

Then reinstall:

```bash
make scale-set
```

This adds a privileged sidecar. It is convenient and risky. Read [05 - Security and cost](05-security-and-cost.md) first.

3. Build images without a daemon (BuildKit rootless, kaniko) or use `containerMode.type: kubernetes`.

---

## 6. Helm / upgrade problems

Check:

```bash
helm list -A
helm status arc-runner-set -n arc-runners
helm history arc-runner-set -n arc-runners
```

Common issues:

- `githubConfigSecret` points to a Secret that does not exist
- `githubConfigUrl` still contains `CHANGE_ME`
- release installed in a different namespace than expected
- two scale sets with the same runner scale set name in GitHub

### CRDs on upgrade

Helm does not upgrade CRDs placed in a chart's `crds/` directory automatically. If you bump `ARC_VERSION` and the controller behaves strangely, read the ARC release notes and consider updating the CRDs or reinstalling the lab.

For this kind lab, the clean path is:

```bash
make clean
make install
```

---

## 7. Cluster / WSL issues

The kind cluster lives inside Docker. If Docker or WSL shuts down:

- the listener stops
- GitHub jobs stay queued
- no runner Pods appear

This is expected. A laptop is not an always-on CI service. Bring the cluster back with:

```bash
make up
# if the release objects are gone, run:
make install
```

---

## 8. Inspect like a pro

```bash
# What does the desired state say?
kubectl -n arc-runners get autoscalingrunnerset arc-runner-set -o yaml

# What children exist?
kubectl -n arc-runners get autoscalinglisteners
kubectl -n arc-runners get ephemeralrunnersets
kubectl -n arc-runners get ephemeralrunners

# Events are facts
kubectl -n arc-runners get events --sort-by=.lastTimestamp | tail -30

# Controller and listener logs
make logs

# Secret keys (never values)
kubectl -n arc-runners describe secret arc-github-auth
```

If you are still stuck, capture:

```bash
make status > debug.txt
make logs >> debug.txt
kubectl -n arc-runners get events --sort-by=.lastTimestamp >> debug.txt
```

Remove anything sensitive before sharing.

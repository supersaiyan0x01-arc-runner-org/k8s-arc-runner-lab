# k8s-arc-runner-lab

A hands-on lab for running **GitHub Actions self-hosted runners on Kubernetes** with **Actions Runner Controller (ARC)**.

This lab uses plain Helm + a Makefile so you can see every moving part before hiding it behind Terraform later. Comments in the values files and scripts explain *why*, not just *what*.

> If you already did the `k8s-dojo` course: this is the "CRDs + operator + autoscaling" chapter applied to a real product.

---

## What you are building

![ARC on Kubernetes architecture](docs/architecture.svg)

Plain-text version, if your viewer does not render images:

```text
Helm
 ├─ installs ARC controller (arc-systems)
 └─ installs AutoscalingRunnerSet (arc-runners)
        │
        ├─ controller creates Listener Pod  <──long-poll──  GitHub Actions
        ├─ controller creates EphemeralRunnerSet
        │        └─ Runner Pod (one job, then deleted)  <──job/logs──  GitHub
        └─ controller reconciles the desired state
```

**In one sentence:** Helm creates a controller and a runner scale set; the controller creates a listener Pod; the listener hears about queued GitHub jobs and tells Kubernetes to create one ephemeral runner Pod per job.

No inbound webhooks. No permanent runner VMs. Scale-to-zero is allowed.

---

## Repo layout

| Path | What it is |
|------|------------|
| `Makefile` | The lab lifecycle: cluster → controller → secret → scale set → status |
| `.env.example` | Copy to `.env`, fill in GitHub URL + auth |
| `kind/config.yaml` | Small local kind cluster (1 control-plane + 1 worker) |
| `values/controller-values.yaml` | Settings for the ARC controller chart |
| `values/runner-scale-set.yaml` | Settings for one runner scale set (heavily commented) |
| `scripts/create-github-secret.sh` | Creates the Kubernetes Secret for GitHub auth (App or PAT) |
| `.github/workflows/arc-smoke-test.yaml` | A workflow template that runs on your ARC runners |
| `docs/00-prerequisites.md` | Tools, resources, accounts |
| `docs/01-github-auth.md` | GitHub App vs PAT, step by step |
| `docs/02-how-arc-works.md` | The full lifecycle, object by object |
| `docs/03-iac-and-arc.md` | How this relates to Terraform/Terragrunt and IaC |
| `docs/04-troubleshooting.md` | Jobs queued, auth errors, pods failing |
| `docs/05-security-and-cost.md` | Public repo danger, Docker mode risk, when not to self-host |
| `docs/06-exercises.md` | Nine deliberate break-it exercises with expected observations |

---

## Requirements

- Docker running (WSL2 + Docker Desktop is fine)
- `kind`, `kubectl`, `helm` (same tools as your other labs)
- A GitHub repository (or organization) to attach runners to
- Network egress to `github.com`, `api.github.com`, and `ghcr.io`
- ~4 GB RAM free for the kind cluster and a couple of runner Pods

Run:

```bash
make doctor
```

---

## Quick start

### 1. Configure

```bash
cp .env.example .env
# edit .env
```

Minimum:

```dotenv
GITHUB_CONFIG_URL=https://github.com/YOUR_NAME/YOUR_REPO
```

Then choose **one** auth method:

- **GitHub App** (recommended): org-owned app → `GITHUB_APP_ID`, `GITHUB_APP_INSTALLATION_ID`, `GITHUB_APP_PRIVATE_KEY_PATH`
- **PAT classic** (fastest for a personal repo): `GITHUB_TOKEN=ghp_...`

Details: [docs/01-github-auth.md](docs/01-github-auth.md). Do **not** commit `.env` or the `.pem` key; they are already in `.gitignore`.

### 2. Build the lab

```bash
make install
```

This runs, in order:

1. `make up` – create the kind cluster `arc-lab`
2. `make controller` – install the ARC controller into `arc-systems`
3. `make secret` – create `arc-github-auth` in `arc-runners`
4. `make scale-set` – install one runner scale set (release name `arc-runner-set`)

### 3. Check it

```bash
make status
```

You should see:

- controller Pod `Running` in `arc-systems`
- listener Pod `<release>-...-listener` `Running` in `arc-runners`
- an `AutoscalingRunnerSet` named `arc-runner-set`
- zero runner Pods (because `minRunners: 0` – they appear only for jobs)

### 4. Run a job

Put this repo on GitHub (the workflow is already in `.github/workflows/arc-smoke-test.yaml`), or copy that file to any repo registered in `GITHUB_CONFIG_URL`.

Then: **Actions → ARC smoke test → Run workflow**.

Watch runners appear and disappear:

```bash
make watch
```

And verify the runner is ephemeral: after the job, the Pod is deleted.

Once that works, do [docs/06-exercises.md](docs/06-exercises.md): break the label, add warm capacity, kill the listener, enable Docker-in-Docker, and watch the whole CRD chain.

---

## How the pieces fit together

| Piece | Namespace | Created by | Job |
|-------|-----------|------------|-----|
| `gha-runner-scale-set-controller` Deployment | `arc-systems` | `make controller` | Watches CRDs and reconciles listeners/runners |
| `AutoscalingRunnerSet` | `arc-runners` | runner scale set chart | Desired state: "this scale set belongs to this GitHub URL" |
| listener Pod | `arc-runners` | controller | Long-polls GitHub for jobs, scales the runner set |
| `EphemeralRunnerSet` | `arc-runners` | controller | Keeps the requested number of runner Pods |
| runner Pod | `arc-runners` | controller | Registers with a JIT token, runs exactly one job, dies |

Full walkthrough: [docs/02-how-arc-works.md](docs/02-how-arc-works.md).

---

## Make targets

```text
make doctor       Check tools and .env
make up           Create the kind cluster
make install      Cluster + controller + secret + scale set
make status       Show Helm releases, ARC objects, pods, secret keys
make watch        Watch runner pods appear per job
make logs         Recent controller + listener logs
make events       Recent events in arc-runners
make validate     Render both Helm charts offline (no cluster needed)
make uninstall    Remove the scale set and controller
make clean        Uninstall + delete ARC namespaces (keep the cluster)
make down         Delete the whole kind cluster
make reset        Recreate the cluster from scratch
```

`make install` is idempotent: it uses `helm upgrade --install`, so you can re-run it after changing values.

---

## The one thing to remember

`runs-on` must match the **runner scale set name**, which defaults to the **Helm release name**:

```yaml
runs-on: arc-runner-set
```

If you change `INSTALLATION_NAME` in `.env`, update your workflows (or set `runnerScaleSetName: ""` and rely on the release name). A mismatch means the job queues forever and no runner appears. That is the #1 ARC mistake.

---

## Is this Infrastructure as Code?

Partly:

- **Yes:** installing the controller and scale set with Helm (or Terraform's `helm_release`) is declarative infrastructure.
- **Yes:** `AutoscalingRunnerSet` is desired state, reconciled by the controller.
- **No:** the runner Pods are runtime resources, created and deleted per job. They are never in Terraform state.
- **No:** workflow YAML is CI/CD pipeline as code, not infrastructure.

More: [docs/03-iac-and-arc.md](docs/03-iac-and-arc.md).

---

## Security warning

Self-hosted runners execute code from your workflows on your infrastructure. **Do not attach them to a public repository where fork PRs can run workflows you don't control.** Ephemeral Pods reduce persistence but are not a sandbox. Read [docs/05-security-and-cost.md](docs/05-security-and-cost.md) before using this anywhere real.

---

## Cleanup

```bash
make clean     # remove ARC, keep cluster
make down      # delete cluster
```

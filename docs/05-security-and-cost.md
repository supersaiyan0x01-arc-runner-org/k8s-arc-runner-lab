# 05 - Security and cost

> Read this before attaching runners to anything real.

## The rule that matters most

**Do not attach self-hosted runners to a public repository if untrusted fork PRs can run workflows.**

A self-hosted runner executes code from your workflow on your infrastructure. If someone can change the workflow or influence the code it runs, they can:

- read the runner's environment and network
- reach cluster services and cloud metadata endpoints
- mine crypto or use your network
- persist only until the Pod dies (ephemeral helps, but does not sandbox)

GitHub-hosted runners are disposable in GitHub's cloud. Yours are disposable in **your** cluster, with **your** network.

If you must handle public PRs, use workflows that do not execute untrusted code (for example, no `pull_request_target` + checkout of the PR head), or use GitHub-hosted runners for that path.

## Credential handling

| Credential | Risk | Better |
|------------|------|--------|
| PAT in `.env` | long-lived, broad | GitHub App (short-lived tokens) |
| GitHub App PEM in `.env` | long-lived key | Vault + ESO |
| Secret in Git | catastrophic | never |
| Secret readable by all namespaces | bad | RBAC, dedicated namespace |

This lab:

- stores credentials in a Kubernetes Secret in `arc-runners`
- keeps `.env` and `*.pem` out of Git
- uses a GitHub App with narrow permissions (recommended)

Production:

- Vault + External Secrets Operator
- rotate keys
- audit who can read Secrets in `arc-runners`

## Runner Pod isolation

By default, a runner Pod:

- uses the `no-permission` ServiceAccount (no Kubernetes API access)
- has network access to everything the cluster network allows
- runs as the runner user inside the container
- is deleted after one job

Improvements:

- **NetworkPolicy**: deny egress by default; allow only what CI needs (GitHub, registries, package mirrors). Remember DNS.
- **No hostPath / hostNetwork / privileged** unless you truly need them.
- **Resource requests/limits** so a runaway job cannot starve the node.
- **Dedicated namespace** for runners, with ResourceQuota.
- **Separate runner scale sets** for trusted vs untrusted workloads.
- **Runner groups** at org level to control which repos can use a scale set.

Ephemeral Pods are a fresh environment, not a security boundary. A container escape is still a container escape.

## Docker-in-Docker is a privilege decision

`containerMode.type: dind` adds a **privileged** Docker daemon sidecar. That is close to root on the node if the daemon is compromised. It is also how many people get `docker build` working.

Alternatives:

- BuildKit rootless
- kaniko / Buildah without a daemon
- `containerMode.type: kubernetes` (job containers become Pods; different trade-offs)
- a dedicated, isolated runner pool for Docker builds
- build images outside the runner (CI pipeline that calls a build service)

Do not enable dind just because a step failed. Understand the trade-off.

## Supply chain

- The runner image (`ghcr.io/actions/actions-runner`) runs your workflows. Pin a version instead of `latest` in production.
- Custom runner images become part of your supply chain. Build them in CI, scan them, sign them if possible.
- Third-party actions in workflows are code. Pin actions to commit SHAs for high-security repos.

## Cost

Self-hosted is not automatically cheaper.

| Approach | Cost model |
|----------|------------|
| GitHub-hosted | per-minute, free tiers, zero ops |
| ARC on your cluster | cluster runs 24/7, you pay for idle capacity and ops |
| EC2 runner module | VMs/ASG, pay while running, webhook stack to operate |

On a laptop, the "cost" is:

- RAM while the cluster runs
- jobs only when WSL is awake
- your time learning/operating it

That is fine for learning. For a solo project, GitHub-hosted runners are usually the rational default. Self-host when you need:

- private network access (VPC, databases)
- custom hardware (GPU, ARM, Windows)
- heavy/long builds where hosted minutes are expensive
- strict control over the environment

## Production checklist

- [ ] Private repository or tightly controlled runner groups
- [ ] GitHub App, least permissions, key in Vault
- [ ] Ephemeral runners (default)
- [ ] Resource requests/limits on runner Pods
- [ ] NetworkPolicy for egress
- [ ] No privileged Pods unless required and isolated
- [ ] Dedicated namespace + RBAC
- [ ] Pinned runner image and chart versions
- [ ] Logs shipped somewhere durable
- [ ] Alerting on queued jobs / listener down
- [ ] A plan for cluster downtime (jobs queue; users know)
- [ ] Cost owner and cleanup process

## When not to use ARC

- You just need CI for a small private repo → GitHub-hosted is simpler.
- You need an always-on service but don't want to run Kubernetes → a small VPS/EC2 runner is simpler.
- You need a one-off self-hosted runner for a private network → install the runner on a VM; no cluster required.
- You cannot secure a public repo's fork PRs → do not self-host.

ARC is excellent when you already operate Kubernetes and want ephemeral, autoscaling runners close to your workloads. That is the sweet spot.

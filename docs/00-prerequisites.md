# 00 - Prerequisites

> Time: ~15 minutes | You need: Docker, kind, kubectl, helm, a GitHub repo

## 1. Tools

You need the same toolbox as your other Kubernetes labs:

```bash
make doctor
```

Expected:

```
[ok] docker
[ok] kind
[ok] kubectl
[ok] helm
[ok] Docker daemon
```

If something is missing, install it:

| Tool | Guide |
|------|-------|
| Docker | https://docs.docker.com/engine/install/ |
| kind | https://kind.sigs.k8s.io/docs/user/quick-start/#installation |
| kubectl | https://kubernetes.io/docs/tasks/tools/ |
| helm | https://helm.sh/docs/intro/install/ |

On WSL2, Docker Desktop's WSL integration must be enabled. ARC runs on the cluster, not on Windows directly.

## 2. Resources

- ~4 GB RAM free for this kind cluster.
- ~2 GB disk for images (controller, listener, runner, kind node images).
- Any modern CPU. Runner Pods request `100m` CPU and `256Mi` memory; two runners fit easily.

If you are also running `k8s-dojo` or your observability labs, stop them first:

```bash
# in those repos
make down
```

## 3. A GitHub target

You need one of:

- a **repository** (personal or org) → runners register to that repo
- an **organization** → runners register to the org and can serve many repos depending on runner groups

The URL goes into `.env`:

```dotenv
GITHUB_CONFIG_URL=https://github.com/YOUR_NAME/YOUR_REPO
```

## 4. Network

The cluster needs outbound HTTPS to:

- `github.com` and `api.github.com` (job polling and registration)
- `ghcr.io` (controller and runner images)
- `docker.io` (only if you enable Docker-in-Docker)

No inbound ports or Ingress are required. ARC uses long-polling, not webhooks.

## 5. Create the cluster

```bash
make up
```

This runs:

```bash
kind create cluster --name arc-lab --config kind/config.yaml
```

Why a 2-node cluster? The controller and listener are tiny; one worker is enough to watch a runner Pod appear. ARC does not need Ingress or host ports.

## 6. What you should know already

This lab assumes you can read:

- Pods, Deployments, Namespaces
- Services and DNS (optional here, but useful)
- Helm charts and values
- CRDs and controllers (the big idea: desired state + reconcile loop)

If any of those feel fuzzy, do the corresponding chapters in `k8s-dojo` first, especially chapters 01, 02, 15, and 16.

## Next

- [01 - GitHub authentication](01-github-auth.md)
- [02 - How ARC works](02-how-arc-works.md)

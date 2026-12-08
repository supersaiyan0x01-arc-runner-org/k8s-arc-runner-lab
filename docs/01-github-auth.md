# 01 - GitHub authentication

> Time: ~20 minutes | You need: a repo or org, and one auth method

ARC must call the GitHub API to register a runner scale set and hand out just-in-time (JIT) runner tokens. It needs credentials.

Two supported options:

| Method | Best for | Lifetime | Setup |
|--------|----------|----------|-------|
| **GitHub App** | organizations, production | short-lived installation tokens | more steps |
| **PAT (classic)** | personal repos, quick lab | long-lived token | 2 minutes |

GitHub App is recommended. PAT is fine for a personal test repo, but treat it like a password.

---

## Option A - GitHub App (recommended for organizations)

The app must be **owned by the organization** (per GitHub's ARC documentation).

### A1. Create the app

Go to your organization:

```
Settings -> Developer settings -> GitHub Apps -> New GitHub App
```

Use:

- **Homepage URL:** `https://github.com/actions/actions-runner-controller`
- **Webhook:** disable it (ARC uses long-polling, not webhooks)

### A2. Permissions

Exactly these:

**Repository permissions**

| Permission | Access | When |
|------------|--------|------|
| Administration | Read and write | only needed for **repository-level** runners |
| Metadata | Read-only | always (mandatory) |

**Organization permissions**

| Permission | Access |
|------------|--------|
| Self-hosted runners | Read and write |

Do not grant more than you need. No contents, no actions, no packages.

### A3. Save the credentials

After creating the app:

1. Note the **App ID**.
2. Under **Private keys**, click **Generate a private key**. Save the `.pem` file in this repo (it is gitignored).
3. Click **Install App** and install it on your organization.
4. Note the **installation ID**. The installation page URL looks like:

```
https://github.com/organizations/YOUR_ORG/settings/installations/12345678
```

The number at the end is the installation ID.

### A4. Fill `.env`

```dotenv
GITHUB_CONFIG_URL=https://github.com/YOUR_ORG/YOUR_REPO
GITHUB_APP_ID=123456
GITHUB_APP_INSTALLATION_ID=12345678
GITHUB_APP_PRIVATE_KEY_PATH=./github-app.private-key.pem
```

App ID and installation ID are **different numbers**. Mixing them up is a classic failure.

---

## Option B - Personal Access Token (classic)

Use this for a **personal repository** (GitHub's GitHub App instructions assume an org-owned app).

1. Go to **Settings -> Developer settings -> Personal access tokens -> Tokens (classic)**.
2. Generate a token with:
   - `repo` for **repository-level** runners
   - `admin:org` for **organization-level** runners
3. Put it in `.env`:

```dotenv
GITHUB_CONFIG_URL=https://github.com/YOUR_NAME/YOUR_REPO
GITHUB_TOKEN=ghp_xxxxxxxxxxxxxxxxxxxx
```

Fine-grained token alternative:

- Repository runners: **Administration: Read and write**
- Organization runners: **Administration: Read** + **Self-hosted runners: Read and write**

---

## Create the Kubernetes Secret

```bash
make secret
```

This runs `scripts/create-github-secret.sh`, which:

1. Ensures the `arc-runners` namespace exists.
2. Deletes any old `arc-github-auth` Secret (so switching App ↔ PAT does not leave stale keys).
3. Creates the Secret with the right key names:
   - App: `github_app_id`, `github_app_installation_id`, `github_app_private_key`
   - PAT: `github_token`

The values files reference the Secret by name:

```yaml
githubConfigSecret: arc-github-auth
```

Verify the keys exist (values are hidden):

```bash
kubectl -n arc-runners describe secret arc-github-auth
```

Expected:

```
Data
====
github_app_id:              6 bytes
github_app_installation_id: 8 bytes
github_app_private_key:     1675 bytes
```

or, for a PAT:

```
github_token: 40 bytes
```

## Rotating credentials

1. Update `.env` (or the key file).
2. `make secret`
3. Restart the listener so it reads the new Secret:

```bash
kubectl -n arc-runners get pods -o name | grep listener | xargs -r kubectl -n arc-runners delete
```

The controller recreates it.

## Security notes

- `.env` and `*.pem` are in `.gitignore`. Keep them out of Git and shell history.
- The Secret lives in `arc-runners`; anyone with read access to Secrets there can read it. In a real cluster, restrict RBAC and use External Secrets Operator + Vault (same pattern as your other labs).
- Prefer GitHub App over PAT for production: short-lived tokens, narrower permissions, easy revocation.
- Never put the private key or token in a Helm values file or Terraform code.

## Troubleshooting this step

- `ERROR: no GitHub credentials configured` → fill `.env` and run `make secret` again.
- Listener logs show `401` / `Unauthorized` → wrong App ID, installation ID, key, or token.
- Listener logs show `403` / `Forbidden` → missing permission (usually Self-hosted runners read/write) or the app is not installed on the target org/repo.

More: [04 - Troubleshooting](04-troubleshooting.md).

#!/usr/bin/env bash
# Create the Kubernetes Secret that ARC uses to talk to GitHub.
#
# It supports two kinds of credentials:
#   1. GitHub App (recommended for organizations)
#      keys: github_app_id, github_app_installation_id, github_app_private_key
#   2. Personal Access Token (classic) - quickest for a personal repository
#      key:  github_token
#
# The script is safe to re-run: it replaces the Secret with the current values.
# It never prints token or private-key contents.

set -euo pipefail

# If you run this script directly (not via make), load .env from the repo root.
if [ -f .env ]; then
  set -a
  # shellcheck disable=SC1091
  . ./.env
  set +a
fi

NAMESPACE="${ARC_RUNNERS_NS:-arc-runners}"
SECRET_NAME="${GITHUB_SECRET_NAME:-arc-github-auth}"

# ---------------------------------------------------------------------------
# Decide which auth method is configured.
# GitHub App wins if both happen to be set.
# ---------------------------------------------------------------------------
app_ready=true
[ -n "${GITHUB_APP_ID:-}" ] || app_ready=false
[ -n "${GITHUB_APP_INSTALLATION_ID:-}" ] || app_ready=false
[ -n "${GITHUB_APP_PRIVATE_KEY_PATH:-}" ] || app_ready=false
[ -f "${GITHUB_APP_PRIVATE_KEY_PATH:-/nonexistent}" ] || app_ready=false

if [ "$app_ready" = true ]; then
  AUTH_METHOD="github-app"
elif [ -n "${GITHUB_TOKEN:-}" ]; then
  AUTH_METHOD="pat"
else
  echo "ERROR: no GitHub credentials configured."
  echo ""
  echo "Set either:"
  echo "  GITHUB_APP_ID, GITHUB_APP_INSTALLATION_ID, GITHUB_APP_PRIVATE_KEY_PATH"
  echo "or:"
  echo "  GITHUB_TOKEN"
  echo ""
  echo "See docs/01-github-auth.md."
  exit 1
fi

# Make sure the namespace exists before creating a namespaced Secret.
kubectl get namespace "$NAMESPACE" >/dev/null 2>&1 \
  || kubectl create namespace "$NAMESPACE"

# Replacing instead of merging avoids stale keys when you switch auth methods
# (for example from a PAT to a GitHub App).
kubectl -n "$NAMESPACE" delete secret "$SECRET_NAME" --ignore-not-found

if [ "$AUTH_METHOD" = "github-app" ]; then
  echo "Creating Secret '$SECRET_NAME' from GitHub App credentials..."
  kubectl -n "$NAMESPACE" create secret generic "$SECRET_NAME" \
    --from-literal=github_app_id="$GITHUB_APP_ID" \
    --from-literal=github_app_installation_id="$GITHUB_APP_INSTALLATION_ID" \
    --from-file=github_app_private_key="$GITHUB_APP_PRIVATE_KEY_PATH" \
    --dry-run=client -o yaml | kubectl apply -f -
else
  echo "Creating Secret '$SECRET_NAME' from a personal access token..."
  if [ -n "${GITHUB_APP_ID:-}" ]; then
    echo "Note: GitHub App values are present but incomplete; using GITHUB_TOKEN."
  fi
  kubectl -n "$NAMESPACE" create secret generic "$SECRET_NAME" \
    --from-literal=github_token="$GITHUB_TOKEN" \
    --dry-run=client -o yaml | kubectl apply -f -
fi

echo ""
echo "Secret created in namespace '$NAMESPACE'."
echo "Keys (values are hidden):"
kubectl -n "$NAMESPACE" describe secret "$SECRET_NAME" | grep -E '^  [a-z_]+:' || true
echo ""
echo "If this is a re-run after rotating credentials, restart the listener:"
echo "  kubectl -n $NAMESPACE get pods -o name | grep listener | xargs -r kubectl -n $NAMESPACE delete"

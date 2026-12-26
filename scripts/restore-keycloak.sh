#!/usr/bin/env bash

set -euo pipefail

NAMESPACE="platform-identity"
SECRET_DIR="$HOME/.fouads-platform/secrets/keycloak"
GITOPS_DIR="${GITOPS_DIR:-$HOME/platform-gitops}"
EXPECTED_CONTEXT="arn:aws:eks:eu-north-1:793892628442:cluster/fouads-platform-dev"

info() {
  printf '\n[INFO] %s\n' "$1"
}

fail() {
  printf '\n[ERROR] %s\n' "$1" >&2
  exit 1
}

info "Validating prerequisites"

command -v kubectl >/dev/null || fail "kubectl is not installed"

CONTEXT=$(kubectl config current-context)

[[ "$CONTEXT" == "$EXPECTED_CONTEXT" ]] ||
  fail "Unexpected Kubernetes context: $CONTEXT"

for file in \
  postgres-admin-password \
  keycloak-db-password \
  bootstrap-admin-password
do
  [[ -r "$SECRET_DIR/$file" && -s "$SECRET_DIR/$file" ]] ||
    fail "Missing or unreadable credential: $file"
done

info "Ensuring identity namespace exists"

if ! kubectl --context "$CONTEXT" get namespace "$NAMESPACE" >/dev/null 2>&1; then
  kubectl --context "$CONTEXT" apply \
    -f "$GITOPS_DIR/components/keycloak/namespace.yaml"
fi

restore_secret() {
  local secret_name="$1"
  local credential_file="$2"

  info "Restoring $secret_name"

  kubectl --context "$CONTEXT" create secret generic "$secret_name" \
    -n "$NAMESPACE" \
    --from-file=password="$SECRET_DIR/$credential_file" \
    --dry-run=client -o yaml |
  kubectl --context "$CONTEXT" apply --server-side -f -
}

restore_secret \
  "keycloak-postgres-admin" \
  "postgres-admin-password"

restore_secret \
  "keycloak-db-credentials" \
  "keycloak-db-password"

restore_secret \
  "keycloak-bootstrap-admin" \
  "bootstrap-admin-password"

info "Verifying restored secrets"

kubectl --context "$CONTEXT" get secrets \
  keycloak-postgres-admin \
  keycloak-db-credentials \
  keycloak-bootstrap-admin \
  -n "$NAMESPACE"

info "Keycloak credential restoration completed successfully"

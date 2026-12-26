#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="platform-identity"
EXPECTED_CONTEXT="arn:aws:eks:eu-north-1:793892628442:cluster/fouads-platform-dev"

info() {
  printf '\n[INFO] %s\n' "$1"
}

fail() {
  printf '\n[ERROR] %s\n' "$1" >&2
  exit 1
}

[[ $# -eq 2 ]] ||
  fail "Usage: $0 --test|--restore BACKUP_FILE"

MODE="$1"
BACKUP_FILE="$2"

[[ "$MODE" == "--test" || "$MODE" == "--restore" ]] ||
  fail "Invalid restoration mode"

[[ -r "$BACKUP_FILE" && -s "$BACKUP_FILE" ]] ||
  fail "Missing or unreadable backup file"

for cmd in kubectl gpg; do
  command -v "$cmd" >/dev/null ||
    fail "$cmd is not installed"
done

CONTEXT=$(kubectl config current-context)

[[ "$CONTEXT" == "$EXPECTED_CONTEXT" ]] ||
  fail "Unexpected Kubernetes context: $CONTEXT"

if [[ -t 0 ]]; then
  export GPG_TTY=$(tty)
fi

pg() {
  kubectl --context "$CONTEXT" exec \
    -n "$NAMESPACE" statefulset/keycloak-postgres -- "$@"
}

info "Waiting for PostgreSQL readiness"

kubectl --context "$CONTEXT" rollout status \
  statefulset/keycloak-postgres \
  -n "$NAMESPACE" --timeout=300s

info "Validating backup archive"

gpg --decrypt "$BACKUP_FILE" |
kubectl --context "$CONTEXT" exec -i \
  -n "$NAMESPACE" statefulset/keycloak-postgres -- \
  pg_restore --exit-on-error --file=/dev/null

if [[ "$MODE" == "--test" ]]; then

  TARGET_DB="keycloak_restore_test_$(date -u +%Y%m%d%H%M%S)_$$"

  info "Creating temporary restoration database"

  pg createdb -U postgres -O keycloak \
    --no-password "$TARGET_DB"

  cleanup() {
    info "Removing temporary restoration database"
    pg dropdb -U postgres --no-password "$TARGET_DB"
  }

  trap cleanup EXIT

else

  TARGET_DB="keycloak"

  info "Checking that Keycloak is stopped"

  REPLICAS=$(kubectl --context "$CONTEXT" get deployment \
    keycloak -n "$NAMESPACE" --ignore-not-found \
    -o jsonpath='{.spec.replicas}')

  [[ -z "$REPLICAS" || "$REPLICAS" == "0" ]] ||
    fail "Scale Keycloak to zero before restoration"

  PODS=$(kubectl --context "$CONTEXT" get pods \
    -n "$NAMESPACE" \
    -l app.kubernetes.io/name=keycloak -o name)

  [[ -z "$PODS" ]] ||
    fail "Keycloak pods still exist"

  CONNECTIONS=$(pg psql -X -U postgres -d postgres \
    -Atqc "SELECT count(*) FROM pg_stat_activity
           WHERE datname = 'keycloak';")

  [[ "$CONNECTIONS" == "0" ]] ||
    fail "Keycloak database has active connections"

  TABLES=$(pg psql -X -U postgres -d "$TARGET_DB" \
    -Atqc "SELECT count(*) FROM pg_tables
           WHERE schemaname NOT IN
           ('pg_catalog', 'information_schema');")

  [[ "$TABLES" == "0" ]] ||
    fail "Target database is not empty; refusing to overwrite"

fi

info "Restoring into database: $TARGET_DB"

gpg --decrypt "$BACKUP_FILE" |
kubectl --context "$CONTEXT" exec -i \
  -n "$NAMESPACE" statefulset/keycloak-postgres -- \
  pg_restore \
    --username=postgres \
    --dbname="$TARGET_DB" \
    --no-password \
    --single-transaction \
    --exit-on-error

info "Verifying restored realms"

pg psql -X -U postgres -d "$TARGET_DB" \
  -v ON_ERROR_STOP=1 \
  -c "SELECT name FROM realm ORDER BY name;"

info "Verifying platform users"

pg psql -X -U postgres -d "$TARGET_DB" \
  -v ON_ERROR_STOP=1 \
  -c "SELECT u.username
      FROM user_entity u
      JOIN realm r ON r.id = u.realm_id
      WHERE r.name = 'fouads-platform'
      ORDER BY u.username;"

info "Verifying platform OIDC clients"

pg psql -X -U postgres -d "$TARGET_DB" \
  -v ON_ERROR_STOP=1 \
  -c "SELECT c.client_id
      FROM client c
      JOIN realm r ON r.id = c.realm_id
      WHERE r.name = 'fouads-platform'
        AND c.client_id IN ('argocd', 'grafana') ORDER BY c.client_id;"

info "Database restoration completed successfully"

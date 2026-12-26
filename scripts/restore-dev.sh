#!/usr/bin/env bash

set -euo pipefail
export AWS_PAGER=""

# Platform configuration
AWS_REGION="eu-north-1"
AWS_ACCOUNT_ID="793892628442"
CLUSTER_NAME="fouads-platform-dev"
EXPECTED_CONTEXT="arn:aws:eks:${AWS_REGION}:${AWS_ACCOUNT_ID}:cluster/${CLUSTER_NAME}"

# DNS configuration
HOSTED_ZONE_ID="Z073495630HKQYIIA7K92"
DNS_TTL=60
DNS_RECORDS=(
    "payment.fouadyasin.me"
    "webhooks.fouadyasin.me"
    "auth.fouadyasin.me"
    "argocd.fouadyasin.me"
    "grafana.fouadyasin.me"
)

# Kubernetes configuration
CI_NAMESPACE="platform-ci"
GATEWAY_NAMESPACE="platform-ingress"
GATEWAY_SERVICE="platform-gateway-istio"

# GitHub configuration
SECRETS_DIR="${HOME}/.fouads-platform/secrets"
GITHUB_APP_ID="6325953"
GITHUB_INSTALLATION_ID="195598067"

log() {
    printf '\n[INFO] %s\n' "$*"
}

fail() {
    printf '\n[ERROR] %s\n' "$*" >&2
    exit 1
}

# --------------------------------------------------
# 1. Validate prerequisites
# --------------------------------------------------

log "Validating prerequisites"

for command in aws kubectl python3; do
    command -v "$command" >/dev/null ||
        fail "Required command not found: $command"
done

CURRENT_ACCOUNT=$(aws sts get-caller-identity \
    --query Account --output text)

[[ "$CURRENT_ACCOUNT" == "$AWS_ACCOUNT_ID" ]] ||
    fail "Unexpected AWS account: $CURRENT_ACCOUNT"

CURRENT_CONTEXT=$(kubectl config current-context)

[[ "$CURRENT_CONTEXT" == "$EXPECTED_CONTEXT" ]] ||
    fail "Unexpected Kubernetes context: $CURRENT_CONTEXT"

for file in \
    "${SECRETS_DIR}/github-webhook-secret" \
    "${SECRETS_DIR}/github-app-private-key.pem"; do
    [[ -r "$file" && -s "$file" ]] ||
        fail "Missing, empty or unreadable credential file: $file"
done

kubectl get namespace "$CI_NAMESPACE" >/dev/null

kubectl get service "$GATEWAY_SERVICE" \
    -n "$GATEWAY_NAMESPACE" >/dev/null

# --------------------------------------------------
# 2. Restore GitHub webhook secret
# --------------------------------------------------

log "Restoring GitHub webhook secret"

kubectl create secret generic github-webhook-secret \
    -n "$CI_NAMESPACE" \
    --from-file=secretToken="${SECRETS_DIR}/github-webhook-secret" \
    --dry-run=client -o yaml |
    kubectl apply --server-side -f -

# --------------------------------------------------
# 3. Restore GitHub App credentials
# --------------------------------------------------

log "Restoring GitHub App credentials"

kubectl create secret generic github-app-credentials \
    -n "$CI_NAMESPACE" \
    --from-literal=app-id="$GITHUB_APP_ID" \
    --from-literal=installation-id="$GITHUB_INSTALLATION_ID" \
    --from-file=private-key.pem="${SECRETS_DIR}/github-app-private-key.pem" \
    --dry-run=client -o yaml |
    kubectl apply --server-side -f -


# Restore Grafana credentials

log "Restoring Grafana credentials"

GRAFANA_SECRET_DIR="$HOME/.fouads-platform/secrets/grafana"

for file in admin-password client-secret; do
    [[ -r "$GRAFANA_SECRET_DIR/$file" && -s "$GRAFANA_SECRET_DIR/$file" ]] || {
        echo "[ERROR] Missing Grafana credential: $file" >&2
        exit 1
    }
done

if ! kubectl get namespace platform-observability >/dev/null 2>&1; then
    kubectl apply --server-side \
        -f "$HOME/platform-gitops/components/observability/manifests/namespace.yaml"
fi

kubectl create secret generic grafana-admin \
    -n platform-observability \
    --from-literal=admin-user=admin \
    --from-file=admin-password="$GRAFANA_SECRET_DIR/admin-password" \
    --dry-run=client -o yaml |
kubectl apply --server-side -f -

kubectl create secret generic grafana-oidc \
    -n platform-observability \
    --from-file=client-secret="$GRAFANA_SECRET_DIR/client-secret" \
    --dry-run=client -o yaml |
kubectl apply --server-side -f -

# --------------------------------------------------
# 4. Discover the new Network Load Balancer
# --------------------------------------------------

log "Waiting for Gateway LoadBalancer hostname"

NLB_HOSTNAME=""

for ((attempt=1; attempt<=60; attempt++)); do
    NLB_HOSTNAME=$(kubectl get service "$GATEWAY_SERVICE" \
        -n "$GATEWAY_NAMESPACE" \
        -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')

    if [[ -n "$NLB_HOSTNAME" ]]; then
        break
    fi

    sleep 10
done

[[ -n "$NLB_HOSTNAME" ]] ||
    fail "LoadBalancer hostname unavailable after 10 minutes"

[[ "$NLB_HOSTNAME" == *".elb.${AWS_REGION}.amazonaws.com" ]] ||
    fail "Unexpected LoadBalancer hostname: $NLB_HOSTNAME"

log "Discovered NLB: $NLB_HOSTNAME"

NLB_ARN=$(aws elbv2 describe-load-balancers \
    --region "$AWS_REGION" \
    --query "LoadBalancers[?DNSName=='${NLB_HOSTNAME}' && Type=='network'].LoadBalancerArn | [0]" \
    --output text)

[[ -n "$NLB_ARN" && "$NLB_ARN" != "None" ]] ||
    fail "Network Load Balancer not found"

log "Waiting for NLB to become available"

aws elbv2 wait load-balancer-available \
    --region "$AWS_REGION" \
    --load-balancer-arns "$NLB_ARN"

# --------------------------------------------------
# 5. Update existing Route 53 records
# --------------------------------------------------

log "Preparing Route 53 DNS updates"

CHANGE_BATCH=$(python3 - "$NLB_HOSTNAME" "$DNS_TTL" \
    "${DNS_RECORDS[@]}" <<'PY'
import json
import sys

hostname = sys.argv[1].rstrip(".") + "."
ttl = int(sys.argv[2])
records = sys.argv[3:]

print(json.dumps({
    "Comment": "Restore development platform DNS after EKS recreation",
    "Changes": [
        {
            "Action": "UPSERT",
            "ResourceRecordSet": {
                "Name": record,
                "Type": "CNAME",
                "TTL": ttl,
                "ResourceRecords": [{"Value": hostname}]
            }
        }
        for record in records
    ]
}))
PY
)

CHANGE_ID=$(aws route53 change-resource-record-sets \
    --hosted-zone-id "$HOSTED_ZONE_ID" \
    --change-batch "$CHANGE_BATCH" \
    --query ChangeInfo.Id \
    --output text)

log "Waiting for Route 53 synchronization: $CHANGE_ID"

aws route53 wait resource-record-sets-changed \
    --id "$CHANGE_ID"

# --------------------------------------------------
# 6. Verify restoration
# --------------------------------------------------

log "Verifying Kubernetes secrets"

kubectl get secret \
    github-webhook-secret \
    github-app-credentials \
    -n "$CI_NAMESPACE"

log "Verifying DNS records"

for record in "${DNS_RECORDS[@]}"; do
    aws route53 list-resource-record-sets \
        --hosted-zone-id "$HOSTED_ZONE_ID" \
        --query "ResourceRecordSets[?Name=='${record}.' && Type=='CNAME'].{Name:Name,TTL:TTL,Target:ResourceRecords[0].Value}" \
        --output table
done

# --------------------------------------------------
# 7. Restore Keycloak identity database
# --------------------------------------------------

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GITOPS_DIR="${GITOPS_DIR:-$HOME/platform-gitops}"
BACKUP_DIR="$HOME/.fouads-platform/backups/keycloak"
BACKUP_FILE="$BACKUP_DIR/keycloak-baseline.dump.gpg"
SECRET_DIR="$HOME/.fouads-platform/secrets/keycloak"

kubectl wait --for=create namespace/platform-identity \
  --timeout=300s

KEYCLOAK_SECRET=$(kubectl get secret keycloak-bootstrap-admin \
  -n platform-identity --ignore-not-found -o name)

if [[ -z "$KEYCLOAK_SECRET" ]]; then

  log "Restoring Keycloak from saved baseline"

  (
    cd "$BACKUP_DIR"
    sha256sum --check keycloak-baseline.dump.gpg.sha256
  )

  kubectl wait --for=create application/keycloak \
    -n argocd --timeout=300s

  kubectl wait --for=create deployment/keycloak \
    -n platform-identity --timeout=300s

  kubectl wait --for=create statefulset/keycloak-postgres \
    -n platform-identity --timeout=300s

  for APP in platform-dev keycloak; do
    kubectl patch application "$APP" \
      -n argocd --type=merge \
      -p '{"spec":{"syncPolicy":{"automated":null}}}'
  done

  kubectl scale deployment/keycloak \
    -n platform-identity --replicas=0

  KEYCLOAK_PODS=$(kubectl get pods -n platform-identity \
    -l app.kubernetes.io/name=keycloak -o name)

  if [[ -n "$KEYCLOAK_PODS" ]]; then
    kubectl wait --for=delete pods \
      -n platform-identity \
      -l app.kubernetes.io/name=keycloak \
      --timeout=180s
  fi

  # Restore PostgreSQL credentials first.
  kubectl create secret generic keycloak-postgres-admin \
    -n platform-identity \
    --from-file=password="$SECRET_DIR/postgres-admin-password" \
    --dry-run=client -o yaml |
  kubectl apply --server-side -f -

  kubectl create secret generic keycloak-db-credentials \
    -n platform-identity \
    --from-file=password="$SECRET_DIR/keycloak-db-password" \
    --dry-run=client -o yaml |
  kubectl apply --server-side -f -

  # Recover database before permitting Keycloak startup.
  bash "$SCRIPT_DIR/restore-keycloak-db.sh" \
    --restore "$BACKUP_FILE"

  bash "$SCRIPT_DIR/restore-keycloak.sh"

  kubectl scale deployment/keycloak \
    -n platform-identity --replicas=1

  # Restore GitOps reconciliation.
  kubectl apply -f "$GITOPS_DIR/argocd/applications/keycloak.yaml"
  kubectl apply -f "$GITOPS_DIR/bootstrap/root-application.yaml"

  kubectl rollout status deployment/keycloak \
    -n platform-identity --timeout=300s

  log "Keycloak database recovered successfully"

else

  log "Keycloak credentials already exist; skipping database recovery"

fi

log "Development platform restoration completed successfully"

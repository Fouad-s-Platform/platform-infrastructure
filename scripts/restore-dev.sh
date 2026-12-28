#!/usr/bin/env bash

set -euo pipefail
export AWS_PAGER=""
umask 077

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

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GITOPS_DIR="${GITOPS_DIR:-$HOME/platform-gitops}"
KUBERNETES_DIR="${KUBERNETES_DIR:-$HOME/platform-kubernetes}"
VAULT_DIR="$SECRETS_DIR/vault"
WEBHOOK_FILE="$SECRETS_DIR/alertmanager/discord-webhook-url"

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

for command in aws kubectl helm python3 jq gpg curl sha256sum cmp; do
    command -v "$command" >/dev/null ||
        fail "Required command not found: $command"
done

CURRENT_ACCOUNT=$(aws sts get-caller-identity \
    --query Account --output text)

[[ "$CURRENT_ACCOUNT" == "$AWS_ACCOUNT_ID" ]] ||
    fail "Unexpected AWS account: $CURRENT_ACCOUNT"

# Terraform has already created the development cluster.
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME"
CURRENT_CONTEXT=$(kubectl config current-context)

[[ "$CURRENT_CONTEXT" == "$EXPECTED_CONTEXT" ]] ||
    fail "Unexpected Kubernetes context: $CURRENT_CONTEXT"

for file in \
    "${SECRETS_DIR}/github-webhook-secret" \
    "${SECRETS_DIR}/github-app-private-key.pem" \
    "$VAULT_DIR/tls/ca.crt" \
    "$VAULT_DIR/tls/vault.crt" \
    "$VAULT_DIR/tls/vault.key" \
    "$WEBHOOK_FILE" \
    "$GITOPS_DIR/components/vault/policies/observability-alertmanager.hcl" \
    "$GITOPS_DIR/components/vault/policies/observability-alertmanager-role.json" \
    "$KUBERNETES_DIR/scripts/bootstrap-dev.sh" \
    "$GITOPS_DIR/scripts/bootstrap-dev.sh"; do
    [[ -r "$file" && -s "$file" ]] ||
        fail "Missing, empty or unreadable credential file: $file"
done

if [[ -t 0 ]]; then
    export GPG_TTY=$(tty)
fi

# Reuse the existing repository entry points on a fresh cluster.
if ! kubectl get gatewayclass istio >/dev/null 2>&1 ||
   ! kubectl get apiservice v1beta1.metrics.k8s.io >/dev/null 2>&1; then
    log "Bootstrapping Kubernetes prerequisites"
    bash "$KUBERNETES_DIR/scripts/bootstrap-dev.sh"
fi

# Restore Vault TLS before the App-of-Apps can start the Vault StatefulSet.
if ! kubectl get namespace platform-secrets >/dev/null 2>&1; then
    kubectl apply --server-side -f "$GITOPS_DIR/components/vault/manifests/namespace.yaml"
fi
log "Restoring Vault TLS credentials"
kubectl create secret generic vault-server-tls \
    -n platform-secrets --type=kubernetes.io/tls \
    --from-file=tls.crt="$VAULT_DIR/tls/vault.crt" \
    --from-file=tls.key="$VAULT_DIR/tls/vault.key" \
    --from-file=ca.crt="$VAULT_DIR/tls/ca.crt" \
    --dry-run=client -o yaml | kubectl apply --server-side -f -

if ! kubectl get application platform-dev -n argocd >/dev/null 2>&1; then
    log "Bootstrapping Argo CD and GitOps applications"
    bash "$GITOPS_DIR/scripts/bootstrap-dev.sh"
fi

kubectl wait --for=create namespace/"$CI_NAMESPACE" --timeout=300s
kubectl wait --for=create service/"$GATEWAY_SERVICE" \
    -n "$GATEWAY_NAMESPACE" --timeout=300s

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

# --------------------------------------------------
# 8. Restore Vault (fresh storage or existing instance)
# --------------------------------------------------

restore_vault() (
    set -euo pipefail
    umask 077

    log "Waiting for Vault container"
    kubectl wait --for=create pod/vault-0 \
        -n platform-secrets --timeout=300s
    kubectl wait --for=jsonpath='{.status.phase}'=Running pod/vault-0 \
        -n platform-secrets --timeout=300s

    # Let kubectl choose an unused local port. Only this port-forward is stopped.
    PF_LOG=$(mktemp)
    kubectl port-forward -n platform-secrets pod/vault-0 :8200 \
        --address 127.0.0.1 > "$PF_LOG" 2>&1 &
    PF_PID=$!
    trap 'kill "$PF_PID" 2>/dev/null || true; wait "$PF_PID" 2>/dev/null || true; rm -f "$PF_LOG"' EXIT

    VAULT_PORT=""
    for ((attempt=1; attempt<=30; attempt++)); do
        VAULT_PORT=$(sed -nE 's/^Forwarding from 127\.0\.0\.1:([0-9]+) -> 8200$/\1/p' "$PF_LOG" | head -n 1)
        [[ -n "$VAULT_PORT" ]] && break
        kill -0 "$PF_PID" 2>/dev/null || fail "Vault port-forward exited"
        sleep 1
    done
    [[ -n "$VAULT_PORT" ]] || fail "Vault port-forward timed out"

    VAULT_ADDR="https://127.0.0.1:$VAULT_PORT"
    VAULT_BUNDLE="$VAULT_DIR/vault-init.json.gpg"
    PENDING="$VAULT_DIR/.vault-init.pending.json"

    vault_curl() {
        curl -fsS --connect-timeout 5 --max-time 30 \
            --cacert "$VAULT_DIR/tls/ca.crt" \
            --header 'Content-Type: application/json' "$@"
    }

    # A prior failed encryption may have left the only copy of the keys here.
    [[ ! -e "$PENDING" && ! -e "$PENDING.gpg" ]] ||
        fail "Pending Vault initialization credentials exist in $VAULT_DIR; recover them before continuing"

    STATE=$(vault_curl "$VAULT_ADDR/v1/sys/seal-status")
    if jq -e '.initialized == false' <<< "$STATE" >/dev/null; then
        log "Initializing Vault on fresh storage"
        (set -o noclobber; kubectl exec -n platform-secrets vault-0 -- \
            vault operator init -key-shares=3 -key-threshold=2 -format=json > "$PENDING")

        jq -e '(.unseal_keys_b64 | length) == 3 and (.root_token | length) > 0' \
            "$PENDING" >/dev/null || fail "Invalid initialization output; preserve $PENDING"

        gpg --symmetric --cipher-algo AES256 \
            --output "$PENDING.gpg" "$PENDING" ||
            fail "Encryption failed; preserve $PENDING and do not initialize again"
        gpg --decrypt "$PENDING.gpg" | cmp "$PENDING" - ||
            fail "Encrypted archive verification failed; preserve $PENDING"

        if [[ -f "$VAULT_BUNDLE" ]]; then
            cp -p "$VAULT_BUNDLE" "$VAULT_DIR/vault-init-previous-$(date -u +%Y%m%dT%H%M%SZ)-$$.json.gpg"
        fi
        mv "$PENDING.gpg" "$VAULT_BUNDLE"
        rm "$PENDING"
    elif ! jq -e '.initialized == true' <<< "$STATE" >/dev/null; then
        fail "Could not determine Vault initialization state"
    else
        log "Vault already initialized; preserving existing storage"
    fi

    [[ -s "$VAULT_BUNDLE" ]] || fail "Missing initialization archive for existing Vault"
    INIT_JSON=$(gpg --decrypt "$VAULT_BUNDLE")

    STATE=$(vault_curl "$VAULT_ADDR/v1/sys/seal-status")
    if jq -e '.sealed == true' <<< "$STATE" >/dev/null; then
        log "Unsealing Vault"
        for i in 0 1 2; do
            STATE=$(printf '%s' "$INIT_JSON" |
                jq -ec --argjson i "$i" '.unseal_keys_b64[$i] | select(type == "string" and length > 0) | {key: .}' |
                vault_curl --request POST --data-binary @- "$VAULT_ADDR/v1/sys/unseal")
            if jq -e '.sealed == false' <<< "$STATE" >/dev/null; then
                break
            fi
        done
        jq -e '.sealed == false' <<< "$STATE" >/dev/null ||
            fail "Vault remains sealed; verify the initialization archive matches this storage"
    fi

    ROOT_TOKEN=$(printf '%s' "$INIT_JSON" | jq -er '.root_token | select(length > 0)')
    unset INIT_JSON

    vault_api() {
        printf 'X-Vault-Token: %s\n' "$ROOT_TOKEN" |
            vault_curl --header @- "$@"
    }

    log "Reconciling Vault KV v2 and Kubernetes authentication"
    MOUNTS=$(vault_api "$VAULT_ADDR/v1/sys/mounts")
    if ! jq -e '.data | has("secret/")' <<< "$MOUNTS" >/dev/null; then
        vault_api --request POST --data '{"type":"kv","options":{"version":"2"}}' \
            "$VAULT_ADDR/v1/sys/mounts/secret"
    else
        jq -e '.data["secret/"] | .type == "kv" and .options.version == "2"' \
            <<< "$MOUNTS" >/dev/null || fail "Existing secret/ mount is not KV v2"
    fi

    AUTH=$(vault_api "$VAULT_ADDR/v1/sys/auth")
    if ! jq -e '.data | has("kubernetes/")' <<< "$AUTH" >/dev/null; then
        vault_api --request POST --data '{"type":"kubernetes"}' "$VAULT_ADDR/v1/sys/auth/kubernetes"
    else
        jq -e '.data["kubernetes/"].type == "kubernetes"' <<< "$AUTH" >/dev/null ||
            fail "Existing kubernetes/ auth mount has unexpected type"
    fi

    vault_api --request POST --data '{"kubernetes_host":"https://kubernetes.default.svc:443"}' \
        "$VAULT_ADDR/v1/auth/kubernetes/config"

    log "Reconciling observability Vault policy and role"
    POLICY_JSON=$(jq -n --rawfile policy "$GITOPS_DIR/components/vault/policies/observability-alertmanager.hcl" \
        '{policy: $policy}')
    vault_api --request POST --data "$POLICY_JSON" \
        "$VAULT_ADDR/v1/sys/policies/acl/observability-alertmanager"
    vault_api --request POST \
        --data @"$GITOPS_DIR/components/vault/policies/observability-alertmanager-role.json" \
        "$VAULT_ADDR/v1/auth/kubernetes/role/observability-alertmanager"

    log "Restoring Discord notification credential"

    WEBHOOK_PATH="$VAULT_ADDR/v1/secret/data/platform-observability/alertmanager"

    HTTP_CODE=$(vault_api --no-fail --output /dev/null \
        --write-out '%{http_code}' "$WEBHOOK_PATH")

    case "$HTTP_CODE" in
        200)
            vault_api "$WEBHOOK_PATH" |
                jq -e '.data.data.webhook_url | type == "string" and length > 0' >/dev/null ||
                fail "Existing Vault secret is missing the Discord webhook"
            log "Discord credential already exists; preserving it"
            ;;
        404)
            [[ $(<"$WEBHOOK_FILE") == https://discord.com/api/webhooks/* ]] ||
                fail "Invalid local Discord webhook URL"

            jq -n --rawfile url "$WEBHOOK_FILE" \
                '{options: {cas: 0}, data: {webhook_url: $url}}' |
                vault_curl --header @<(printf 'X-Vault-Token: %s\n' "$ROOT_TOKEN") \
                    --request POST --data-binary @- "$WEBHOOK_PATH" |
                jq -e '.data.version > 0' >/dev/null

            log "Discord credential restored to Vault"
            ;;
        *)
            fail "Vault credential lookup returned HTTP $HTTP_CODE"
            ;;
    esac

    unset ROOT_TOKEN

    kubectl wait --for=condition=Ready pod/vault-0 -n platform-secrets --timeout=180s
    kubectl wait --for=create secretstore/vault-observability-alertmanager \
        -n platform-observability --timeout=300s
    kubectl wait --for=condition=Ready secretstore/vault-observability-alertmanager \
        -n platform-observability --timeout=300s

    log "Vault and SecretStore ready"
)

restore_vault

# --------------------------------------------------
# 9. Reconcile and verify the platform
# --------------------------------------------------

log "Rechecking Argo CD applications"
declare -A RETRIED=()
for ((attempt=1; attempt<=60; attempt++)); do
    APPS=$(kubectl get applications -n argocd -o json)

    # Retry failed/out-of-sync applications once, only if no operation is active.
    while IFS= read -r APP; do
        [[ -n "$APP" ]] || continue
        [[ -z "${RETRIED[$APP]:-}" ]] || continue
        log "Requesting normal synchronization: $APP"
        kubectl patch application "$APP" -n argocd --type=merge \
            -p '{"operation":{"sync":{"prune":false}}}'
        RETRIED[$APP]=1
    done < <(jq -r '.items[] |
        select(.operation == null and
            ((.status.operationState.phase // "") != "Running") and
            ((.status.operationState.phase // "") != "Terminating") and
            ((.status.sync.status // "") != "Synced" or
             (.status.operationState.phase // "") == "Failed" or
             (.status.operationState.phase // "") == "Error")) |
        .metadata.name' <<< "$APPS")

    if jq -e '(.items | length) > 0 and all(.items[];
        .status.sync.status == "Synced" and .status.health.status == "Healthy" and
        .operation == null and
        ((.status.operationState.phase // "") as $p |
            $p != "Failed" and $p != "Error" and $p != "Running" and $p != "Terminating"))' \
        <<< "$APPS" >/dev/null; then
        kubectl get applications -n argocd
        kubectl wait --for=condition=Ready \
            externalsecret/alertmanager-notification-credentials \
            -n platform-observability --timeout=180s

        kubectl get secret alertmanager-notification-credentials \
            -n platform-observability

        log "Development platform restoration completed successfully"
        exit 0
    fi
    sleep 10
done

kubectl get applications -n argocd
fail "Platform did not converge within 10 minutes; inspect remaining applications"

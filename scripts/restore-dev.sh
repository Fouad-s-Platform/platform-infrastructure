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

log "Development platform restoration completed successfully"

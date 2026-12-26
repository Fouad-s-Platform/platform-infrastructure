#!/usr/bin/env bash
set -euo pipefail

export AWS_PAGER=""

REGION="eu-north-1"
TF_DIR="$HOME/platform-infrastructure/terraform/environments/dev"

echo "[1/5] Validating environment"

[[ "$(aws sts get-caller-identity --query Account --output text)" \
  == "793892628442" ]]

[[ "$(kubectl config current-context)" \
  == "arn:aws:eks:eu-north-1:793892628442:cluster/fouads-platform-dev" ]]

read -rp "Destroy dev environment? (yes/no): " CONFIRM
[[ "$CONFIRM" == "yes" ]] || exit 1

echo "[2/5] Disabling Argo CD automated reconciliation"

for APP in platform-dev kubernetes-foundation; do
  kubectl patch application "$APP" -n argocd \
    --type merge \
    -p '{"spec":{"syncPolicy":{"automated":null}}}'
done

echo "[3/5] Capturing NLB and patching Gateway"

LB_DNS=$(kubectl get svc platform-gateway-istio \
  -n platform-ingress \
  -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')

LB_ARN=""

if [[ -n "$LB_DNS" ]]; then
  LB_ARN=$(aws elbv2 describe-load-balancers \
    --region "$REGION" \
    --query "LoadBalancers[?DNSName=='${LB_DNS}'].LoadBalancerArn | [0]" \
    --output text)
fi

kubectl annotate gateway platform-gateway \
  -n platform-ingress \
  networking.istio.io/service-type=ClusterIP \
  --overwrite

kubectl wait svc/platform-gateway-istio \
  -n platform-ingress \
  --for=jsonpath='{.spec.type}'=ClusterIP \
  --timeout=300s

echo "[4/5] Deleting NLB"

if [[ -n "$LB_ARN" && "$LB_ARN" != "None" ]]; then
  aws elbv2 delete-load-balancer \
    --region "$REGION" \
    --load-balancer-arn "$LB_ARN"

  aws elbv2 wait load-balancers-deleted \
    --region "$REGION" \
    --load-balancer-arns "$LB_ARN"

  echo "NLB deleted successfully."
else
  echo "No matching NLB found."
fi

echo "[5/5] Destroying Terraform dev environment"

terraform -chdir="$TF_DIR" destroy

echo "[SUCCESS] Dev environment destroyed."

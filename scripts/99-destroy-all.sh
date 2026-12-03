#!/usr/bin/env bash
set -euo pipefail
# Evita la traducción automática de rutas POSIX en Git Bash (Windows)
export MSYS_NO_PATHCONV=1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"
INFRA_DIR="infra"
AWS_REGION="${AWS_REGION:-us-east-1}"

echo "[1/4] Eliminando Ingress y namespace andes-prod..."
kubectl delete ingress andes-ingress -n andes-prod --ignore-not-found --wait=true
kubectl delete namespace andes-prod --ignore-not-found --wait=true

echo "Esperando eliminación del ALB..."
for _ in $(seq 1 24); do
  ALB_COUNT="$(aws elbv2 describe-load-balancers --region "$AWS_REGION" \
    --query "length(LoadBalancers[?contains(LoadBalancerName, 'k8s-andespro')])" \
    --output text 2>/dev/null || echo "0")"
  if [ "$ALB_COUNT" = "0" ]; then
    echo "ALB eliminado."
    break
  fi
  sleep 10
done

echo "[2/4] Desinstalando releases de Helm en kube-system..."
helm uninstall aws-for-fluent-bit -n kube-system || true
helm uninstall aws-load-balancer-controller -n kube-system || true
helm uninstall metrics-server -n kube-system || true

echo "[3/4] Destruyendo infraestructura Terraform..."
terraform -chdir="$INFRA_DIR" destroy -auto-approve

echo "[4/4] Verificando ausencia de recursos huérfanos en $AWS_REGION..."
aws elbv2 describe-load-balancers --region "$AWS_REGION" \
  --query "LoadBalancers[?contains(LoadBalancerName, 'k8s-andespro')].{Name:LoadBalancerName,State:State.Code}" \
  --output table

aws ec2 describe-nat-gateways --region "$AWS_REGION" \
  --filter "Name=tag:Proyecto,Values=AP7" "Name=state,Values=pending,available,deleting" \
  --query "NatGateways[].{Id:NatGatewayId,State:State}" \
  --output table

aws ec2 describe-volumes --region "$AWS_REGION" \
  --filters "Name=tag:kubernetes.io/created-for/pvc/namespace,Values=andes-prod" \
  --query "Volumes[].{Id:VolumeId,State:State,Size:Size}" \
  --output table

echo "Limpieza finalizada."

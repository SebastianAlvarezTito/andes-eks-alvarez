#!/usr/bin/env bash
set -euo pipefail
# Evita la traducción automática de rutas POSIX (/api, /aws/...) en Git Bash (Windows)
export MSYS_NO_PATHCONV=1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"
INFRA_DIR="infra"

echo "[1/5] Verificando herramientas y credenciales AWS..."
for cmd in terraform aws kubectl helm; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "ERROR: '$cmd' no está instalado o no está en el PATH."
    exit 1
  fi
done

aws sts get-caller-identity

echo "[2/5] Desplegando VPC, EKS y ECR con Terraform..."
terraform -chdir="$INFRA_DIR" init
terraform -chdir="$INFRA_DIR" plan -out=tfplan
terraform -chdir="$INFRA_DIR" apply -auto-approve tfplan

AWS_REGION="$(terraform -chdir="$INFRA_DIR" output -raw update_kubeconfig_command | awk '{for(i=1;i<=NF;i++) if($i=="--region") print $(i+1)}')"
CLUSTER_NAME="$(terraform -chdir="$INFRA_DIR" output -raw cluster_name)"
VPC_ID="$(terraform -chdir="$INFRA_DIR" output -raw vpc_id)"

echo "[3/5] Configurando kubeconfig para $CLUSTER_NAME ($AWS_REGION)..."
aws eks update-kubeconfig --region "$AWS_REGION" --name "$CLUSTER_NAME"
kubectl get nodes -o wide

echo "[4/5] Instalando complementos Helm (metrics-server, ALB Controller, Fluent Bit)..."
helm repo add metrics-server https://kubernetes-sigs.github.io/metrics-server/ >/dev/null 2>&1 || true
helm repo add eks https://aws.github.io/eks-charts >/dev/null 2>&1 || true
helm repo update

helm upgrade --install metrics-server metrics-server/metrics-server \
  --namespace kube-system \
  --wait

# hostNetwork=true permite leer LabRole vía IMDSv2 (hop-limit=1 en AWS Academy) sin OIDC
helm upgrade --install aws-load-balancer-controller eks/aws-load-balancer-controller \
  --namespace kube-system \
  --set clusterName="$CLUSTER_NAME" \
  --set serviceAccount.create=true \
  --set serviceAccount.name=aws-load-balancer-controller \
  --set region="$AWS_REGION" \
  --set vpcId="$VPC_ID" \
  --set hostNetwork=true \
  --set dnsPolicy=ClusterFirstWithHostNet \
  --wait

helm upgrade --install aws-for-fluent-bit eks/aws-for-fluent-bit \
  --namespace kube-system \
  --set hostNetwork=true \
  --set dnsPolicy=ClusterFirstWithHostNet \
  --set cloudWatchLogs.enabled=true \
  --set cloudWatchLogs.region="$AWS_REGION" \
  --set cloudWatchLogs.logGroupName="/aws/eks/${CLUSTER_NAME}/containers" \
  --set cloudWatchLogs.autoCreateGroup=true \
  --wait

echo "[5/5] Verificando pods en kube-system y nodos..."
kubectl get pods -n kube-system
kubectl get nodes -o wide

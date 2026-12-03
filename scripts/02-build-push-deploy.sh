#!/usr/bin/env bash
set -euo pipefail
# Evita la traducción automática de rutas POSIX (/api, ...) en Git Bash (Windows)
export MSYS_NO_PATHCONV=1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"
INFRA_DIR="infra"
K8S_DIR="k8s"
AWS_REGION="${AWS_REGION:-us-east-1}"
IMAGE_TAG="${IMAGE_TAG:-v1.0.0}"

echo "[1/5] Obteniendo URLs de ECR desde Terraform..."
ECR_FRONTEND_URL="$(terraform -chdir="$INFRA_DIR" output -raw ecr_frontend_url)"
ECR_API_URL="$(terraform -chdir="$INFRA_DIR" output -raw ecr_api_url)"
ECR_REGISTRY="${ECR_API_URL%%/*}"

echo "[2/5] Autenticando Docker con Amazon ECR ($ECR_REGISTRY)..."
aws ecr get-login-password --region "$AWS_REGION" | \
  docker login --username AWS --password-stdin "$ECR_REGISTRY"

echo "[3/5] Construyendo y subiendo imágenes ($IMAGE_TAG)..."
docker build -t "${ECR_API_URL}:${IMAGE_TAG}" "apps/api"
docker push "${ECR_API_URL}:${IMAGE_TAG}"

docker build -t "${ECR_FRONTEND_URL}:${IMAGE_TAG}" "apps/frontend"
docker push "${ECR_FRONTEND_URL}:${IMAGE_TAG}"

echo "[4/5] Verificando k8s/01-db-secret.yaml..."
SECRET_FILE="$K8S_DIR/01-db-secret.yaml"
if [ ! -f "$SECRET_FILE" ]; then
  GENERATED_PASS="${DB_PASSWORD:-AndesMarket_$(date +%s)_Pass}"
  sed -E "s/REEMPLAZAR_CON_PASSWORD(_SEGURO)?/${GENERATED_PASS}/g" \
    "$K8S_DIR/01-db-secret.example.yaml" > "$SECRET_FILE"
  echo "Generado localmente $SECRET_FILE (ignorado por .gitignore)."
fi

echo "[5/5] Desplegando manifiestos en namespace andes-prod..."
kubectl apply -f "$K8S_DIR/00-namespace-sc.yaml"
kubectl apply -f "$SECRET_FILE"
kubectl apply -f "$K8S_DIR/01-db.yaml"
kubectl apply -f "$K8S_DIR/02-api.yaml"
kubectl apply -f "$K8S_DIR/03-frontend.yaml"
kubectl apply -f "$K8S_DIR/04-hpa.yaml"
kubectl apply -f "$K8S_DIR/05-ingress.yaml"

kubectl set image deployment/api api="${ECR_API_URL}:${IMAGE_TAG}" -n andes-prod
kubectl set image deployment/frontend frontend="${ECR_FRONTEND_URL}:${IMAGE_TAG}" -n andes-prod

echo "Esperando disponibilidad de PostgreSQL, API y Frontend..."
kubectl rollout status statefulset/postgres -n andes-prod --timeout=180s
kubectl rollout status deployment/api -n andes-prod --timeout=180s
kubectl rollout status deployment/frontend -n andes-prod --timeout=180s

kubectl get all -n andes-prod
echo ""
echo "Esperando dirección del ALB..."
for _ in $(seq 1 30); do
  ALB_DNS="$(kubectl get ingress andes-ingress -n andes-prod -o jsonpath='{.status.loadBalancer.ingress[0].hostname}' 2>/dev/null || true)"
  if [ -n "$ALB_DNS" ]; then
    echo "Aplicación disponible en: http://${ALB_DNS}"
    exit 0
  fi
  sleep 10
done

echo "Ingress creado. Consulta la URL con: kubectl get ingress -n andes-prod"

#!/usr/bin/env bash
set -euo pipefail
# Evita la traducción automática de rutas POSIX en Git Bash (Windows)
export MSYS_NO_PATHCONV=1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"
INFRA_DIR="infra"
AWS_REGION="${AWS_REGION:-us-east-1}"

ECR_API_URL="$(terraform -chdir="$INFRA_DIR" output -raw ecr_api_url)"
ECR_REGISTRY="${ECR_API_URL%%/*}"
ALB_DNS="$(kubectl get ingress andes-ingress -n andes-prod -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')"

if [ -z "$ALB_DNS" ]; then
  echo "ERROR: El ALB aún no tiene hostname asignado."
  exit 1
fi

LOG_FILE="$(mktemp)"
CURL_PID=""
cleanup() {
  if [ -n "$CURL_PID" ] && kill -0 "$CURL_PID" 2>/dev/null; then
    kill "$CURL_PID" 2>/dev/null || true
    wait "$CURL_PID" 2>/dev/null || true
  fi
  rm -f "$LOG_FILE"
}
trap cleanup EXIT

echo "[1/4] Construyendo y subiendo versión v1.1.0 de andes-api..."
aws ecr get-login-password --region "$AWS_REGION" | \
  docker login --username AWS --password-stdin "$ECR_REGISTRY"
docker build -t "${ECR_API_URL}:v1.1.0" "apps/api"
docker push "${ECR_API_URL}:v1.1.0"

echo "[2/4] Iniciando monitoreo HTTP continuo contra http://${ALB_DNS}/api/health..."
(
  while true; do
    ts="$(date +"%H:%M:%S")"
    resp="$(curl -s -w " HTTP:%{http_code}" "http://${ALB_DNS}/api/health" || echo "ERROR HTTP:000")"
    echo "[$ts] $resp" | tee -a "$LOG_FILE" >/dev/null
    sleep 0.5
  done
) &
CURL_PID=$!
sleep 3

echo "Aplicando RollingUpdate a v1.1.0 (maxUnavailable=0, maxSurge=1)..."
kubectl patch configmap api-config -n andes-prod --type merge -p '{"data":{"APP_VERSION":"v1.1.0"}}'
kubectl set image deployment/api api="${ECR_API_URL}:v1.1.0" -n andes-prod
kubectl rollout status deployment/api -n andes-prod --timeout=180s
sleep 3

kill "$CURL_PID" 2>/dev/null || true
wait "$CURL_PID" 2>/dev/null || true
CURL_PID=""

total_reqs="$(wc -l < "$LOG_FILE" | tr -d ' ')"
err_reqs="$(grep -cv "HTTP:200" "$LOG_FILE" || true)"
echo "Resumen RollingUpdate -> Total: $total_reqs | Errores != 200: $err_reqs"
head -n 3 "$LOG_FILE"
tail -n 3 "$LOG_FILE"

echo "[3/4] Desplegando versión rota v1.2.0-broken intencionalmente..."
kubectl set image deployment/api api="${ECR_API_URL}:v1.2.0-broken" -n andes-prod
kubectl rollout status deployment/api -n andes-prod --timeout=35s || true

kubectl get pods -n andes-prod -l app=api
BROKEN_POD="$(kubectl get pods -n andes-prod -l app=api --sort-by=.metadata.creationTimestamp -o jsonpath='{.items[-1].metadata.name}')"
if [ -n "$BROKEN_POD" ]; then
  kubectl describe pod "$BROKEN_POD" -n andes-prod | tail -n 25
  kubectl logs "$BROKEN_POD" -n andes-prod || true
fi

echo "[4/4] Ejecutando rollback con kubectl rollout undo..."
kubectl rollout undo deployment/api -n andes-prod
kubectl rollout status deployment/api -n andes-prod --timeout=180s
kubectl rollout history deployment/api -n andes-prod
kubectl get pods -n andes-prod -l app=api

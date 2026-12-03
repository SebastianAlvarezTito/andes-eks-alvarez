#!/usr/bin/env bash
set -euo pipefail
# Evita la traducción automática de rutas POSIX en Git Bash (Windows)
export MSYS_NO_PATHCONV=1

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
cd "$ROOT_DIR"

if ! command -v k6 >/dev/null 2>&1; then
  echo "ERROR: 'k6' no está instalado. Instálalo (ej. winget install k6.k6) antes de continuar."
  exit 1
fi

ALB_DNS="$(kubectl get ingress andes-ingress -n andes-prod -o jsonpath='{.status.loadBalancer.ingress[0].hostname}')"
if [ -z "$ALB_DNS" ]; then
  echo "ERROR: No se encontró el hostname del ALB en el Ingress 'andes-ingress'."
  exit 1
fi

BASE_URL="http://${ALB_DNS}"
echo "Objetivo de prueba de carga: $BASE_URL"
echo "Para monitorear el HPA en otra terminal:"
echo "  export MSYS_NO_PATHCONV=1 && kubectl get hpa -n andes-prod -w"
echo ""
echo "Iniciando prueba k6 (3.5 minutos)..."
k6 run -e BASE_URL="$BASE_URL" "load-test/k6-script.js"

echo ""
echo "Estado del HPA y pods tras la prueba:"
kubectl get hpa -n andes-prod
kubectl top pods -n andes-prod || true

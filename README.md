# Andes Market — Despliegue de Infraestructura K8s en AWS (S09 AP7)

Migración de **Andes Market** a una arquitectura de 3 capas sobre **Amazon EKS** (`us-east-1`), automatizada con **Terraform**, **Docker + Amazon ECR**, **Kubernetes (ALB Ingress + HPA + PostgreSQL)**, **GitHub Actions** y observabilidad en **Amazon CloudWatch**, adaptada a **AWS Academy Learner Lab (`LabRole`)** y **Windows (Git Bash)**.

---

## Estructura del repositorio

```text
andes-eks-alvarez/
├── .github/workflows/
│   └── deploy.yml                 # Pipeline CI/CD en push a main (apps/api/**)
├── apps/
│   ├── api/                       # FastAPI + PostgreSQL + /api/stress (imagen no-root)
│   └── frontend/                  # Nginx unprivileged puerto 8080 + Vanilla JS
├── docs/
│   ├── evidencias/                # Capturas de validación de las 9 fases
│   └── informe-plantilla.md       # Plantilla de informe final (portada, fases, costos y preguntas)
├── infra/                         # Terraform >= 1.6 (VPC, 1 NAT GW, EKS, 2 nodos c7i-flex.large, ECR)
├── k8s/                           # Manifiestos YAML en namespace andes-prod
├── load-test/
│   └── k6-script.js               # Prueba de carga 3.5 min (hasta 50 VUs) para HPA
├── scripts/                       # Scripts Bash compatibles con Windows Git Bash
│   ├── 01-deploy-infra.sh
│   ├── 02-build-push-deploy.sh
│   ├── 03-test-hpa.sh
│   ├── 04-test-rollout-rollback.sh
│   └── 99-destroy-all.sh
├── .gitignore
└── README.md
```

---

## Requisitos previos (Windows + Git Bash)

- **AWS CLI v2**, **Terraform >= 1.6**, **kubectl**, **Helm 3**, **Docker Desktop** y **k6**.
- Credenciales temporales activas de **AWS Academy Learner Lab (`voclabs`)** exportadas en la sesión de Git Bash:

```bash
export AWS_ACCESS_KEY_ID="..."
export AWS_SECRET_ACCESS_KEY="..."
export AWS_SESSION_TOKEN="..."
export AWS_DEFAULT_REGION="us-east-1"
aws sts get-caller-identity
```

> **Notas operativas sobre AWS Academy (`voclabs`):**
> - No se crean roles IAM, políticas IAM, proveedores OIDC ni AWS Budgets (`AccessDenied`); el clúster y los nodos usan el rol preexistente `arn:aws:iam::213752415541:role/LabRole`.
> - Dado que IMDSv2 en los nodos de laboratorio tiene `hop-limit=1` (responde `401` desde la red de clúster sin OIDC), `aws-load-balancer-controller` y `aws-for-fluent-bit` se despliegan con `hostNetwork=true` y `dnsPolicy=ClusterFirstWithHostNet` sin anotación `role-arn`, leyendo `LabRole` directamente del host.
> - Por la misma restricción sobre `aws-ebs-csi-driver`, el `StatefulSet` de PostgreSQL monta `/var/lib/postgresql/data` sobre `emptyDir: {}` en lugar de un PVC EBS `gp3`.

---

## Guía de creación y ejecución paso a paso (Git Bash)

### 1. Aprovisionar red, clúster EKS, ECR y complementos (Fases 1, 2 y 3)

```bash
chmod +x scripts/*.sh
./scripts/01-deploy-infra.sh
```

Este script ejecuta `terraform init/plan/apply` en `infra/`, configura `kubectl` con `aws eks update-kubeconfig` e instala vía Helm:
- `metrics-server`
- `aws-load-balancer-controller` (`hostNetwork=true`, `dnsPolicy=ClusterFirstWithHostNet`)
- `aws-for-fluent-bit` (`hostNetwork=true`, `dnsPolicy=ClusterFirstWithHostNet`, logs hacia `/aws/eks/andes-eks-alvarez/containers`)

### 2. Construir imágenes, publicar en ECR y desplegar la aplicación (Fases 4, 5 y 6)

Opcionalmente define la contraseña de PostgreSQL antes de ejecutar (si no existe `k8s/01-db-secret.yaml`, el script la genera localmente a partir de `k8s/01-db-secret.example.yaml` sin subirla a Git):

```bash
export DB_PASSWORD="TuPasswordSeguro2026"
./scripts/02-build-push-deploy.sh
```

Verifica que la URL pública del ALB responda tanto en `/` (Frontend) como en `/api/products` y `/api/health`.

### 3. Prueba de carga y autoescalado HPA (Fase 7)

Abre una **segunda terminal de Git Bash** para observar el escalado en vivo:

```bash
export MSYS_NO_PATHCONV=1
kubectl get hpa -n andes-prod -w
```

En la terminal principal ejecuta:

```bash
./scripts/03-test-hpa.sh
```

### 4. Actualización sin cortes (`v1.1.0`) y rollback (`v1.2.0-broken`) (Fase 8)

```bash
./scripts/04-test-rollout-rollback.sh
```

### 5. Pipeline CI/CD con GitHub Actions (Fase 9)

Configura estos **Repository Secrets** en GitHub (`Settings -> Secrets and variables -> Actions`) con las credenciales vigentes de tu sesión `voclabs`:
- `AWS_ACCESS_KEY_ID`
- `AWS_SECRET_ACCESS_KEY`
- `AWS_SESSION_TOKEN`

Cualquier cambio en `apps/api/**` sobre la rama `main` disparará `.github/workflows/deploy.yml`, construyendo la imagen con tag `${GITHUB_SHA}` y actualizando `deployment/api` en EKS.

---

## Destrucción total de recursos (obligatorio al terminar)

Para evitar consumo de créditos y penalizaciones, elimina primero el Ingress/namespace (para que AWS destruya el ALB), luego los charts Helm y finalmente Terraform, verificando que no queden recursos huérfanos:

```bash
./scripts/99-destroy-all.sh
```

---

## Video de demostración (5 a 8 minutos)

- **Enlace al video:** https://drive.google.com/file/d/14G5_DUJTgTMMEq0ZrCB8AIsqmlcuqoQL/view?usp=sharing
- **Contenido cubierto:** Recorrido de la aplicación mediante la URL pública del ALB, prueba de escalado HPA con `k6` en vivo y explicación del pipeline en GitHub Actions.

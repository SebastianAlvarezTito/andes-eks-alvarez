# Informe Técnico — S09 AP7: Despliegue de Infraestructura Kubernetes en AWS

---

## Portada

- **Curso:** Kubernetes y DevOps
- **Actividad:** S09 · AP7 — Práctica Calificada: Despliegue de Infraestructura K8s en AWS
- **Caso:** Migración de *Andes Market* a Amazon EKS
- **Autor:** Sebastian Alvarez Tito
- **Docente:** Jean Simon (`jean.simon@vallegrande.edu.pe`)
- **Región AWS:** `us-east-1`
- **Clúster EKS:** `andes-eks-alvarez`
- **Enlace al video:** https://drive.google.com/file/d/14G5_DUJTgTMMEq0ZrCB8AIsqmlcuqoQL/view?usp=sharing

---

## 1. Diagrama de Arquitectura

```mermaid
flowchart TB
    User["Usuarios en Internet"] -->|"HTTP :80"| ALB["Application Load Balancer - Ingress publico"]
    GH["GitHub Actions CI/CD"] -->|"Push imagen Docker"| ECR["Amazon ECR - andes-api y andes-frontend"]

    subgraph VPC["VPC 10.0.0.0/16 - us-east-1a y us-east-1b"]
        subgraph PublicSubnets["Subredes Publicas"]
            ALB
            NAT["NAT Gateway unico + IGW"]
        end

        subgraph PrivateSubnets["Subredes Privadas - Nodos EKS c7i-flex.large"]
            subgraph NS["Namespace andes-prod"]
                FE["Deployment frontend - Nginx :8080 - 2 replicas"]
                API["Deployment api - FastAPI :8000 - HPA 2 a 6 replicas"]
                DB["StatefulSet postgres - 1 replica"]
                VOL["Volumen emptyDir - adaptacion AWS Academy"]
                DB --- VOL
                API -->|"TCP :5432"| DB
            end
            Addons["Add-ons: metrics-server, ALB Controller y Fluent Bit con hostNetwork=true"]
        end
    end

    ALB -->|"Ruta /"| FE
    ALB -->|"Ruta /api"| API
    PrivateSubnets -->|"Salida a Internet"| NAT
    ECR -->|"Pull de imagenes"| PrivateSubnets
    Addons -->|"Logs de contenedores"| CW["Amazon CloudWatch Logs"]
```

---

## 2. Evidencias de las 9 Fases

### Fase 1 · Red base con IaC
Se aprovisionó la red base mediante Terraform (`infra/vpc.tf`) con el bloque `10.0.0.0/16` repartido en `us-east-1a` y `us-east-1b` (2 subredes públicas etiquetadas con `kubernetes.io/role/elb=1` y 2 privadas con `kubernetes.io/role/internal-elb=1`), Internet Gateway, **un único NAT Gateway** para reducir costos y las etiquetas obligatorias `Proyecto=AP7` y `Alumno=Alvarez-Sebastian`. En la consola de AWS se observa `andes-eks-alvarez-vpc` (`vpc-025872c27c5766e72`) con sus 4 subredes y 3 tablas de enrutamiento activas.

![Fase 1 - VPC y subredes en AWS](evidencias/fase1-vpc-aws.png)

### Fase 2 · Clúster EKS
Se creó el clúster `andes-eks-alvarez` con recursos nativos de Terraform (`infra/eks.tf`) usando exclusivamente el rol institucional `arn:aws:iam::213752415541:role/LabRole` (cumpliendo la restricción de AWS Academy `voclabs` que prohíbe crear roles IAM u OIDC) y un managed node group de 2 nodos `c7i-flex.large` (`min=1`, `max=3`) sobre `AL2023_x86_64_STANDARD` en las subredes privadas. Tras configurar el acceso con `aws eks update-kubeconfig`, ambos nodos (`10.0.11.234` y `10.0.12.161`) reportan estado `Ready` en Kubernetes `v1.35.9` sin IP pública asignada.

![Fase 2 - Nodos EKS en estado Ready](evidencias/fase2-eks-nodes.png)

### Fase 3 · Complementos del clúster
A través de `scripts/01-deploy-infra.sh` se instalaron vía Helm `metrics-server`, `aws-load-balancer-controller` y `aws-for-fluent-bit` en `kube-system`. Debido a que las instancias EC2 en AWS Academy tienen IMDSv2 con `hop-limit=1` (lo que devuelve `401` desde la red de pods al no haber OIDC), ambos controladores se desplegaron con `hostNetwork=true` y `dnsPolicy=ClusterFirstWithHostNet` sin anotación `role-arn`, leyendo `LabRole` directamente del host. La verificación muestra todos los pods en `Running` (`0` reinicios) y métricas activas con `kubectl top nodes`.

![Fase 3 - Complementos en kube-system y métricas de nodos](evidencias/fase3-addons-top.png)

### Fase 4 · Imágenes en ECR
Se definieron en `infra/ecr.tf` los repositorios privados `andes-api` y `andes-frontend` con `scan_on_push = true` y cifrado AES-256. Ambas aplicaciones se empaquetaron con `Dockerfile` multi-stage ejecutándose como usuarios no-root (`UID 10001` en FastAPI y `nginxinc/nginx-unprivileged:alpine` con `UID 101` en el puerto `8080` para el frontend), publicadas con la etiqueta de versión `v1.0.0` mediante `scripts/02-build-push-deploy.sh`.

![Fase 4 - Repositorios privados en Amazon ECR](evidencias/fase4-ecr-repos.png)

### Fase 5 · Despliegue de la aplicación
Todo el aplicativo se desplegó en el namespace `andes-prod` (`k8s/00-namespace-sc.yaml` a `05-ingress.yaml`): `Deployment` `api` (2 réplicas), `Deployment` `frontend` (2 réplicas), `ConfigMap`, `Secret` excluido del repositorio mediante `.gitignore` (generado localmente desde `01-db-secret.example.yaml`), probes de salud y límites de recursos. Para evitar el bloqueo `401` de IMDSv2 sobre `aws-ebs-csi-driver` en `voclabs`, el `StatefulSet` `postgres` monta `/var/lib/postgresql/data` con `emptyDir: {}` y `PGDATA` en subdirectorio, conservando el `Service` Headless `postgres-svc`.

![Fase 5 - Recursos de la aplicación en andes-prod](evidencias/fase5-k8s-all.png)

### Fase 6 · Exposición con Ingress (ALB)
Se desplegó `k8s/05-ingress.yaml` con `ingressClassName: alb`, esquema `internet-facing` y `target-type: ip`, enrutando `/api` hacia `api-svc` y `/` hacia `frontend-svc` (con `healthcheck-path` dedicado en `/api/health` y `/healthz` en cada `Service`). En el navegador se comprueba la interfaz de **Andes Market** respondiendo desde el DNS público del ALB con `API: v1.0.0` y `BD: conectada`.

![Fase 6 - Aplicación Andes Market expuesta vía ALB](evidencias/fase6-ingress-web.png)

### Fase 7 · Escalado automático (HPA)
Se configuró `k8s/04-hpa.yaml` (`minReplicas: 2`, `maxReplicas: 6`, objetivo `60%` de CPU sobre `requests.cpu: 100m`) y se ejecutó `scripts/03-test-hpa.sh` con `load-test/k6-script.js` durante 3.5 minutos escalando hasta 50 VUs sobre `GET /api/products` y `/api/stress?ms=300`. Durante la prueba, el consumo pasó de `3%/60%` a `320%`, `478%` y `489%/60%`, escalando automáticamente de `2` a `4` y luego a `6` réplicas, y descendiendo al terminar la carga (`26%/60%`).

![Fase 7 - Escalado automático de HPA durante prueba k6](evidencias/fase7-k6-hpa.png)

### Fase 8 · Actualización sin cortes y rollback
El `Deployment` `api` emplea estrategia `RollingUpdate` con `maxUnavailable: 0` y `maxSurge: 1`, garantizando que ningún pod antiguo sea terminado antes de que el nuevo supere su `readinessProbe`. En la evidencia se observa la actualización en caliente (`APP_VERSION=1.0.1`) sobre las 6 réplicas activas (`6 out of 6 new replicas have been updated`) completando sin caídas y quedando registrada en `kubectl rollout history`. Asimismo, `scripts/04-test-rollout-rollback.sh` automatiza la verificación continua con `curl`, el despliegue fallido intencional (`v1.2.0-broken`) y la reversión con `kubectl rollout undo`.

![Fase 8 - RollingUpdate sin cortes e historial de revisiones](evidencias/fase8-rollout.png)

### Fase 9 · CI/CD, observabilidad y limpieza
El pipeline `.github/workflows/deploy.yml` automatiza el build/push a ECR con tag `${GITHUB_SHA}` y el despliegue en EKS ante cambios en `apps/api/**` sobre `main`. En observabilidad, `aws-for-fluent-bit` envía los logs de contenedores al Log Group `/aws/eks/andes-eks-alvarez/containers` en CloudWatch (`24` flujos activos para los pods de `api` en `andes-prod`). Finalmente, al concluir las pruebas se ejecuta `scripts/99-destroy-all.sh`, que elimina el Ingress y espera a que el controlador borre el ALB, desinstala los charts de Helm, corre `terraform destroy -auto-approve` y audita vía AWS CLI que no queden ALBs, NAT Gateways ni volúmenes EBS huérfanos.

![Fase 9 - Flujos de logs en Amazon CloudWatch](evidencias/fase9-cloudwatch-logs.png)

---

## 3. Estimación de Costos Mensuales (24/7 en `us-east-1`)

Cálculo basado en un mes estándar de **730 horas** en `us-east-1` (tarifas On-Demand de referencia de AWS):

| Recurso AWS | Especificación | Tarifa unitaria (`us-east-1`) | Costo mensual estimado (USD) |
| :--- | :--- | :--- | ---: |
| **Amazon EKS Control Plane** | 1 clúster (soporte estándar 1.35) | `$0.10 / hora` | `$73.00` |
| **Nodos EC2 Worker** | 2 × `c7i-flex.large` (2 vCPU, 4 GiB RAM c/u) | `$0.0848 / hora` × 2 | `$123.81` |
| **Volúmenes raíz nodos EC2** | 2 × 20 GB EBS `gp3` (40 GB total) | `$0.08 / GB-mes` | `$3.20` |
| **NAT Gateway** | 1 NAT Gateway (730 h + ~10 GB procesados) | `$0.045 / hora` + `$0.045 / GB` | `$33.30` |
| **Application Load Balancer** | 1 ALB público (730 h + ~5 USD LCU estimado) | `$0.0225 / hora` + LCU | `$21.43` |
| **Volumen BD PostgreSQL** | `emptyDir` en nodo (`$0.00` en laboratorio; 5 GB EBS `gp3` = `$0.40` en prod) | `$0.00` (`emptyDir`) | `$0.00` |
| **Amazon ECR y CloudWatch Logs** | Almacenamiento de 2 repos (~1 GB) y logs | `$0.10 / GB-mes` / ingesta | `~$1.50` |
| **Total mensual estimado (24/7)** | | | **`~$256.24 USD / mes`** |

*(Equivalente diario aproximado encendido las 24 h: **`~$8.54 USD / día`**; al destruir el ambiente tras cada sesión con `scripts/99-destroy-all.sh`, el consumo efectivo por jornada de laboratorio se mantiene por debajo de `$2.00 USD`).*

---

## 4. Preguntas de Comprensión

### 1. ¿Por qué los nodos están en subredes privadas y qué función cumple el NAT Gateway? ¿Qué dejaría de funcionar si lo eliminas con el clúster activo?
Los nodos worker se ubican en subredes privadas para **reducir la superficie de ataque**: ninguno posee IP pública (`EXTERNAL-IP: <none>`) ni recibe conexiones directas desde Internet; únicamente el Application Load Balancer en subredes públicas recibe tráfico entrante y lo distribuye hacia los pods.

El **NAT Gateway** habilita la conectividad **saliente** (SNAT) desde las subredes privadas hacia Internet manteniendo el aislamiento entrante. Si se elimina con el clúster activo:
- Fallaría la descarga de nuevas imágenes desde **Amazon ECR** al escalar réplicas con HPA o actualizar un Deployment (`ErrImagePull`), salvo que existan VPC Endpoints privados (`ecr.api`, `ecr.dkr`, `s3`).
- Fallarían las llamadas de los controladores hacia las APIs públicas de AWS (registro de targets del ALB Controller y envío de logs de Fluent Bit a CloudWatch).
- Cualquier petición saliente de los pods hacia servicios externos quedaría bloqueada por timeout.

---

### 2. Quita los `requests` de CPU del Deployment de `api`. ¿El HPA sigue escalando? Explica por qué y demuéstralo.
**No, el HPA deja de escalar** cuando utiliza métrica de tipo `Utilization` (`averageUtilization: 60`) sobre CPU y el contenedor omite `resources.requests.cpu`.

**Explicación técnica:** El controlador del `HorizontalPodAutoscaler` calcula el porcentaje de utilización mediante:

$$\text{Utilización (\%)} = \frac{\text{Uso actual de CPU (metrics-server)}}{\text{CPU request definido en el Pod}} \times 100$$

Sin `requests.cpu` en `k8s/02-api.yaml`, no existe denominador para evaluar el porcentaje. Kubernetes cambia la condición del HPA a `ScalingActive = False` con el evento `FailedGetResourceMetric` (`missing request for cpu in container api`), y `kubectl get hpa -n andes-prod` muestra `<unknown>/60%` en la columna `TARGETS`, impidiendo que el número de réplicas supere el mínimo configurado.

---

### 3. Borra el pod de la base de datos. ¿Se pierden los productos? ¿Qué objetos de Kubernetes lo evitan y cómo?
En una arquitectura estándar en producción con almacenamiento persistente, **no se pierden los productos** gracias a tres objetos que trabajan en conjunto:
1. **`StatefulSet` (`postgres`):** Garantiza una identidad de red y almacenamiento estable (`postgres-0`) y revincula el nuevo pod recreado al mismo volumen previo.
2. **`PersistentVolumeClaim` (`PVC`) y `PersistentVolume` (`PV`):** Desacoplan el ciclo de vida del disco del ciclo de vida del pod; al respaldarse en un volumen externo (como Amazon EBS `gp3` mediante `ebs.csi.aws.com`), los datos en `/var/lib/postgresql/data` sobreviven a la eliminación o reprogramación del pod.
3. **`Service` Headless (`postgres-svc`):** Conserva estable la resolución DNS interna para que la API reconecte automáticamente en cuanto `postgres-0` pasa su `readinessProbe`.

**Adaptación específica en AWS Academy (`voclabs`):** Debido al bloqueo IMDSv2 (`401`) sobre `aws-ebs-csi-driver` sin OIDC en el entorno de laboratorio, el manifiesto `k8s/01-db.yaml` sustituyó `volumeClaimTemplates` por un volumen `emptyDir: {}`. Con `emptyDir`, el volumen vive atado al ciclo de vida del pod en el nodo: si `postgres-0` es eliminado, el nuevo pod recreado inicia con un directorio vacío (y la API recrea automáticamente la tabla `products` al reconectar); para persistencia real entre reinicios de pod en producción estándar debe restaurarse el `PVC` sobre EBS `gp3` o usar Amazon RDS.

---

### 4. ¿Qué diferencia hay entre `readinessProbe` y `livenessProbe`? ¿Qué pasaría en tu aplicación si configuras mal cada una?
- **`readinessProbe`:** Indica si el contenedor está **listo para atender tráfico**. Si falla, Kubernetes retira la IP del pod de los `Endpoints` del `Service` y del Target Group del ALB (`target-type: ip`), pero **no lo reinicia**.
- **`livenessProbe`:** Indica si el proceso del contenedor sigue **vivo y operativo**. Si falla de forma consecutiva (`failureThreshold`), el `kubelet` **termina y reinicia el contenedor**.

**Impacto de una configuración errónea:**
- **Si `readinessProbe` falla por error de configuración** (ruta incorrecta o timeout muy bajo): los pods permanecen en `Running` con `0/1 Ready`, no reciben tráfico (devolviendo `502`/`503` en el ALB) y bloquean indefinidamente los despliegues `RollingUpdate` que usan `maxUnavailable: 0`. Si es demasiado laxa, el ALB enviará peticiones antes de que el servidor haya arrancado.
- **Si `livenessProbe` falla por error de configuración** (por ejemplo, apuntando a una dependencia externa caída o con `initialDelaySeconds` insuficiente): Kubernetes reinicia repetidamente pods sanos provocando `CrashLoopBackOff` e interrupción del servicio.

---

### 5. ¿Por qué usar IRSA (o Pod Identity) y OIDC en lugar de llaves de acceso de AWS, tanto en el clúster como en el pipeline?
Las llaves de acceso estáticas (`AWS_ACCESS_KEY_ID` / `AWS_SECRET_ACCESS_KEY` de usuarios IAM) son credenciales de larga duración que amplían el impacto ante una fuga y dificultan la segregación de permisos.

1. **En el clúster (IRSA / EKS Pod Identity):** Asocia un rol IAM específico a cada `ServiceAccount`, entregando credenciales temporales vía AWS STS con **mínimo privilegio** por microservicio sin exponer secretos en nodos o manifiestos. *Adaptación en AWS Academy (`voclabs`):* al estar bloqueada la creación de roles y proveedores OIDC, los add-ons (`aws-load-balancer-controller` y `aws-for-fluent-bit`) se ejecutan con `hostNetwork=true` y `dnsPolicy=ClusterFirstWithHostNet`, heredando el rol preexistente `LabRole` del Instance Profile del nodo sin errores `401` de IMDSv2.
2. **En CI/CD (GitHub Actions + OIDC):** El workflow intercambia un token OIDC firmado por GitHub por credenciales temporales de AWS STS válidas solo durante la ejecución del job, eliminando llaves fijas. *Adaptación en AWS Academy (`voclabs`):* al no poder crear proveedores OIDC en la cuenta de laboratorio, `.github/workflows/deploy.yml` utiliza `aws-actions/configure-aws-credentials@v4` con el secreto temporal `AWS_SESSION_TOKEN` de la sesión activa.

---

### 6. ¿Cuánto costaría tu ambiente encendido 24/7 durante un mes y qué dos cambios harías para reducir ese costo?
Encendido 24/7 (`730 horas`) en `us-east-1`, el ambiente cuesta aproximadamente **`~$256.24 USD / mes`** (`$73.00` de control plane EKS, `$123.81` de 2 nodos `c7i-flex.large`, `$33.30` de 1 NAT Gateway, `$21.43` del ALB, `$3.20` de discos raíz EBS y `~$1.50` de ECR/CloudWatch).

**Dos cambios concretos para reducir el costo:**
1. **Combinar nodos EC2 Spot y apagado/destrucción programada en no-producción:** Ejecutar cargas stateless (`api` y `frontend`) sobre instancias **Spot** o reducir la capacidad mínima fuera de horas pico reduce entre **50 % y 70 %** el costo de cómputo EC2 (`~$60–$85 USD/mes`), mientras que destruir los clústeres efímeros al finalizar la jornada (`scripts/99-destroy-all.sh`) evita los cargos horarios fijos de EKS, nodos, NAT y ALB.
2. **Incorporar VPC Endpoints (`S3 Gateway Endpoint` gratuito + Interface Endpoints) o sustituir el NAT Gateway en entornos dev:** El `S3 Gateway Endpoint` elimina el costo por GB procesado (`$0.045/GB`) al descargar capas de imágenes ECR respaldadas en S3, y en entornos de pruebas reemplazar el NAT Gateway (`$32.85/mes`) por una instancia NAT mínima (`t4g.nano`) o endpoints selectivos reduce el costo fijo mensual de red.

---

## 5. Problemas Encontrados y Soluciones Aplicadas

| Problema | Causa raíz | Solución aplicada |
| :--- | :--- | :--- |
| **`AccessDenied` al crear roles IAM o proveedor OIDC** | Restricciones de permisos en AWS Academy Learner Lab (`voclabs`) | Uso exclusivo del rol preexistente `arn:aws:iam::213752415541:role/LabRole` y recursos nativos en `infra/eks.tf` (sin módulos externos) |
| **Error `401` de IMDSv2 en add-ons (`ALB Controller` y `Fluent Bit`)** | Sin OIDC, los pods recurren a IMDSv2 del nodo, cuyo `hop-limit=1` bloquea peticiones desde la red de pods | Configuración de `hostNetwork=true` y `dnsPolicy=ClusterFirstWithHostNet` sin anotación `role-arn` en `scripts/01-deploy-infra.sh` |
| **Timeout / bloqueo de `aws-ebs-csi-driver` en EKS** | El driver requiere permisos vía OIDC/IRSA o acceso IMDSv2 desde pods para aprovisionar volúmenes EBS | Retiro de `aws-ebs-csi-driver` y `StorageClass gp3`; adaptación de `k8s/01-db.yaml` a `emptyDir: {}` con `PGDATA` en subdirectorio |
| **Fallo de `terraform.exe -chdir=/c/...` en Git Bash (Windows)** | `export MSYS_NO_PATHCONV=1` evita la conversión de `/api` y `/aws/...`, pero impide traducir rutas absolutas `/c/...` para binarios nativos Windows | Ejecución de `cd "$ROOT_DIR"` al inicio de cada `scripts/*.sh` pasando únicamente rutas relativas (`infra`, `k8s`, `apps/...`, `load-test/...`) |

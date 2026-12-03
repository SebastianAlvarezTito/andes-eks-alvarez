variable "aws_region" {
  description = "Región de AWS donde se desplegará la infraestructura"
  type        = string
  default     = "us-east-1"
}

variable "cluster_name" {
  description = "Nombre del clúster Amazon EKS"
  type        = string
  default     = "andes-eks-alvarez"
}

variable "kubernetes_version" {
  description = "Versión de Kubernetes con soporte estándar vigente en EKS"
  type        = string
  default     = "1.35"
}

variable "lab_role_arn" {
  description = "ARN del rol IAM preexistente en AWS Academy Learner Lab (voclabs)"
  type        = string
  default     = "arn:aws:iam::213752415541:role/LabRole"
}

variable "project_tag" {
  description = "Etiqueta obligatoria de proyecto"
  type        = string
  default     = "AP7"
}

variable "student_tag" {
  description = "Etiqueta obligatoria del estudiante"
  type        = string
  default     = "Alvarez-Sebastian"
}

variable "vpc_cidr" {
  description = "Bloque CIDR principal de la VPC"
  type        = string
  default     = "10.0.0.0/16"
}

variable "availability_zones" {
  description = "Zonas de disponibilidad para las subredes públicas y privadas"
  type        = list(string)
  default     = ["us-east-1a", "us-east-1b"]
}

variable "public_subnet_cidrs" {
  description = "Bloques CIDR de las 2 subredes públicas"
  type        = list(string)
  default     = ["10.0.1.0/24", "10.0.2.0/24"]
}

variable "private_subnet_cidrs" {
  description = "Bloques CIDR de las 2 subredes privadas"
  type        = list(string)
  default     = ["10.0.11.0/24", "10.0.12.0/24"]
}

variable "node_instance_types" {
  description = "Tipos de instancia EC2 para el managed node group"
  type        = list(string)
  default     = ["c7i-flex.large"]
}

variable "node_desired_size" {
  description = "Cantidad deseada de nodos en el node group"
  type        = number
  default     = 2
}

variable "node_min_size" {
  description = "Cantidad mínima de nodos en el node group"
  type        = number
  default     = 1
}

variable "node_max_size" {
  description = "Cantidad máxima de nodos en el node group"
  type        = number
  default     = 3
}

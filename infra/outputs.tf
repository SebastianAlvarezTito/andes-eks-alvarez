output "vpc_id" {
  description = "ID de la VPC creada para el clúster"
  value       = aws_vpc.main.id
}

output "public_subnet_ids" {
  description = "IDs de las subredes públicas"
  value       = aws_subnet.public[*].id
}

output "private_subnet_ids" {
  description = "IDs de las subredes privadas"
  value       = aws_subnet.private[*].id
}

output "nat_gateway_public_ip" {
  description = "IP pública del NAT Gateway"
  value       = aws_eip.nat.public_ip
}

output "cluster_name" {
  description = "Nombre del clúster Amazon EKS"
  value       = aws_eks_cluster.main.name
}

output "cluster_version" {
  description = "Versión de Kubernetes del clúster EKS"
  value       = aws_eks_cluster.main.version
}

output "cluster_endpoint" {
  description = "Endpoint del API Server de Kubernetes"
  value       = aws_eks_cluster.main.endpoint
}

output "cluster_certificate_authority_data" {
  description = "Certificado CA en base64 del clúster EKS"
  value       = aws_eks_cluster.main.certificate_authority[0].data
  sensitive   = true
}

output "ecr_frontend_url" {
  description = "URL del repositorio ECR para andes-frontend"
  value       = aws_ecr_repository.frontend.repository_url
}

output "ecr_api_url" {
  description = "URL del repositorio ECR para andes-api"
  value       = aws_ecr_repository.api.repository_url
}

output "update_kubeconfig_command" {
  description = "Comando para configurar kubectl contra el clúster EKS"
  value       = "aws eks update-kubeconfig --region ${var.aws_region} --name ${aws_eks_cluster.main.name}"
}

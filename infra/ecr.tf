resource "aws_ecr_repository" "frontend" {
  name                 = "andes-frontend"
  image_tag_mutability = "MUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    Name = "andes-frontend"
  }
}

resource "aws_ecr_repository" "api" {
  name                 = "andes-api"
  image_tag_mutability = "MUTABLE"
  force_delete         = true

  image_scanning_configuration {
    scan_on_push = true
  }

  tags = {
    Name = "andes-api"
  }
}

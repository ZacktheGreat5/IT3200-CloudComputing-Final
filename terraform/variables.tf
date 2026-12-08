variable "aws_region" {
  type    = string
  default = "us-west-2"
}

variable "project_name" {
  description = "Used for resource names. ECR requires lowercase."
  type        = string
  default     = "it3200-cloudcomputing-final"
}

variable "github_repo" {
  description = "GitHub repo allowed to push images, as owner/name"
  type        = string
}

variable "instance_type" {
  type    = string
  default = "t3.micro"
}
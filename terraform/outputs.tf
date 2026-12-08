output "website_url" {
  value = "http://${aws_eip.web.public_ip}"
}

output "ecr_repository_url" {
  value = aws_ecr_repository.website.repository_url
}

output "github_actions_role_arn" {
  value = aws_iam_role.github_actions.arn
}

output "instance_id" {
  value = aws_instance.web.id
}
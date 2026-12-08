# IT3200 Cloud Computing Final: Secure CI/CD Pipeline for a Containerized Website

## Project description
This project is an automated, secure deployment pipeline for a containerized website (Rent-A-Pet, a static HTML/CSS/JavaScript site from a previous course project). Every push to `main` is validated, tested, built into a Docker image, scanned for vulnerabilities, and pushed to Amazon ECR. An EC2 instance running Docker detects the new image and deploys it automatically, with no manual steps and no SSH access.

All infrastructure is created with Terraform, and all identities follow least privilege.

## Problem it addresses
Manual deployments are slow, error-prone, and often rely on long-lived credentials and open SSH ports. This project shows a safer approach:
- Infrastructure is reproducible code, not console clicks.
- GitHub authenticates to AWS with short-lived OIDC tokens, so no AWS keys are stored in GitHub.
- Bad code is stopped by automated tests before anything is built or deployed.
- The server pulls its own updates and has no SSH port open.

## Cloud provider and services
**AWS (us-west-2)**
- **Amazon ECR**: private container registry with scan-on-push
- **Amazon EC2**: Amazon Linux 2023 instance running Docker
- **Elastic IP**: stable public address
- **IAM**: roles, instance profile, and a GitHub OIDC trust
- **Security groups**: HTTP only
- **AWS Systems Manager (Session Manager)**: shell access without SSH

**Other tools:** Terraform, Docker, nginx, GitHub Actions, Trivy, HTMLHint

## Architecture

```mermaid
flowchart LR
    Dev[Developer] -->|git push to main| GH[GitHub Repository]
    GH --> CI[GitHub Actions]
    CI -->|1. Validate and test| T[HTMLHint, JS check, asset check, terraform validate]
    CI -->|2. Build image| B[Docker build and smoke test]
    CI -->|3. Scan| S[Trivy: fail on fixable CRITICAL]
    CI -->|4. OIDC, push-only role| ECR[(Amazon ECR)]
    EC2[EC2 + Docker] -->|every 60 s: pull latest, restart if changed| ECR
    Users[Users] -->|HTTP 80| EC2
```

(Diagram image: `docs/architecture.png`)

**How it works**
1. A push to `main` starts the GitHub Actions workflow.
2. The `test` and `terraform-validate` jobs check the HTML, JavaScript, referenced assets, and Terraform formatting and syntax.
3. The `build-and-push` job builds the image, runs a smoke test against the running container, scans it with Trivy, and authenticates to AWS using GitHub's OIDC token.
4. The image is pushed to ECR with two tags: the commit SHA and `latest`.
5. A systemd timer on the EC2 instance checks ECR every 60 seconds. When `latest` changes, it pulls the image and restarts the container.

## Repository structure
```
.
├── .github/workflows/ci-cd.yml   CI/CD pipeline
├── terraform/                    Infrastructure as code
│   ├── main.tf                   ECR, security group, EC2, Elastic IP
│   ├── iam.tf                    Instance role and GitHub Actions role
│   ├── variables.tf
│   ├── outputs.tf
│   └── user_data.sh.tftpl        Installs Docker and the auto-deploy timer
├── Project_8/                    Website source
├── tests/check-assets.sh         Asset validation test
├── Dockerfile                    nginx image serving the site
├── docs/                         Diagram and screenshots
└── README.md
```

## Prerequisites
- An AWS account and an IAM user with permissions to create EC2, ECR and IAM resources (used only from your local machine)
- [Terraform](https://developer.hashicorp.com/terraform/install) 1.5 or newer
- [AWS CLI](https://aws.amazon.com/cli/) configured with `aws configure`
- Git and a GitHub account
- The GitHub OIDC provider (`token.actions.githubusercontent.com`) must exist in the AWS account. In a fresh account, create it once in IAM, under Identity providers.

## Deployment

### 1. Provision the infrastructure
```bash
cd terraform
terraform init
terraform plan  -var="github_repo=ZacktheGreat5@229410842/IT3200-CloudComputing-Final@<repo-id>"
terraform apply -var="github_repo=ZacktheGreat5@229410842/IT3200-CloudComputing-Final@<repo-id>"
```
The `github_repo` value uses GitHub's numeric-ID format, because that's what appears in the OIDC token's `sub` claim for this account. Look up the repo ID at `https://api.github.com/repos/ZacktheGreat5/IT3200-CloudComputing-Final`.

Terraform outputs the website URL, ECR repository URL, instance ID and the GitHub Actions role ARN.

### 2. Configure GitHub
Add one repository secret under Settings, Secrets and variables, Actions:

| Secret | Value |
|---|---|
| `AWS_ROLE_ARN` | The `github_actions_role_arn` Terraform output |

No AWS access keys are stored anywhere.

### 3. Deploy
```bash
git push origin main
```
The pipeline builds and pushes the image. Within about a minute, the EC2 instance pulls it and the site is live at the `website_url` output.

### 4. Tear down
```bash
cd terraform
terraform destroy -var="github_repo=ZacktheGreat5@229410842/IT3200-CloudComputing-Final@<repo-id>"
```

## Identity management and permissions

| Identity | Type | Permissions | Why |
|---|---|---|---|
| GitHub Actions role | IAM role assumed through OIDC | `ecr:GetAuthorizationToken`, plus push and layer actions (`PutImage`, `InitiateLayerUpload`, `UploadLayerPart`, `CompleteLayerUpload`, `BatchCheckLayerAvailability`, `BatchGetImage`, `GetDownloadUrlForLayer`) on this one ECR repository only | The pipeline can publish images and nothing else |
| EC2 instance role | IAM role and instance profile | `AmazonEC2ContainerRegistryReadOnly`, `AmazonSSMManagedInstanceCore` | The server can pull images and accept Session Manager connections |
| Terraform operator | IAM user (local machine only) | Administrator-level access used to provision | Only used to run Terraform. Keys never enter the repository |

The GitHub role's trust policy only allows tokens from this specific repository and the `main` branch. Pull requests and other repositories cannot assume it.

## Security practices
- No credentials, keys, or Terraform state are committed (`.gitignore` excludes `*.tfstate`, `.terraform/`, `*.pem`, `*.tfvars`).
- GitHub authenticates through short-lived OIDC tokens instead of stored access keys.
- Least-privilege roles, scoped to a single repository and branch.
- The security group allows only inbound HTTP (port 80). There is no SSH, and shell access goes through Session Manager.
- EC2 enforces IMDSv2 and an encrypted root volume.
- ECR has scan-on-push, and the pipeline runs a Trivy scan that fails on fixable CRITICAL vulnerabilities.

## Testing and validation
| Test | Where | What it catches |
|---|---|---|
| HTMLHint | `test` job | Invalid or non-standard HTML |
| `node --check` | `test` job | JavaScript syntax errors |
| `tests/check-assets.sh` | `test` job | Missing or wrongly cased image paths |
| `terraform fmt -check` and `terraform validate` | `terraform-validate` job | Malformed or invalid infrastructure code |
| Container smoke test | `build-and-push` job | An image that doesn't serve `index.html` |
| Trivy image scan | `build-and-push` job | Known critical vulnerabilities |

**Run the tests locally**
```bash
npx htmlhint "Project_8/*.html"
node --check Project_8/myscript.js
bash tests/check-assets.sh
cd terraform && terraform fmt -check -recursive && terraform init -backend=false && terraform validate
```

**Real issues the pipeline caught**
- HTMLHint flagged `onMouseOver` and `onMouseOut` attributes that must be lowercase.
- Image paths written as `Images/` worked on Windows but returned 404 on the Linux container, because the real folder is `images/`. Linux file names are case-sensitive. The asset check now catches this before deployment.

## CI/CD pipeline
Defined in `.github/workflows/ci-cd.yml`:

| Job | Trigger | Steps |
|---|---|---|
| `test` | push and pull request | HTMLHint, JavaScript syntax check, asset check |
| `terraform-validate` | push and pull request | Format check, init, validate |
| `build-and-push` | push to `main`, after both jobs pass | Build image, smoke test, Trivy scan, OIDC login, push to ECR (SHA and `latest` tags) |

Deployment is pull-based. The EC2 instance polls ECR every 60 seconds through a systemd timer and redeploys when the image changes. Because images are tagged with the commit SHA, rolling back means running the previous tag.

## Screenshots

### Terraform
![Terraform plan](docs/screenshots/terraform-plan.png)
![Terraform apply](docs/screenshots/terraform-apply.png)

### AWS resources
![EC2 instance](docs/screenshots/ec2.png)
![Security group](docs/screenshots/security-group.png)
![ECR images](docs/screenshots/ecr.png)

### Identity and permissions
![GitHub Actions role](docs/screenshots/iam-github-role.png)
![EC2 instance role](docs/screenshots/iam-ec2-role.png)

### Testing
![Failing lint caught by pipeline](docs/screenshots/pipeline-fail.png)
![Passing pipeline](docs/screenshots/pipeline-pass.png)

### Application
![Website before update](docs/screenshots/site-before.png)
![Website after automatic update](docs/screenshots/site-after.png)

## Limitations and future improvements
- Terraform state is stored locally. A production setup would use an S3 backend with locking.
- A single EC2 instance has no high availability. An Auto Scaling group behind a load balancer with HTTPS would be the next step.
- The EC2 timer polls ECR every 60 seconds. An event-driven deploy (EventBridge to Systems Manager) would be faster.
- Security scanning could be extended with `tfsec` or `checkov` on the Terraform code.

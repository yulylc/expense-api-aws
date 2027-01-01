# expense-api-aws

A small expense-tracking API used as a vehicle to demonstrate production-style AWS infrastructure: infrastructure as code, least-privilege IAM, containerized deployment, and cost-aware design.

The app is intentionally simple. The infrastructure is the point.

> **Status:** Phase 1 complete. The API was deployed to ECS Fargate with Terraform, tested against DynamoDB and destroyed afterwards, so nothing is running now. Phase 2 is next.

## Roadmap

| Phase | Scope | Status |
|---|---|---|
| 1 | Containerized API on ECS Fargate, DynamoDB, ECR — all in Terraform | ✅ Done |
| 2 | Application Load Balancer + auto scaling, failure testing | Planned |
| 3 | CI/CD with GitHub Actions using OIDC (no stored AWS keys) | Planned |
| 4 | Observability: logs, metrics, alarms, tracing | Planned |
| 5 | AI feature: automatic expense categorization with Amazon Bedrock | Planned |

## API

| Method | Path | Description |
|---|---|---|
| `GET` | `/health` | Liveness check used by the ECS container health check |
| `POST` | `/expenses` | Create an expense |
| `GET` | `/expenses?month=YYYY-MM` | List expenses for a month, ordered by date |
| `GET` | `/expenses/summary?month=YYYY-MM` | Monthly total, overall and per category |

Interactive docs are served at `/docs`.

## Architecture

![Phase 1 architecture: a client reaches one Fargate task through the internet gateway; the task uses DynamoDB through a gateway endpoint, ECR and CloudWatch Logs](docs/images/architecture-phase-1.png)

Generated from [`docs/architecture.py`](docs/architecture.py). Dashed lines are calls Fargate makes to start and log the container; they leave through the internet gateway over HTTPS, since phase 1 has no NAT gateway or interface endpoints. The VPC also has two private subnets, which stay empty until phase 2.

**Current components**
- **App:** Python 3.13, FastAPI, Pydantic, boto3
- **Container:** Docker, `python:3.13-slim`, runs as a non-root user
- **Data:** Amazon DynamoDB (on-demand)
- **Images:** Amazon ECR
- **Compute:** Amazon ECS on Fargate (0.25 vCPU, 0.5 GB), one task
- **Network:** VPC with public and private subnets in two Availability Zones, DynamoDB gateway endpoint
- **Logs:** Amazon CloudWatch Logs, 7-day retention
- **IaC:** Terraform with remote state in S3 and native state locking

## Design decisions

### DynamoDB key design: query by month, never scan
DynamoDB is designed around access patterns, not tables. The API's read patterns are "expenses for a month" and "summary for a month", so:

- **Partition key:** `month` (`YYYY-MM`)
- **Sort key:** `sk` = `<spent_on>#<id>` — keeps items ordered by date and unique per expense

Every read is a `Query` against a single partition. `GET /expenses` requires a `month` parameter on purpose: listing *all* expenses would require a `Scan`, which reads (and bills) the entire table.

**Trade-off:** all writes for a month land in one partition. For a single-user app this is fine; with many concurrent users the key would include the user (e.g. `USER#<id>#2026-11`) to avoid a hot partition.

### Query pagination
A DynamoDB `Query` returns at most 1 MB per call. The repository follows `LastEvaluatedKey` until all pages are read — otherwise large months would return incomplete results without any error.

### Money as `Decimal`, not `float`
Floating point cannot represent values like `0.1` exactly. `Decimal` avoids rounding errors and is also what boto3 requires for DynamoDB numbers. DynamoDB does not keep trailing zeros, so `12.50` is returned as `12.5`; formatting is left to the client.

### Storage selected by configuration
The app uses DynamoDB when `EXPENSES_TABLE_NAME` is set and in-memory storage otherwise. The same code runs locally without AWS and in Fargate against the real table.

### Container
- Dependencies are installed in their own layer, so code-only changes rebuild in seconds.
- The process runs as a non-root user.
- `.dockerignore` keeps the virtualenv, git history and `.env` files out of the image.

### ECR
- **Immutable tags:** a tag always points to the same image, so it's always clear what code is running.
- **Scan on push:** every image is checked for known vulnerabilities.
- **Lifecycle policy:** only the 10 most recent images are kept.
- `force_delete = true` is a lab concession so `terraform destroy` works with images present; it would be `false` in production.

### Two IAM roles per task
- **Execution role:** used by Fargate to start the container. It can pull images from this ECR repository and write to this log group.
- **Task role:** used by the application code. It allows only `dynamodb:PutItem` and `dynamodb:Query`, on this table.

If the application is compromised, the attacker gets the task role only: no `Scan`, no deletes, no other tables. Both roles carry a permissions boundary.

### Public subnet in phase 1
The task runs in a public subnet with a public IP, and its security group accepts port 8000 from a single `/32` address. Running it in a private subnet would need a NAT gateway or interface endpoints to pull images and send logs, which adds a fixed hourly cost for a single test task.

**Trade-offs:** traffic is plain HTTP, so only test data is used, and the IP changes every time the task is replaced. Phase 2 moves the task to the private subnets, which are empty for now, behind a load balancer.

### No authentication in phase 1
The API has no login. Access is limited at the network level, to one IP address, and only test data is stored. That is enough for a short-lived test deployment and not for a public one: authentication and HTTPS have to be in place before the API is opened to anyone else.

### Task replacement, tested
I stopped the running task by hand. ECS started a new one without intervention, and the expense created earlier was still there because state lives in DynamoDB, not in the container. The new task had a different public IP and the API was unavailable during the replacement. A load balancer and more than one task address both problems in phase 2.

The API running on Fargate: an expense created and read back from DynamoDB, with the requests in CloudWatch Logs (client IP addresses redacted).

![API requests and CloudWatch logs from the Fargate task](docs/images/fargate-api-logs.png)

### Image vulnerabilities: fix or accept
The first ECR scan reported 2 critical and 17 high findings. The official base image did not include the latest Debian OpenSSL fix yet, so the Dockerfile runs `apt-get upgrade`. That left 2 critical and 5 high findings.

I rebuilt and scanned the image again on 2027-01-01, before this release: 2 critical and 7 high. The two new ones are in `glibc`. None of the nine had a fixed package in Debian 13 when I checked them, so each one was accepted for a reason:

| Package | Findings | Why it is accepted |
|---|---|---|
| `perl` | 2 critical, 1 high | The API never runs Perl |
| `util-linux` | 4 high | Command-line tools the API never calls; the process is not root |
| `glibc` | CVE-2026-146838 | Needs text in the CP1255 encoding, used only by the `yi_US` locale, which the container does not set |
| `glibc` | CVE-2026-146837 | Needs control of the `LANG` variable, which an HTTP request cannot change |

**Known gap:** ECR basic scanning covers operating system packages only. Python dependencies will be audited in the CI/CD phase.

### Terraform state
Remote state in S3 with native locking (`use_lockfile`), versioning, encryption, public access blocked and a bucket policy that denies non-TLS requests. The state bucket is created outside this project on purpose, so a `terraform destroy` can never delete its own state.

### DynamoDB backups
Point-in-time recovery is enabled: the table can be restored to any second in the last 35 days. Storage cost is negligible at this data size.

## Security

- **No long-term AWS keys.** Local access uses temporary credentials (`aws login`, MFA). Terraform runs as a dedicated deployer role that can only be assumed with MFA.
- **Least privilege.** The deployer role is scoped to the services this project uses, locked to one region, and cannot create IAM roles without a permissions boundary — closing the "create yourself an admin role" escalation path.
- **Secret scanning.** A gitleaks pre-commit hook blocks commits that contain credentials (verified with a fake token).
- **Permissions boundary.** [`bootstrap/workload-boundary.json`](bootstrap/workload-boundary.json) is the maximum any role in this project can have. It grants nothing by itself: a role gets only what both its own policy and the boundary allow. That is why `dynamodb:*` is acceptable there, while the task role is still limited to two actions on one table. The boundary also denies all IAM, Organizations and account changes.
- The deployer role and its trust policy are still managed outside this repository.

## Running locally

```bash
python -m venv .venv
# Windows: .\.venv\Scripts\Activate.ps1   |   Linux/macOS: source .venv/bin/activate
pip install -r requirements.txt
fastapi dev app/main.py           # in-memory storage
```

With Docker:

```bash
docker build -t expense-api:local .
docker run --rm -p 8000:8000 expense-api:local
```

Against the real DynamoDB table (after `terraform apply`):

```bash
export AWS_REGION=us-east-1
export EXPENSES_TABLE_NAME=expense-api-expenses
fastapi dev app/main.py
```

## Deploying and destroying

### Prerequisites

- Terraform 1.11 or later, Docker, and AWS CLI v2 with temporary credentials for your account
- An S3 bucket for the Terraform state, with versioning enabled
- The permissions boundary that both roles use. Create it once, with an identity that can manage IAM policies:

```bash
aws iam create-policy \
  --path /portfolio/ \
  --policy-name portfolio-workload-boundary \
  --policy-document file://bootstrap/workload-boundary.json
```

### Deploy

The order matters. The ECS service needs an image that already exists, and the image needs a repository to live in, so the repository is created first.

Commands are for bash, run from the repository root.

```bash
# 1. Configure: set your IP and the current commit SHA in terraform.tfvars
cp infra/example.tfvars infra/terraform.tfvars
terraform -chdir=infra init -backend-config="bucket=<your-state-bucket>"

# 2. Create only the image repository
terraform -chdir=infra apply -target=aws_ecr_repository.api

# 3. Build and push the image, tagged with the commit SHA
REPO=$(terraform -chdir=infra output -raw ecr_repository_url)
TAG=$(git rev-parse --short HEAD)
aws ecr get-login-password --region us-east-1 \
  | docker login --username AWS --password-stdin "${REPO%%/*}"
docker build --platform linux/amd64 --pull --no-cache -t "$REPO:$TAG" .
docker push "$REPO:$TAG"

# 4. Create everything else (read the "Plan:" line before applying)
terraform -chdir=infra plan -out=tfplan
terraform -chdir=infra apply tfplan
```

`-target` is used only for this first step. Every later change goes through a full plan.

### Test

The task gets a new public IP each time it starts, so look it up:

```bash
export AWS_REGION=us-east-1
aws ecs wait services-stable --cluster expense-api --services expense-api
TASK=$(aws ecs list-tasks --cluster expense-api --query 'taskArns[0]' --output text)
ENI=$(aws ecs describe-tasks --cluster expense-api --tasks "$TASK" \
  --query "tasks[0].attachments[0].details[?name=='networkInterfaceId'].value" --output text)
IP=$(aws ec2 describe-network-interfaces --network-interface-ids "$ENI" \
  --query 'NetworkInterfaces[0].Association.PublicIp' --output text)

curl "http://$IP:8000/health"     # {"status":"ok"}
```

### Destroy

```bash
terraform -chdir=infra destroy
terraform -chdir=infra state list   # prints nothing when everything is gone
```

This deletes the table with its data, the logs and the images, so the next deployment starts again at step 2. The state bucket is not managed here and stays.

## Cost

Estimate for `us-east-1`, checked against AWS pricing pages on 2027-01-01, before taxes and free tier.

| Resource | Per hour | If left running (730 h) |
|---|---|---|
| Fargate task, 0.25 vCPU and 0.5 GB | $0.012 | $9.01 |
| Public IPv4 address | $0.005 | $3.65 |
| DynamoDB gateway endpoint | $0 | $0 |
| **Total of fixed costs** | **$0.017** | **$12.66** |

DynamoDB, ECR and CloudWatch Logs are billed by use and are not in the table; test traffic costs cents. A three-hour session costs about $0.05 in fixed costs, and nothing keeps running after `terraform destroy`.

For comparison, one NAT gateway at $0.045 per hour would add about $33 a month before data charges, more than twice the cost of everything above.

Sources: [Fargate pricing](https://aws.amazon.com/fargate/pricing/), [VPC pricing](https://aws.amazon.com/vpc/pricing/).

## What I learned

- **Containers expose hidden dependencies.** The first image failed because `uvicorn` was missing from `requirements.txt` — `pip freeze` had been run outside the virtual environment. It worked on my machine only because it was installed locally.
- **Terraform files describe everything that should exist.** I once pasted `ecs.tf` over `ecr.tf`. `terraform validate` failed because other files still referenced the repository. Without those references, the plan would have proposed deleting it, which is why I read the `Plan:` line before every apply.
- **A tag does not prove what is inside an image.** The same commit can produce different images on different days. Only the digest identifies the exact one. I saw it again when I rebuilt an already published commit: ECR rejected the push because tags are immutable.
- **Destroying and redeploying is a real test.** `terraform destroy` also removed the image, which showed that a single `apply` cannot rebuild this project from zero. The deployment order above comes from that.

## What I would do differently

- **Separate runtime and development dependencies.** `requirements.txt` is a full `pip freeze`, so the image carries development tools it never uses. A smaller list means a smaller image and fewer findings to triage.
- **Start with the IAM bootstrap in Terraform.** The permissions boundary was created by hand, so deploying to another account still takes a manual step before `terraform apply`.
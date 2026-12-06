# expense-api-aws

A small expense-tracking API used as a vehicle to demonstrate production-style AWS infrastructure: infrastructure as code, least-privilege IAM, containerized deployment, and cost-aware design.

The app is intentionally simple. The infrastructure is the point.

> **Status:** Phase 1 in progress — API, container, DynamoDB table and ECR repository are done; networking and ECS Fargate deployment are next.

## Roadmap

| Phase | Scope | Status |
|---|---|---|
| 1 | Containerized API on ECS Fargate, DynamoDB, ECR — all in Terraform | 🚧 In progress |
| 2 | Application Load Balancer + auto scaling, failure testing | Planned |
| 3 | CI/CD with GitHub Actions using OIDC (no stored AWS keys) | Planned |
| 4 | Observability: logs, metrics, alarms, tracing | Planned |
| 5 | AI feature: automatic expense categorization with Amazon Bedrock | Planned |

## API

| Method | Path | Description |
|---|---|---|
| `GET` | `/health` | Liveness check for the load balancer / ECS |
| `POST` | `/expenses` | Create an expense |
| `GET` | `/expenses?month=YYYY-MM` | List expenses for a month, ordered by date |
| `GET` | `/expenses/summary?month=YYYY-MM` | Monthly total, overall and per category |

Interactive docs are served at `/docs`.

## Architecture

*TBD — architecture diagram (generated as code with the Python `diagrams` library) will be added once the Fargate deployment is complete.*

**Current components**
- **App:** Python 3.13, FastAPI, Pydantic, boto3
- **Container:** Docker, `python:3.13-slim`, runs as a non-root user
- **Data:** Amazon DynamoDB (on-demand)
- **Images:** Amazon ECR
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
Floating point cannot represent values like `0.1` exactly. `Decimal` avoids rounding errors and is also what boto3 requires for DynamoDB numbers.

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

### Terraform state
Remote state in S3 with native locking (`use_lockfile`), versioning, encryption, public access blocked and a bucket policy that denies non-TLS requests. The state bucket is created outside this project on purpose, so a `terraform destroy` can never delete its own state.

### DynamoDB backups
Point-in-time recovery is enabled: the table can be restored to any second in the last 35 days. Storage cost is negligible at this data size.

## Security

- **No long-term AWS keys.** Local access uses temporary credentials (`aws login`, MFA). Terraform runs as a dedicated deployer role that can only be assumed with MFA.
- **Least privilege.** The deployer role is scoped to the services this project uses, locked to one region, and cannot create IAM roles without a permissions boundary — closing the "create yourself an admin role" escalation path.
- **Secret scanning.** A gitleaks pre-commit hook blocks commits that contain credentials (verified with a fake token).
- The IAM bootstrap (deployer role, trust policy, permissions boundary) currently lives outside this repo and will be codified in `bootstrap/`.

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

*TBD — full instructions once the Fargate deployment is complete.*

```bash
cd infra
terraform init
terraform plan -out=tfplan
terraform apply tfplan
terraform destroy
```

## Cost

*TBD — estimated monthly cost per phase, verified against current AWS pricing.*

## What I learned

- **Containers expose hidden dependencies.** The first image failed because `uvicorn` was missing from `requirements.txt` — `pip freeze` had been run outside the virtual environment. It worked on my machine only because it was installed locally.
- *More to come as the project evolves.*

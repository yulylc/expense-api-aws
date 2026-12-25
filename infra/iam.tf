data "aws_caller_identity" "current" {}

locals {
  account_id   = data.aws_caller_identity.current.account_id
  boundary_arn = "arn:aws:iam::${local.account_id}:policy/portfolio/portfolio-workload-boundary"
}

# ---------------------------------------------------------------
# Execution role: used by Fargate itself to START the container
# (pull the image, open the log stream). The app never gets it.
# ---------------------------------------------------------------
data "aws_iam_policy_document" "execution_trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "execution" {
  name                 = "expense-api-execution"
  path                 = "/portfolio/"
  permissions_boundary = local.boundary_arn
  assume_role_policy   = data.aws_iam_policy_document.execution_trust.json
}

data "aws_iam_policy_document" "execution" {
  # This action does not support resource-level permissions
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }

  statement {
    sid = "PullOnlyThisRepository"
    actions = [
      "ecr:BatchCheckLayerAvailability",
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
    ]
    resources = [aws_ecr_repository.api.arn]
  }

  statement {
    sid = "WriteOnlyThisLogGroup"
    actions = [
      "logs:CreateLogStream",
      "logs:PutLogEvents",
    ]
    resources = ["${aws_cloudwatch_log_group.api.arn}:*"]
  }
}

resource "aws_iam_role_policy" "execution" {
  name   = "start-container"
  role   = aws_iam_role.execution.id
  policy = data.aws_iam_policy_document.execution.json
}

# ---------------------------------------------------------------
# Task role: used by the APP code (boto3) while it runs.
# ---------------------------------------------------------------
data "aws_iam_policy_document" "task_trust" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ecs-tasks.amazonaws.com"]
    }

    # Only tasks from this account can use the role (confused deputy protection)
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account_id]
    }
  }
}

resource "aws_iam_role" "task" {
  name                 = "expense-api-task"
  path                 = "/portfolio/"
  permissions_boundary = local.boundary_arn
  assume_role_policy   = data.aws_iam_policy_document.task_trust.json
}

data "aws_iam_policy_document" "task" {
  # The two calls the code makes, on the one table it uses. No Scan, no Delete.
  statement {
    sid = "ExpensesTableOnly"
    actions = [
      "dynamodb:PutItem",
      "dynamodb:Query",
    ]
    resources = [aws_dynamodb_table.expenses.arn]
  }
}

resource "aws_iam_role_policy" "task" {
  name   = "expenses-table"
  role   = aws_iam_role.task.id
  policy = data.aws_iam_policy_document.task.json
}
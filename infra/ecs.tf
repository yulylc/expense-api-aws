variable "image_tag" {
  description = "Image to deploy: the git short SHA it was pushed with"
  type        = string

  validation {
    condition     = can(regex("^[0-9a-f]{7,40}$", var.image_tag))
    error_message = "Must be a git SHA such as 88a2656, never a moving tag like latest."
  }
}

resource "aws_cloudwatch_log_group" "api" {
  name              = "/ecs/expense-api"
  retention_in_days = 7
}

resource "aws_ecs_cluster" "main" {
  name = "expense-api"
}

resource "aws_ecs_task_definition" "api" {
  family                   = "expense-api"
  requires_compatibilities = ["FARGATE"]
  network_mode             = "awsvpc"

  # Smallest Fargate size: 0.25 vCPU, 0.5 GB
  cpu    = 256
  memory = 512

  runtime_platform {
    operating_system_family = "LINUX"
    cpu_architecture        = "X86_64"
  }

  execution_role_arn = aws_iam_role.execution.arn
  task_role_arn      = aws_iam_role.task.arn

  container_definitions = jsonencode([{
    name      = "api"
    image     = "${aws_ecr_repository.api.repository_url}:${var.image_tag}"
    essential = true

    portMappings = [{
      containerPort = 8000
      protocol      = "tcp"
    }]

    environment = [
      { name = "AWS_REGION", value = "us-east-1" },
      { name = "EXPENSES_TABLE_NAME", value = aws_dynamodb_table.expenses.name },
    ]

    # The slim image has no curl, so the check uses Python
    healthCheck = {
      command = [
        "CMD", "python", "-c",
        "import urllib.request; urllib.request.urlopen('http://127.0.0.1:8000/health', timeout=3)",
      ]
      interval    = 30
      timeout     = 5
      retries     = 3
      startPeriod = 15
    }

    logConfiguration = {
      logDriver = "awslogs"
      options = {
        "awslogs-group"         = aws_cloudwatch_log_group.api.name
        "awslogs-region"        = "us-east-1"
        "awslogs-stream-prefix" = "api"
      }
    }
  }])
}

resource "aws_ecs_service" "api" {
  name            = "expense-api"
  cluster         = aws_ecs_cluster.main.id
  task_definition = aws_ecs_task_definition.api.arn
  launch_type     = "FARGATE"
  desired_count   = 1

  # Stop retrying a broken deployment instead of looping forever
  deployment_circuit_breaker {
    enable   = true
    rollback = true
  }

  # Phase 1 only: public subnet + public IP, reachable from my_ip_cidr alone.
  # Phase 2 moves the task to the private subnets behind a load balancer.
  network_configuration {
    subnets          = [for s in aws_subnet.public : s.id]
    security_groups  = [aws_security_group.task.id]
    assign_public_ip = true
  }

  # The task needs its permissions and network path before it starts
  depends_on = [
    aws_iam_role_policy.execution,
    aws_iam_role_policy.task,
    aws_route.public_internet,
    aws_route_table_association.public,
    aws_vpc_security_group_egress_rule.task_https,
  ]
}
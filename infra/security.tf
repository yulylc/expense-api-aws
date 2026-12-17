variable "my_ip_cidr" {
  description = "Only address allowed to reach the API in phase 1 (x.x.x.x/32)"
  type        = string

  validation {
    condition     = can(cidrhost(var.my_ip_cidr, 0)) && endswith(var.my_ip_cidr, "/32")
    error_message = "Must be a single IPv4 address in CIDR form, e.g. 203.0.113.10/32."
  }
}

resource "aws_security_group" "task" {
  name        = "expense-api-task"
  description = "Expense API Fargate task"
  vpc_id      = aws_vpc.main.id

  tags = { Name = "expense-api-task" }
}

# Phase 1 only: replaced by "from the ALB security group" in phase 2
resource "aws_vpc_security_group_ingress_rule" "task_from_my_ip" {
  security_group_id = aws_security_group.task.id
  description       = "API access from a single trusted IP"
  cidr_ipv4         = var.my_ip_cidr
  ip_protocol       = "tcp"
  from_port         = 8000
  to_port           = 8000
}

# HTTPS out: ECR image pull, CloudWatch Logs, DynamoDB
resource "aws_vpc_security_group_egress_rule" "task_https" {
  security_group_id = aws_security_group.task.id
  description       = "HTTPS to AWS APIs"
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}
"""Phase 1 architecture diagram for expense-api-aws.

Requires Graphviz on the PATH and `pip install diagrams`.
Run from the repository root:  python docs/architecture.py
"""

from diagrams import Cluster, Diagram, Edge
from diagrams.aws.compute import ECR, Fargate
from diagrams.aws.database import Dynamodb
from diagrams.aws.management import Cloudwatch
from diagrams.aws.network import Endpoint, InternetGateway
from diagrams.onprem.client import User

GRAPH = {"fontsize": "20", "pad": "0.4", "nodesep": "0.9", "ranksep": "1.5", "splines": "spline"}

with Diagram(
    "expense-api-aws: phase 1",
    filename="docs/images/architecture-phase-1",
    outformat="png",
    direction="LR",
    show=False,
    graph_attr=GRAPH,
):
    client = User("Client\n(single /32)")

    with Cluster("AWS us-east-1"):
        with Cluster("VPC 10.0.0.0/16"):
            igw = InternetGateway("Internet\ngateway")

            with Cluster("Public subnets (2 AZs)"):
                with Cluster("Security group"):
                    task = Fargate("ECS service\n1 Fargate task")

            endpoint = Endpoint("DynamoDB\ngateway endpoint")

        ecr = ECR("ECR\nexpense-api")
        logs = Cloudwatch("CloudWatch Logs\n7 days")
        table = Dynamodb("DynamoDB\nexpenses")

    client >> Edge(label="HTTP :8000") >> igw >> task
    task >> Edge(label="task role") >> endpoint >> table

    # No NAT in phase 1: image pulls and logs leave through the internet gateway
    task >> Edge(label="HTTPS :443\n(execution role)", style="dashed", constraint="false") >> igw
    igw >> Edge(label="pull image", style="dashed") >> ecr
    igw >> Edge(label="send logs", style="dashed") >> logs
import os
from collections import defaultdict
from decimal import Decimal

from fastapi import FastAPI, Query, status

from app.models import Expense, ExpenseCreate, ExpenseSummary
from app.storage import DynamoDBExpenseRepository, InMemoryExpenseRepository

MONTH_PATTERN = r"^\d{4}-(0[1-9]|1[0-2])$"

app = FastAPI(
    title="Expense API",
    description="Simple expense tracker used to demonstrate AWS infrastructure as code.",
    version="0.2.0",
)


def build_repository():
    """Use DynamoDB when a table name is configured, in-memory storage otherwise."""
    table_name = os.getenv("EXPENSES_TABLE_NAME")
    if table_name:
        return DynamoDBExpenseRepository(table_name)
    return InMemoryExpenseRepository()


repo = build_repository()


@app.get("/health")
def health() -> dict[str, str]:
    """Liveness check used by the load balancer and ECS."""
    return {"status": "ok"}


@app.post("/expenses", status_code=status.HTTP_201_CREATED)
def create_expense(payload: ExpenseCreate) -> Expense:
    expense = Expense(**payload.model_dump())
    repo.add(expense)
    return expense


@app.get("/expenses")
def list_expenses(
    month: str = Query(pattern=MONTH_PATTERN, examples=["2026-11"]),
) -> list[Expense]:
    """Expenses for one month (YYYY-MM), ordered by date."""
    return repo.list_by_month(month)


@app.get("/expenses/summary")
def expenses_summary(
    month: str = Query(pattern=MONTH_PATTERN, examples=["2026-11"]),
) -> ExpenseSummary:
    """Total spent in a given month (YYYY-MM), overall and per category."""
    by_category: dict[str, Decimal] = defaultdict(Decimal)
    for expense in repo.list_by_month(month):
        by_category[expense.category] += expense.amount

    return ExpenseSummary(
        month=month,
        total=sum(by_category.values(), Decimal("0")),
        by_category=dict(by_category),
    )
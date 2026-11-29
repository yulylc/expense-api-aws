from collections import defaultdict
from decimal import Decimal

from fastapi import FastAPI, Query, status

from app.models import Expense, ExpenseCreate, ExpenseSummary
from app.storage import InMemoryExpenseRepository

app = FastAPI(
    title="Expense API",
    description="Simple expense tracker used to demonstrate AWS infrastructure as code.",
    version="0.1.0",
)

repo = InMemoryExpenseRepository()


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
def list_expenses() -> list[Expense]:
    return repo.list_all()

@app.get("/expenses/summary")
def expenses_summary(
    month: str = Query(pattern=r"^\d{4}-(0[1-9]|1[0-2])$", examples=["2026-11"]),
) -> ExpenseSummary:
    """Total spent in a given month (YYYY-MM), overall and per category."""
    by_category: dict[str, Decimal] = defaultdict(Decimal)
    for expense in repo.list_all():
        if expense.spent_on.strftime("%Y-%m") == month:
            by_category[expense.category] += expense.amount

    return ExpenseSummary(
        month=month,
        total=sum(by_category.values(), Decimal("0")),
        by_category=dict(by_category),
    )
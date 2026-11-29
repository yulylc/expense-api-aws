from datetime import date
from decimal import Decimal
from uuid import uuid4

from pydantic import BaseModel, Field


class ExpenseCreate(BaseModel):
    """Payload accepted when creating an expense."""

    amount: Decimal = Field(gt=0, max_digits=10, decimal_places=2)
    description: str = Field(min_length=1, max_length=200)
    spent_on: date
    category: str = Field(default="uncategorized", max_length=50)


class Expense(ExpenseCreate):
    """Stored expense, with a server-generated id."""

    id: str = Field(default_factory=lambda: str(uuid4()))

class ExpenseSummary(BaseModel):
    """Totals for one month, overall and per category."""

    month: str
    total: Decimal
    by_category: dict[str, Decimal]
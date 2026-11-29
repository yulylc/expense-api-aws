from app.models import Expense


class InMemoryExpenseRepository:
    """Temporary storage for local development. Replaced by DynamoDB later."""

    def __init__(self) -> None:
        self._items: dict[str, Expense] = {}

    def add(self, expense: Expense) -> None:
        self._items[expense.id] = expense

    def list_all(self) -> list[Expense]:
        return list(self._items.values())
from boto3.dynamodb.conditions import Key
import boto3

from app.models import Expense


class InMemoryExpenseRepository:
    """Local development storage. Data is lost on restart."""

    def __init__(self) -> None:
        self._items: dict[str, Expense] = {}

    def add(self, expense: Expense) -> None:
        self._items[expense.id] = expense

    def list_by_month(self, month: str) -> list[Expense]:
        return sorted(
            (e for e in self._items.values() if e.spent_on.strftime("%Y-%m") == month),
            key=lambda e: e.spent_on,
        )


class DynamoDBExpenseRepository:
    """DynamoDB storage. Partition key = month (YYYY-MM), sort key = spent_on#id."""

    def __init__(self, table_name: str) -> None:
        self._table = boto3.resource("dynamodb").Table(table_name)

    def add(self, expense: Expense) -> None:
        self._table.put_item(
            Item={
                "month": expense.spent_on.strftime("%Y-%m"),
                "sk": f"{expense.spent_on.isoformat()}#{expense.id}",
                "id": expense.id,
                "amount": expense.amount,
                "description": expense.description,
                "spent_on": expense.spent_on.isoformat(),
                "category": expense.category,
            }
        )

    def list_by_month(self, month: str) -> list[Expense]:
        items: list[dict] = []
        query_args = {"KeyConditionExpression": Key("month").eq(month)}
        # A Query returns at most 1 MB per page: keep reading until there are no more pages
        while True:
            response = self._table.query(**query_args)
            items.extend(response["Items"])
            if "LastEvaluatedKey" not in response:
                break
            query_args["ExclusiveStartKey"] = response["LastEvaluatedKey"]

        return [
            Expense(
                id=item["id"],
                amount=item["amount"],
                description=item["description"],
                spent_on=item["spent_on"],
                category=item["category"],
            )
            for item in items
        ]
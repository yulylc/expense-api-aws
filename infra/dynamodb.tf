resource "aws_dynamodb_table" "expenses" {
  name         = "expense-api-expenses"
  billing_mode = "PAY_PER_REQUEST"

  # Partition key: one "drawer" per month -> monthly reads are a Query, never a Scan
  hash_key = "month"
  # Sort key: spent_on#id -> ordered by date, unique per expense
  range_key = "sk"

  attribute {
    name = "month"
    type = "S"
  }

  attribute {
    name = "sk"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }
}
provider "aws" {
  region = "us-east-1"

  default_tags {
    tags = {
      Project   = "expense-api-aws"
      ManagedBy = "terraform"
      Repo      = "github.com/yulylc/expense-api-aws"
    }
  }
}
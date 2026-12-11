# 帳號層級的基本防護。全部免費。

resource "aws_iam_account_password_policy" "this" {
  minimum_password_length        = 14
  require_symbols                = true
  require_numbers                = true
  require_uppercase_characters   = true
  require_lowercase_characters   = true
  allow_users_to_change_password = true
  password_reuse_prevention      = 5
}

# 整個帳號的 S3 都不能設成公開；網站經 CloudFront 提供
resource "aws_s3_account_public_access_block" "this" {
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

# 東京區新開的硬碟一律加密
resource "aws_ebs_encryption_by_default" "this" {
  enabled = true
}

# 收信地址存在 SSM 參數，不寫進公開的程式碼
data "aws_ssm_parameter" "alert_email" {
  name = "/protogonos/alert-email"
}

resource "aws_budgets_budget" "monthly_total" {
  name         = "monthly-total-20usd"
  budget_type  = "COST"
  limit_amount = "20.0"
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  dynamic "notification" {
    for_each = [
      { type = "ACTUAL", threshold = 50 },
      { type = "ACTUAL", threshold = 80 },
      { type = "ACTUAL", threshold = 100 },
      { type = "FORECASTED", threshold = 100 },
    ]
    content {
      notification_type          = notification.value.type
      comparison_operator        = "GREATER_THAN"
      threshold                  = notification.value.threshold
      threshold_type             = "PERCENTAGE"
      subscriber_email_addresses = [data.aws_ssm_parameter.alert_email.value]
    }
  }
}

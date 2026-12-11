# 這些資源在導入 Terraform 前已經用手動建立。import 只是把它們登記進狀態檔，不會重建。
# 第一次成功套用後，這個檔案可以保留（已匯入的會被略過）或刪掉。

import {
  to = aws_iam_account_password_policy.this
  id = "iam-account-password-policy"
}

import {
  to = aws_s3_account_public_access_block.this
  id = "305366321097"
}

import {
  to = aws_ebs_encryption_by_default.this
  id = "ap-northeast-1"
}

import {
  to = aws_budgets_budget.monthly_total
  id = "305366321097:monthly-total-20usd"
}

import {
  to = aws_iam_openid_connect_provider.github
  id = "arn:aws:iam::305366321097:oidc-provider/token.actions.githubusercontent.com"
}

import {
  to = aws_iam_role.github_deploy
  id = "github-actions-deploy"
}

import {
  to = aws_iam_role_policy.github_deploy
  id = "github-actions-deploy:deploy-static-sites-and-images"
}

import {
  to = aws_cloudfront_origin_access_control.s3_sites
  id = "E26QU86RDID840"
}

import {
  to = aws_cloudfront_response_headers_policy.sites
  id = "67d79e8b-6a4d-427d-9837-a7774b5b0819"
}

import {
  to = aws_acm_certificate.wildcard
  id = "arn:aws:acm:us-east-1:305366321097:certificate/adc850e7-13d8-46ba-bafa-475cca88a5d7"
}

locals {
  existing_distributions = {
    tarot  = "E2ID19AF9MIGB6"
    naming = "E2C2WULZVU09O9"
    career = "E3952T4UORXKXB"
  }
}

import {
  for_each = local.sites
  to       = aws_s3_bucket.site[each.key]
  id       = each.value.bucket
}

import {
  for_each = local.sites
  to       = aws_s3_bucket_public_access_block.site[each.key]
  id       = each.value.bucket
}

import {
  for_each = local.sites
  to       = aws_s3_bucket_ownership_controls.site[each.key]
  id       = each.value.bucket
}

import {
  for_each = local.sites
  to       = aws_s3_bucket_policy.site[each.key]
  id       = each.value.bucket
}

import {
  for_each = local.existing_distributions
  to       = aws_cloudfront_distribution.site[each.key]
  id       = each.value
}

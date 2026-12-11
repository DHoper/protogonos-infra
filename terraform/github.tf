# GitHub Actions 用 OIDC 換臨時通行證，不存任何永久金鑰。
#
# 不在這裡管理的（刻意，見 docs/DECISIONS.md）：
#   github-terraform-plan / github-terraform-apply 兩個角色，
#   它們是 Terraform 自己的鑰匙，由人工建立，避免 Terraform 改到自己的權限。

resource "aws_iam_openid_connect_provider" "github" {
  url             = "https://token.actions.githubusercontent.com"
  client_id_list  = ["sts.amazonaws.com"]
  thumbprint_list = ["ab9d0263244dd0326eb67015705a667e79cfe998"]
  tags            = { project = "shared" }
}

# 各網站 repo 的 main 分支用來部署：上傳 S3、清 CloudFront 快取、推映像到 ECR
resource "aws_iam_role" "github_deploy" {
  name                 = "github-actions-deploy"
  description          = "GitHub Actions (DHoper/* main branch) deploy via OIDC; no long-lived keys"
  max_session_duration = 3600
  tags                 = { project = "shared" }

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Federated = aws_iam_openid_connect_provider.github.arn }
      Action    = "sts:AssumeRoleWithWebIdentity"
      Condition = {
        StringEquals = { "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com" }
        StringLike = { "token.actions.githubusercontent.com:sub" = [
          "repo:DHoper@105027169/*:ref:refs/heads/main",
          "repo:DHoper/*:ref:refs/heads/main",
        ] }
      }
    }]
  })
}

resource "aws_iam_role_policy" "github_deploy" {
  name = "deploy-static-sites-and-images"
  role = aws_iam_role.github_deploy.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "S3ListSiteBuckets"
        Effect    = "Allow"
        Action    = ["s3:ListBucket"]
        Resource  = "arn:aws:s3:::dhoper-*"
        Condition = { StringEquals = { "s3:ResourceAccount" = local.account_id } }
      },
      {
        Sid       = "S3WriteSiteObjects"
        Effect    = "Allow"
        Action    = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource  = "arn:aws:s3:::dhoper-*/*"
        Condition = { StringEquals = { "s3:ResourceAccount" = local.account_id } }
      },
      {
        Sid      = "CloudFrontInvalidate"
        Effect   = "Allow"
        Action   = ["cloudfront:CreateInvalidation", "cloudfront:GetInvalidation"]
        Resource = "arn:aws:cloudfront::${local.account_id}:distribution/*"
      },
      {
        Sid      = "EcrLogin"
        Effect   = "Allow"
        Action   = ["ecr:GetAuthorizationToken"]
        Resource = "*"
      },
      {
        Sid    = "EcrPush"
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart",
          "ecr:CompleteLayerUpload", "ecr:PutImage", "ecr:BatchGetImage", "ecr:DescribeImages",
        ]
        Resource = "arn:aws:ecr:ap-northeast-1:${local.account_id}:repository/dhoper/*"
      },
    ]
  })
}

# LineConsole：LINE 官方帳號管理平台（付費 SaaS），程式在 DHoper/LineConsole。
# 跑在共用主機（app-host.tf），資料在同一台主機上的 PostgreSQL 容器。
#
# 訪客 → CloudFront（lineconsole.protogonosstudio.com，HTTPS、擋大量攻擊）
#       → 主機上的 Caddy（origin-lineconsole.protogonosstudio.com，自己的 Let's Encrypt 憑證）
#       → LineConsole 容器（:8080）→ PostgreSQL 容器（每天備份到 S3）
# CloudFront 帶一個只有它知道的標頭（X-Origin-Verify），程式收到沒帶的請求一律拒絕，
# 所以就算有人知道主機 IP，也繞不過 CloudFront。
#
# 部署：LineConsole repo 的 GitHub Actions 建 ARM 映像推到 ECR（:main），主機每分鐘檢查、有新版就換（見 user-data）。
# 機密（資料庫連線、JWT 金鑰、來源驗證標頭）第一次建立時隨機產生，存在 SSM，不進 repo、不進 GitHub。

locals {
  lineconsole = {
    host        = "lineconsole.${local.domain}"
    origin_host = "origin-lineconsole.${local.domain}"
    ssm_prefix  = "/protogonos/lineconsole/prod"
    media       = "dhoper-lineconsole-media"
  }
  lineconsole_tags = { project = "lineconsole" }
}

# ---------------- 映像檔倉庫 ----------------

resource "aws_ecr_repository" "lineconsole" {
  name                 = "dhoper/lineconsole"
  image_tag_mutability = "MUTABLE" # :main 每次部署會指到新版
  tags                 = local.lineconsole_tags

  image_scanning_configuration {
    scan_on_push = true # 推上來就掃描已知漏洞（免費的基本掃描）
  }

  encryption_configuration {
    encryption_type = "AES256"
  }
}

# 只留最近 20 版，舊的自動刪（存放空間每 GB 每月 US$0.10）
resource "aws_ecr_lifecycle_policy" "lineconsole" {
  repository = aws_ecr_repository.lineconsole.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "Keep the 20 most recent images"
      selection = {
        tagStatus   = "any"
        countType   = "imageCountMoreThan"
        countNumber = 20
      }
      action = { type = "expire" }
    }]
  })
}

# ---------------- 機密設定（主機讀 SSM 參數注入程式） ----------------
# 參數名稱就是程式的設定路徑（/ 分層），程式啟動時用 LineConsole__Ssm__Path 整包讀進來。
# 值第一次隨機產生，之後 Terraform 不再覆蓋（ignore_changes），要換密鑰時在 SSM 手動改，再重啟容器。

resource "aws_ssm_parameter" "lineconsole_jwt_key" {
  name        = "${local.lineconsole.ssm_prefix}/Jwt/Key"
  description = "LineConsole JWT signing key (generated once)"
  type        = "SecureString"
  value       = "${replace(uuid(), "-", "")}${replace(uuid(), "-", "")}"
  tags        = local.lineconsole_tags

  lifecycle {
    ignore_changes = [value]
  }
}

resource "aws_ssm_parameter" "lineconsole_origin_secret" {
  name        = "${local.lineconsole.ssm_prefix}/LineConsole/Edge/OriginSecret"
  description = "Shared secret CloudFront sends as X-Origin-Verify (generated once)"
  type        = "SecureString"
  value       = replace(uuid(), "-", "")
  tags        = local.lineconsole_tags

  lifecycle {
    ignore_changes = [value]
  }
}

# 連到同一台主機上的 PostgreSQL 容器（docker 內部網路，名稱就是 postgres）。
# 先用管理員帳號；之後改成 LineConsole 專用、權限較小的帳號（docs 待辦）。
resource "aws_ssm_parameter" "lineconsole_db" {
  name        = "${local.lineconsole.ssm_prefix}/ConnectionStrings/DefaultConnection"
  description = "LineConsole PostgreSQL connection string"
  type        = "SecureString"
  tags        = local.lineconsole_tags
  value = join(";", [
    "Host=postgres",
    "Port=5432",
    "Database=lineconsole",
    "Username=postgres",
    "Password=${aws_ssm_parameter.postgres_password.value}",
    "Maximum Pool Size=30",
  ])

  lifecycle {
    ignore_changes = [value]
  }
}

resource "aws_ssm_parameter" "lineconsole_media_bucket" {
  name        = "${local.lineconsole.ssm_prefix}/LineConsole/Media/Bucket"
  description = "S3 bucket for uploaded rich menu images and message media"
  type        = "String"
  value       = local.lineconsole.media
  tags        = local.lineconsole_tags
}

resource "aws_ssm_parameter" "lineconsole_public_url" {
  name        = "${local.lineconsole.ssm_prefix}/LineConsole/PublicUrl"
  description = "Public base URL (used for LINE webhook URLs, emails, payment callbacks)"
  type        = "String"
  value       = "https://${local.lineconsole.host}"
  tags        = local.lineconsole_tags
}

# 主機只能讀 LineConsole 自己的參數，與上傳媒體的 bucket
resource "aws_iam_role_policy" "app_host_lineconsole" {
  name = "lineconsole"
  role = aws_iam_role.app_host.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        # 程式啟動時用 GetParametersByPath 一次讀整個資料夾，AWS 是拿「資料夾本身」（沒有 /*）檢查權限，
        # 所以兩個都要列；只有 /* 的話程式會因為讀不到設定而啟動失敗（2026-12-14 發生過）。
        Sid    = "ReadConfig"
        Effect = "Allow"
        Action = ["ssm:GetParameter", "ssm:GetParameters", "ssm:GetParametersByPath"]
        Resource = [
          "arn:aws:ssm:ap-northeast-1:${local.account_id}:parameter${local.lineconsole.ssm_prefix}",
          "arn:aws:ssm:ap-northeast-1:${local.account_id}:parameter${local.lineconsole.ssm_prefix}/*",
        ]
      },
      {
        Sid      = "MediaObjects"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
        Resource = "${aws_s3_bucket.lineconsole_media.arn}/*"
      },
      {
        Sid      = "MediaList"
        Effect   = "Allow"
        Action   = ["s3:ListBucket"]
        Resource = aws_s3_bucket.lineconsole_media.arn
      },
      {
        Sid       = "SendEmail"
        Effect    = "Allow"
        Action    = ["ses:SendEmail", "ses:SendRawEmail"]
        Resource  = "*"
        Condition = { StringLike = { "ses:FromAddress" = "*@${local.domain}" } }
      },
    ]
  })
}

# ---------------- 上傳的圖片（圖文選單、推播圖片） ----------------
# LINE 規定圖片要能用 HTTPS 公開讀取，所以經 CloudFront /media/* 提供；bucket 本身不公開。

resource "aws_s3_bucket" "lineconsole_media" {
  bucket = local.lineconsole.media
  tags   = local.lineconsole_tags

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_public_access_block" "lineconsole_media" {
  bucket                  = aws_s3_bucket.lineconsole_media.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "lineconsole_media" {
  bucket = aws_s3_bucket.lineconsole_media.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# 誤刪可以救回：保留舊版本 30 天
resource "aws_s3_bucket_versioning" "lineconsole_media" {
  bucket = aws_s3_bucket.lineconsole_media.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "lineconsole_media" {
  bucket = aws_s3_bucket.lineconsole_media.id
  rule {
    id     = "expire-old-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 30
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

resource "aws_s3_bucket_policy" "lineconsole_media" {
  bucket = aws_s3_bucket.lineconsole_media.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowCloudFrontRead"
      Effect    = "Allow"
      Principal = { Service = "cloudfront.amazonaws.com" }
      Action    = "s3:GetObject"
      Resource  = "${aws_s3_bucket.lineconsole_media.arn}/media/*"
      Condition = { StringEquals = { "AWS:SourceArn" = aws_cloudfront_distribution.lineconsole.arn } }
    }]
  })
}

# ---------------- CloudFront ----------------

data "aws_cloudfront_cache_policy" "caching_disabled" {
  name = "Managed-CachingDisabled"
}

data "aws_cloudfront_origin_request_policy" "all_viewer_except_host" {
  name = "Managed-AllViewerExceptHostHeader"
}

resource "aws_cloudfront_distribution" "lineconsole" {
  comment         = "LineConsole (SaaS app on shared app host)"
  enabled         = true
  is_ipv6_enabled = true
  http_version    = "http2and3"
  price_class     = "PriceClass_200" # 含亞洲，不含南美/澳洲最貴的節點
  aliases         = [local.lineconsole.host]
  tags            = local.lineconsole_tags

  origin {
    origin_id           = "app-host"
    domain_name         = local.lineconsole.origin_host
    connection_attempts = 3
    connection_timeout  = 10

    custom_origin_config {
      http_port                = 80
      https_port               = 443
      origin_protocol_policy   = "https-only"
      origin_ssl_protocols     = ["TLSv1.2"]
      origin_read_timeout      = 60
      origin_keepalive_timeout = 30
    }

    custom_header {
      name  = "X-Origin-Verify"
      value = aws_ssm_parameter.lineconsole_origin_secret.value
    }
  }

  origin {
    origin_id                = "s3-media"
    domain_name              = aws_s3_bucket.lineconsole_media.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.s3_sites.id
  }

  # 網頁與 API：不快取，全部轉給主機（Host 改成 origin 主機名，Caddy 才認得）
  default_cache_behavior {
    target_origin_id           = "app-host"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
    cached_methods             = ["GET", "HEAD"]
    compress                   = true
    cache_policy_id            = data.aws_cloudfront_cache_policy.caching_disabled.id
    origin_request_policy_id   = data.aws_cloudfront_origin_request_policy.all_viewer_except_host.id
    response_headers_policy_id = aws_cloudfront_response_headers_policy.sites.id
  }

  # 前端打包檔（檔名含雜湊，內容不會變）：快取一年
  ordered_cache_behavior {
    path_pattern               = "/assets/*"
    target_origin_id           = "app-host"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD"]
    cached_methods             = ["GET", "HEAD"]
    compress                   = true
    cache_policy_id            = data.aws_cloudfront_cache_policy.caching_optimized.id
    response_headers_policy_id = aws_cloudfront_response_headers_policy.sites.id
  }

  # 上傳的圖片：直接從 S3 給，LINE 抓圖也走這裡
  ordered_cache_behavior {
    path_pattern               = "/media/*"
    target_origin_id           = "s3-media"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD"]
    cached_methods             = ["GET", "HEAD"]
    compress                   = true
    cache_policy_id            = data.aws_cloudfront_cache_policy.caching_optimized.id
    response_headers_policy_id = aws_cloudfront_response_headers_policy.sites.id
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    acm_certificate_arn      = aws_acm_certificate.wildcard.arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }
}

# ---------------- 寄信（註冊驗證、忘記密碼、帳單通知） ----------------
# 建立後要到 Cloudflare 加 3 筆 DKIM CNAME（見 output lineconsole.ses_dkim），
# 再向 AWS 申請離開沙盒（不然只能寄給驗證過的信箱）。

resource "aws_sesv2_email_identity" "domain" {
  email_identity = local.domain
  tags           = local.lineconsole_tags
}

# ---------------- 程式日誌 ----------------

resource "aws_cloudwatch_log_group" "lineconsole" {
  name              = "/protogonos/lineconsole"
  retention_in_days = 30
  tags              = local.lineconsole_tags
}

resource "aws_iam_role_policy" "app_host_lineconsole_logs" {
  name = "lineconsole-logs"
  role = aws_iam_role.app_host.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid      = "Logs"
      Effect   = "Allow"
      Action   = ["logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"]
      Resource = "${aws_cloudwatch_log_group.lineconsole.arn}:*"
    }]
  })
}

# ---------------- 管理員帳號（程式第一次啟動時用來建立後台的最高權限帳號） ----------------
# Email 沿用預算警示的收信地址（/protogonos/alert-email，使用者自己的信箱），不寫進公開的 repo。
# 密碼第一次隨機產生，之後不再變。到 AWS 主控台 → Systems Manager → 參數存放區 →
# /protogonos/lineconsole/prod/Seed/AdminPassword →「顯示」就能看到；登入後台後建議改掉。

resource "aws_ssm_parameter" "lineconsole_admin_email" {
  name        = "${local.lineconsole.ssm_prefix}/Seed/AdminEmail"
  description = "LineConsole first admin account email (same as alert email)"
  type        = "String"
  value       = data.aws_ssm_parameter.alert_email.value
  tags        = local.lineconsole_tags
}

resource "aws_ssm_parameter" "lineconsole_admin_password" {
  name        = "${local.lineconsole.ssm_prefix}/Seed/AdminPassword"
  description = "LineConsole first admin account password (generated once)"
  type        = "SecureString"
  value       = "${replace(uuid(), "-", "")}Aa1!"
  tags        = local.lineconsole_tags

  lifecycle {
    ignore_changes = [value]
  }
}

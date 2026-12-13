# 共用主機：給需要資料庫、使用者帳號、長時間執行的正式後端用（第一個是 LineConsole）。
# 設計見 docs/DECISIONS.md「2026-12-13 共用主機：EC2 t4g.small，資料庫先裝在主機上」。
#
# 網路：專用的 VPC，不開 NAT Gateway（硬性上限，也太貴）。主機在公開子網路（固定 IP），
# 對外連 LINE、綠界等 API 直接走網際網路閘道。
# 資料庫：PostgreSQL 容器跑在主機上，只在 docker 內部網路，外面連不到；每天備份到 S3（見下面）。
# 主機不開 SSH：要登入用 Systems Manager 的 Session Manager（主控台按「連線」），沒有金鑰可以外洩。
# 主機上的程式用 docker compose 跑；compose 檔和 Caddyfile 放在 SSM 參數，主機每分鐘同步、拉新映像檔（見 user-data）。

locals {
  host_tags = { project = "shared-app-host" }
  azs       = ["ap-northeast-1a", "ap-northeast-1c"]
}

# ---------------- 網路 ----------------

resource "aws_vpc" "apps" {
  cidr_block           = "10.20.0.0/16"
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = merge(local.host_tags, { Name = "protogonos-apps" })
}

resource "aws_internet_gateway" "apps" {
  vpc_id = aws_vpc.apps.id
  tags   = merge(local.host_tags, { Name = "protogonos-apps" })
}

resource "aws_subnet" "public" {
  count             = 2
  vpc_id            = aws_vpc.apps.id
  cidr_block        = "10.20.${count.index}.0/24"
  availability_zone = local.azs[count.index]
  tags              = merge(local.host_tags, { Name = "protogonos-apps-public-${count.index}" })
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.apps.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.apps.id
  }
  tags = merge(local.host_tags, { Name = "protogonos-apps-public" })
}

resource "aws_route_table_association" "public" {
  count          = 2
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# ---------------- 防火牆 ----------------

data "aws_ec2_managed_prefix_list" "cloudfront_origin" {
  name = "com.amazonaws.global.cloudfront.origin-facing"
}

resource "aws_security_group" "app_host" {
  name        = "protogonos-app-host"
  description = "App host: HTTPS only from CloudFront; HTTP for certificate issuance"
  vpc_id      = aws_vpc.apps.id
  tags        = local.host_tags

  # HTTPS 只開給 CloudFront：訪客一定要經過 CloudFront（程式還會再檢查 CloudFront 帶的驗證標頭）
  ingress {
    description     = "HTTPS from CloudFront only"
    from_port       = 443
    to_port         = 443
    protocol        = "tcp"
    prefix_list_ids = [data.aws_ec2_managed_prefix_list.cloudfront_origin.id]
  }

  # HTTP 給 Let's Encrypt 核發主機自己的憑證用（Caddy 自動處理），其他 HTTP 請求一律轉成 HTTPS
  ingress {
    description = "HTTP for ACME HTTP-01 challenge (Caddy redirects everything else)"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Outbound to LINE / payment APIs / AWS"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# ---------------- 主機的權限 ----------------

resource "aws_iam_role" "app_host" {
  name        = "protogonos-app-host"
  description = "Shared app host (EC2): pull images, read its SSM config, write logs"
  tags        = local.host_tags

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

# Session Manager（不用 SSH 也能登入主機）
resource "aws_iam_role_policy_attachment" "app_host_ssm_core" {
  role       = aws_iam_role.app_host.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy" "app_host_base" {
  name = "host-base"
  role = aws_iam_role.app_host.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "EcrLogin"
        Effect   = "Allow"
        Action   = ["ecr:GetAuthorizationToken"]
        Resource = "*"
      },
      {
        Sid      = "EcrPull"
        Effect   = "Allow"
        Action   = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer", "ecr:BatchCheckLayerAvailability"]
        Resource = "arn:aws:ecr:ap-northeast-1:${local.account_id}:repository/dhoper/*"
      },
      {
        Sid      = "HostConfig"
        Effect   = "Allow"
        Action   = ["ssm:GetParameter", "ssm:GetParameters", "ssm:GetParametersByPath"]
        Resource = "arn:aws:ssm:ap-northeast-1:${local.account_id}:parameter/protogonos/host/*"
      },
      {
        Sid       = "DecryptConfig"
        Effect    = "Allow"
        Action    = ["kms:Decrypt"]
        Resource  = "*"
        Condition = { StringEquals = { "kms:ViaService" = "ssm.ap-northeast-1.amazonaws.com" } }
      },
      {
        Sid      = "Logs"
        Effect   = "Allow"
        Action   = ["logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogStreams"]
        Resource = "${aws_cloudwatch_log_group.app_host.arn}:*"
      },
      {
        # 只能放備份進去、拿出來還原；不能刪（舊備份由 S3 自己到期清掉）
        Sid      = "DbBackups"
        Effect   = "Allow"
        Action   = ["s3:PutObject", "s3:GetObject"]
        Resource = "${aws_s3_bucket.db_backups.arn}/*"
      },
    ]
  })
}

resource "aws_iam_instance_profile" "app_host" {
  name = "protogonos-app-host"
  role = aws_iam_role.app_host.name
  tags = local.host_tags
}

resource "aws_cloudwatch_log_group" "app_host" {
  name              = "/protogonos/host"
  retention_in_days = 30
  tags              = local.host_tags
}

# ---------------- 主機 ----------------

data "aws_ssm_parameter" "al2023_arm64" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

resource "aws_instance" "app_host" {
  ami                    = data.aws_ssm_parameter.al2023_arm64.value
  instance_type          = "t4g.small" # 2 vCPU、2 GB，ARM（Graviton）
  subnet_id              = aws_subnet.public[0].id
  vpc_security_group_ids = [aws_security_group.app_host.id]
  iam_instance_profile   = aws_iam_instance_profile.app_host.name
  user_data              = file("${path.module}/files/app-host-user-data.sh")

  root_block_device {
    volume_type = "gp3"
    volume_size = 20
    encrypted   = true
    # 資料庫的資料在這顆硬碟上：就算主機被終止，硬碟也留著
    delete_on_termination = false
  }

  # IMDSv2（防 SSRF 偷權限）；跳數 2：容器裡的程式也要拿主機權限讀 SSM 設定
  metadata_options {
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }

  tags = merge(local.host_tags, { Name = "protogonos-app-host" })

  # 開機時同步程式要讀這些設定，先建好
  depends_on = [aws_ssm_parameter.host_compose, aws_ssm_parameter.host_caddyfile, aws_ssm_parameter.postgres_password]

  lifecycle {
    # 資料庫在這台上，Terraform 不准刪或重建它
    prevent_destroy = true
    # 新版 AMI 出來不要重建主機；user-data 只在第一次開機跑，改了也不重建（日常設定走 SSM 參數）
    ignore_changes = [ami, user_data]
  }
}

# 固定 IP：主機重開機 IP 不變，Cloudflare 的 origin 紀錄才不用改
resource "aws_eip" "app_host" {
  instance = aws_instance.app_host.id
  domain   = "vpc"
  tags     = merge(local.host_tags, { Name = "protogonos-app-host" })
}

# ---------------- 資料庫（主機上的 PostgreSQL 容器） ----------------
# 先跟程式放同一台，省下 RDS 每月約 US$21。之後有付費客戶、需要「還原到任一秒」時再搬 RDS。

# 管理員密碼：第一次建立時隨機產生，之後不再變。主機同步時把 /protogonos/host/env/* 寫成 compose 的 .env。
resource "aws_ssm_parameter" "postgres_password" {
  name        = "/protogonos/host/env/POSTGRES_PASSWORD"
  description = "PostgreSQL superuser password on the app host (generated once)"
  type        = "SecureString"
  value       = replace(uuid(), "-", "")
  tags        = local.host_tags

  lifecycle {
    ignore_changes = [value]
  }
}

# 每天台北 02:00 把整個資料庫匯出、壓縮後放這裡（user-data 的 protogonos-backup）。
# 名稱刻意不用 dhoper- 開頭：GitHub 部署角色能刪 dhoper-* 的檔案，備份要放在它碰不到的地方。
resource "aws_s3_bucket" "db_backups" {
  bucket = "protogonos-db-backups-${local.account_id}"
  tags   = local.host_tags

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_public_access_block" "db_backups" {
  bucket                  = aws_s3_bucket.db_backups.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "db_backups" {
  bucket = aws_s3_bucket.db_backups.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# 開版本保留：就算檔案被覆蓋，舊的那份還在
resource "aws_s3_bucket_versioning" "db_backups" {
  bucket = aws_s3_bucket.db_backups.id
  versioning_configuration {
    status = "Enabled"
  }
}

# 每天的備份留 30 天，之後自動刪；被覆蓋的舊版本再多留 7 天
resource "aws_s3_bucket_lifecycle_configuration" "db_backups" {
  bucket = aws_s3_bucket.db_backups.id
  rule {
    id     = "expire-old-backups"
    status = "Enabled"
    filter {}
    expiration {
      days = 30
    }
    noncurrent_version_expiration {
      noncurrent_days = 7
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

# ---------------- 主機上跑什麼（compose 與 Caddy 設定，主機每分鐘同步） ----------------

resource "aws_ssm_parameter" "host_compose" {
  name        = "/protogonos/host/compose.yml"
  description = "docker compose file for the shared app host (synced every minute)"
  type        = "String"
  tier        = "Standard"
  tags        = local.host_tags
  value = templatefile("${path.module}/files/app-host-compose.yml.tftpl", {
    registry = "${local.account_id}.dkr.ecr.ap-northeast-1.amazonaws.com"
  })
}

resource "aws_ssm_parameter" "host_caddyfile" {
  name        = "/protogonos/host/Caddyfile"
  description = "Caddy reverse proxy config for the shared app host (synced every minute)"
  type        = "String"
  tier        = "Standard"
  tags        = local.host_tags
  value = templatefile("${path.module}/files/app-host-Caddyfile.tftpl", {
    lineconsole_origin = local.lineconsole.origin_host
  })
}

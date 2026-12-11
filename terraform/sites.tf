# 靜態網站：私人 S3 放網頁檔，CloudFront 提供 HTTPS 與全球加速。
# 新增網站：在 local.sites 加一筆，再到 Cloudflare 加對應的 DNS（見 docs/RUNBOOK.md）。

locals {
  account_id = "305366321097"
  domain     = "protogonosstudio.com"

  sites = {
    tarot = {
      bucket  = "dhoper-delphi-oracle-web"
      project = "delphi-oracle"
      comment = "神諭塔羅 (delphi-oracle) static site"
    }
    naming = {
      bucket  = "dhoper-wenmingtang-web"
      project = "wenmingtang"
      comment = "問名堂 (wenmingtang) static site"
    }
    career = {
      bucket  = "dhoper-career-ready-web"
      project = "career-ready"
      comment = "Career Ready (career-ready) static site"
    }
  }
}

resource "aws_s3_bucket" "site" {
  for_each = local.sites
  bucket   = each.value.bucket
  tags     = { project = each.value.project }

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_public_access_block" "site" {
  for_each                = local.sites
  bucket                  = aws_s3_bucket.site[each.key].id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "site" {
  for_each = local.sites
  bucket   = aws_s3_bucket.site[each.key].id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# 只有綁定的那個 CloudFront 能讀這個 bucket
resource "aws_s3_bucket_policy" "site" {
  for_each = local.sites
  bucket   = aws_s3_bucket.site[each.key].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "AllowCloudFrontRead"
      Effect    = "Allow"
      Principal = { Service = "cloudfront.amazonaws.com" }
      Action    = "s3:GetObject"
      Resource  = "${aws_s3_bucket.site[each.key].arn}/*"
      Condition = { StringEquals = { "AWS:SourceArn" = aws_cloudfront_distribution.site[each.key].arn } }
    }]
  })
}

resource "aws_cloudfront_distribution" "site" {
  for_each            = local.sites
  comment             = each.value.comment
  enabled             = true
  is_ipv6_enabled     = true
  http_version        = "http2and3"
  price_class         = "PriceClass_All"
  default_root_object = "index.html"
  aliases             = ["${each.key}.${local.domain}"]

  origin {
    origin_id                = "s3-${each.value.bucket}"
    domain_name              = aws_s3_bucket.site[each.key].bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.s3_sites.id
    connection_attempts      = 3
    connection_timeout       = 10
  }

  default_cache_behavior {
    target_origin_id           = "s3-${each.value.bucket}"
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

  lifecycle {
    prevent_destroy = true
  }
}

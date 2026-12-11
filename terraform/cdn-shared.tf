# 三個網站共用的 CloudFront 設定與 SSL 憑證。

data "aws_cloudfront_cache_policy" "caching_optimized" {
  name = "Managed-CachingOptimized"
}

resource "aws_cloudfront_origin_access_control" "s3_sites" {
  name                              = "s3-sites-oac"
  description                       = "CloudFront reads private S3 site buckets"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

# 安全標頭，外加 X-Robots-Tag 要求 AI 公司不要拿內容訓練
resource "aws_cloudfront_response_headers_policy" "sites" {
  name    = "sites-security-noai"
  comment = "Security headers + X-Robots-Tag noai for static sites"

  security_headers_config {
    content_type_options {
      override = true
    }
    frame_options {
      frame_option = "SAMEORIGIN"
      override     = false
    }
    referrer_policy {
      referrer_policy = "strict-origin-when-cross-origin"
      override        = false
    }
    strict_transport_security {
      access_control_max_age_sec = 31536000
      include_subdomains         = false
      preload                    = false
      override                   = false
    }
    xss_protection {
      protection = true
      mode_block = true
      override   = false
    }
  }

  custom_headers_config {
    items {
      header   = "X-Robots-Tag"
      value    = "noai, noimageai"
      override = true
    }
  }
}

# protogonosstudio.com 與 *.protogonosstudio.com，AWS 免費核發並自動續期。
# 驗證用的 DNS 紀錄在 Cloudflare，不能刪（續期要用）。
resource "aws_acm_certificate" "wildcard" {
  provider                  = aws.us_east_1
  domain_name               = local.domain
  subject_alternative_names = ["*.${local.domain}"]
  validation_method         = "DNS"
  key_algorithm             = "RSA_2048"

  options {
    certificate_transparency_logging_preference = "ENABLED"
  }

  lifecycle {
    prevent_destroy       = true
    create_before_destroy = true
  }
}

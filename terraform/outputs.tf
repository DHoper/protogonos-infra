output "sites" {
  description = "每個網站的網址、S3、CloudFront 編號（給各網站 repo 的部署設定用）"
  value = {
    for k, s in local.sites : k => {
      url             = "https://${k}.${local.domain}"
      bucket          = aws_s3_bucket.site[k].id
      distribution_id = aws_cloudfront_distribution.site[k].id
      cloudfront_host = aws_cloudfront_distribution.site[k].domain_name
    }
  }
}

output "deploy_role_arn" {
  value = aws_iam_role.github_deploy.arn
}

output "app_host" {
  description = "共用主機：固定 IP（Cloudflare 的 origin-* 紀錄指這裡）、資料庫備份放哪"
  value = {
    public_ip   = aws_eip.app_host.public_ip
    instance_id = aws_instance.app_host.id
    db_backups  = aws_s3_bucket.db_backups.id
  }
}

output "lineconsole" {
  description = "LineConsole 的網址、CloudFront、映像檔倉庫，以及寄信要加的 DNS 紀錄"
  value = {
    url             = "https://${local.lineconsole.host}"
    cloudfront_host = aws_cloudfront_distribution.lineconsole.domain_name
    distribution_id = aws_cloudfront_distribution.lineconsole.id
    origin_host     = local.lineconsole.origin_host
    ecr_repository  = aws_ecr_repository.lineconsole.repository_url
    # Cloudflare 加 3 筆 CNAME：<token>._domainkey → <token>.dkim.amazonses.com（灰色雲朵）
    ses_dkim_tokens = aws_sesv2_email_identity.domain.dkim_signing_attributes[0].tokens
  }
}

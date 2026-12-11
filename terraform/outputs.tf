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

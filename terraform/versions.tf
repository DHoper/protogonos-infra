terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }

  # 狀態檔存在私人 S3（版本保留 90 天），用 S3 原生鎖避免兩個執行同時改
  backend "s3" {
    bucket       = "dhoper-terraform-state"
    key          = "protogonos/main.tfstate"
    region       = "ap-northeast-1"
    encrypt      = true
    use_lockfile = true
  }
}

provider "aws" {
  region = "ap-northeast-1"
}

# CloudFront 用的 SSL 憑證必須在 us-east-1（AWS 規定）
provider "aws" {
  alias  = "us_east_1"
  region = "us-east-1"
}

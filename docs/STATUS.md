# 現況（每個會話結束前整份重寫）

更新：2026-12-11

## 現在雲端上有什麼

- 3 個靜態網站（tarot / naming / career），S3 + CloudFront + `*.protogonosstudio.com` 憑證。
- GitHub 部署角色 `github-actions-deploy`、Terraform 角色 `github-terraform-plan` / `github-terraform-apply`。
- 帳號防護：密碼規則、S3 全帳號禁止公開、東京 EBS 預設加密、US$20 月預算警示。
- 每月固定花費約 US$0（網域另計，每年 US$11.17）。

## 進行中

- 第一次把現有資源匯入 Terraform。需要使用者先建立 GitHub environment `production`（見 RUNBOOK）。

## 下一步

1. Cloudflare DNS 納入 Terraform（需要一把 DNS 編輯權限的 token 存進這個 repo 的 Secrets）。
2. Career Ready 需要後端時：決定 Workers + D1，或共用 EC2 + Postgres。
3. 2027-01-16 前：決定升級付費方案或換帳號。

## 使用者待辦（只有他能做）

- 幫 IAM 使用者 Hypnos 綁 MFA；AWS MCP 改用 Hypnos 登入，不要用 root。
- Protogonosstudio 的 Google 帳號開兩步驟驗證。
- 刪掉舊 Cloudflare 帳號（oracle-tarot.workers.dev）的三個 Worker。

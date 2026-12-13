# 現況（每個會話結束前整份重寫）

更新：2026-12-13

## 現在雲端上有什麼

- 3 個靜態網站（tarot / naming / career），S3 + CloudFront + `*.protogonosstudio.com` 憑證。
- GitHub 部署角色 `github-actions-deploy`、Terraform 角色 `github-terraform-plan` / `github-terraform-apply`。
- 帳號防護：密碼規則、S3 全帳號禁止公開、東京 EBS 預設加密、US$20 月預算警示。
- AI 後端：3 個 Cloudflare Workers（delphi-oracle-ai / wenming-ai + D1 / career-ready-ai），各網站 repo 推 main 自動部署。
- 每月固定花費約 US$0（網域另計，每年 US$11.17）。

## 已完成

- 2026-12-11：現有 AWS 資源全部匯入 Terraform（run 48742373623，只補了標籤，沒有重建任何東西）。
- 每天巡檢 `health.yml`：網站、憑證剩餘天數、AI 後端 CORS。每週一 `terraform.yml` 檢查有沒有人手動改過雲端（drift）。

## 卡住（等使用者）

- **分支 `infra/lineconsole` 等核准**：共用主機（EC2 t4g.small，PostgreSQL 裝在上面、每天備份到 S3）＋LineConsole 的 CloudFront、ECR、媒體 bucket、寄信網域。約 US$22–23/月。核准後要做的事見 LineConsole repo 的 `docs/DEPLOY.md`（Cloudflare 加 DNS、開啟自動部署）。
- **預算警示 US$20/月**：主機開了以後每月會略超過，要不要調高（例如 US$30）由使用者決定；調整屬於防護設定，要另外核准。

使用者已建立 GitHub environment `production`（審核者 DHoper）。會話讀不到這個設定（代理擋住），第一次需要核准的變更時，流程會自動檢查；設定不對會安全地失敗。

## 下一步

1. Cloudflare DNS 納入 Terraform（需要一把 DNS 編輯權限的 token 存進這個 repo 的 Secrets）。
2. Career Ready 需要後端時：決定 Workers + D1，或用共用主機（`app-host.tf`，LineConsole 開的），在主機上的 PostgreSQL 開新資料庫。
3. 2027-01-16 前：決定升級付費方案或換帳號。
4. **LineConsole 或 Career Ready 存真實用戶資料前**：開 GitHub 機器人帳號（見 DECISIONS「暫不開 GitHub 機器人帳號」）。
5. 憑證 2027-01-10 到期，ACM 應該在那之前自動續期；巡檢會在剩 21 天時報警。

## 使用者待辦（只有他能做）

- 幫 IAM 使用者 Hypnos 綁 MFA；AWS MCP 改用 Hypnos 登入，不要用 root。
- Protogonosstudio 的 Google 帳號、GitHub 帳號開兩步驟驗證。
- 刪掉舊 Cloudflare 帳號（oracle-tarot.workers.dev）的三個 Worker。

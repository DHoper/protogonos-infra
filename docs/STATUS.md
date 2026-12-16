# 現況（每個會話結束前整份重寫）

更新：2026-12-16

## 現在雲端上有什麼

- 3 個靜態網站（tarot / naming / career），S3 + CloudFront + `*.protogonosstudio.com` 憑證。
- **LineConsole（2026-12-14 建好）**：共用主機 `protogonos-app-host`（EC2 t4g.small，固定 IP `18.176.116.92`，PostgreSQL 裝在主機上、每天備份到 S3）、
  CloudFront `d3u99ev337ub6k.cloudfront.net`、ECR `dhoper/lineconsole`、媒體 bucket、SES 寄信網域 `protogonosstudio.com`。
  由 `infra/lineconsole` 核准後套用（run 49297448785，新增 41 個資源，沒有改動或刪除既有資源）。
- GitHub 部署角色 `github-actions-deploy`、Terraform 角色 `github-terraform-plan` / `github-terraform-apply`。
- 帳號防護：密碼規則、S3 全帳號禁止公開、東京 EBS 預設加密、US$20 月預算警示。
- AI 後端：3 個 Cloudflare Workers（delphi-oracle-ai / wenming-ai + D1 / career-ready-ai），各網站 repo 推 main 自動部署。
- 每月固定花費：**約 US$22–23**（LineConsole 主機開始計費；網域另計，每年 US$11.17）。

## 已完成

- 2026-12-11：現有 AWS 資源全部匯入 Terraform（run 48742373623，只補了標籤，沒有重建任何東西）。
- 2026-12-14：LineConsole 資源建立（見上）。
- 2026-12-14：LineConsole 管理員帳號的 2 個 SSM 參數由 Terraform 建立（`infra/lineconsole-admin-seed`，自動套用，run 49306938405）。
  `Seed/AdminEmail` 沿用 `/protogonos/alert-email`；`Seed/AdminPassword` 隨機產生，到 AWS 主控台 → Systems Manager → 參數存放區看。
  原本打算破例手動建，改走正常流程；之前對話裡出現過的那組密碼沒有用到。
- 2026-12-14：Cloudflare 加了 LineConsole 的 5 筆 DNS（`origin-lineconsole`、`lineconsole`、3 筆 `_domainkey`），全部灰色雲朵。
  這次是使用者破例同意直接用 Cloudflare API 加，沒走 Terraform；明細見 `docs/RUNBOOK.md`。
  14:50 UTC 確認：`https://lineconsole.protogonosstudio.com` 已由 CloudFront 回應（DNS 正確）；目前回 504 是因為主機上的容器還沒啟動（見下）。
- 2026-12-16：三個網站的舊 GitHub Pages 網址（`dhoper.github.io/delphi-oracle`、`/wenmingtang`、`/aptitest`）決定直接關掉、不轉址。
  各網站 repo 已刪掉發布到 GitHub Pages 的程式、AI 後端允許名單拿掉 `dhoper.github.io`；最後一步要使用者到 GitHub 設定頁停用（見使用者待辦）。
- 每天巡檢 `health.yml`：網站、憑證剩餘天數、AI 後端 CORS。每週一 `terraform.yml` 檢查有沒有人手動改過雲端（drift）。

## 卡住（等使用者）

- **主機上目前一個容器都沒在跑**（2026-12-14 確認）：ECR 裡還沒有 `dhoper/lineconsole:main` 映像，主機每分鐘同步時拉不到它，`docker compose` 整組失敗，連 postgres、caddy 都沒啟動。LineConsole repo 開啟自動部署、推出第一個映像後，主機一分鐘內會自動全部啟動，管理員帳號也會在那時建立。
  之後可改進：同步腳本拉映像失敗時仍啟動其他容器（user-data 只在第一次開機跑，改了要重建主機或手動更新腳本）。
- **SES 網域驗證狀態**還沒確認（AWS 連接器登入過期，還沒做唯讀查詢）。DKIM 的 DNS 已加，通常 72 小時內 AWS 會自動驗證通過；
  主控台 SES → Identities → `protogonosstudio.com` 可看。如果帳號的 SES 還在「沙盒模式」，只能寄給已驗證的信箱，要寄給一般用戶需另外申請解除。
- **預算警示 US$20/月**：主機開了以後每月會略超過，要不要調高（例如 US$30）由使用者決定；調整屬於防護設定，要另外核准。

使用者已建立 GitHub environment `production`（審核者 DHoper）。

## 下一步

1. LineConsole repo 推出第一個映像（下面第 2 項）→ 主機自動啟動 → 用管理員帳號（密碼見參數存放區）登入 https://lineconsole.protogonosstudio.com 確認，登入後改密碼。
2. LineConsole repo 的 `docs/DEPLOY.md` 剩下的步驟（開啟自動部署）。
3. Cloudflare DNS 納入 Terraform（需要一把 DNS 編輯權限的 token 存進這個 repo 的 Secrets）。納入時記得把這次手動加的 5 筆一起匯入。
4. Career Ready 需要後端時：決定 Workers + D1，或用共用主機（`app-host.tf`），在主機上的 PostgreSQL 開新資料庫。
5. 2027-01-16 前：決定升級付費方案或換帳號。
6. **LineConsole 或 Career Ready 存真實用戶資料前**：開 GitHub 機器人帳號（見 DECISIONS「暫不開 GitHub 機器人帳號」）。
7. 憑證 2027-01-10 到期，ACM 應該在那之前自動續期；巡檢會在剩 21 天時報警。

## 使用者待辦（只有他能做）

- 三個網站 repo（delphi-oracle、wenmingtang、aptitest）各自到 GitHub → Settings → Pages 停用 GitHub Pages。aptitest 停用後可刪 `gh-pages` 分支。
- AWS 連接器重新登入（claude.ai → 設定 → 連接器），之後才能查 SES 狀態。
- 幫 IAM 使用者 Hypnos 綁 MFA；AWS MCP 改用 Hypnos 登入，不要用 root。
- Protogonosstudio 的 Google 帳號、GitHub 帳號開兩步驟驗證。
- 刪掉舊 Cloudflare 帳號（oracle-tarot.workers.dev）的三個 Worker。

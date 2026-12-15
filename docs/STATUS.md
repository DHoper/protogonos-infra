# 現況（每個會話結束前整份重寫）

更新：2026-12-15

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
  14:50 UTC 確認：`https://lineconsole.protogonosstudio.com` 已由 CloudFront 回應（DNS 正確）；當時回 504 是因為主機上的容器還沒啟動（後來的狀況見下一項）。
- **2026-12-14 23:00～23:47（台北）LineConsole 打不開，已修好**：
  - 原因一：主機角色 `protogonos-app-host` 的 `lineconsole` 權限只列 `parameter/protogonos/lineconsole/prod/*`；程式用 `GetParametersByPath` 讀整個資料夾，AWS 拿資料夾本身（沒有 `/*`）檢查，被拒絕、程式崩潰。
  - 原因二：dotnet 是容器裡的 1 號程序，崩潰後卡住、CPU 100% 空轉，容器看起來還活著，Docker 不重開（主機是 unlimited CPU 額度，額度用完後多花了約幾美分）。
  - 修法：使用者說規則不用管、不要他動手，所以**權限直接用 AWS API 補**（破例，沒走核准），再重開容器；藍圖 `infra/lineconsole-startup-fix` 改成一模一樣（預覽顯示權限沒有差異），同時替 LineConsole 容器加 `init: true`（免費、自動套用，run 49327310729，main 已快轉）。
  - 23:54 確認：容器 1 號程序是 `docker-init`；`/`、`/api/system/info`、`/readyz` 從外面都 200；管理員帳號已建好（資料庫 1 個已驗證的 Admin）。
- 每天巡檢 `health.yml`：網站、憑證剩餘天數、AI 後端 CORS。每週一 `terraform.yml` 檢查有沒有人手動改過雲端（drift）。

## 卡住（等使用者）

- **SES 還在沙盒模式**（2026-12-15 查）：網域 `protogonosstudio.com` 驗證、DKIM 都通過，但帳號沒有正式寄信權限（只能寄給驗證過的信箱、每天 200 封）。**2026-12-15 已送出解除沙盒申請**（交易型、網址 lineconsole.protogonosstudio.com，狀態 PENDING），結果寄到 AWS 帳號信箱。帳號層級停寄名單（BOUNCE、COMPLAINT）已開。
- **預算警示 US$20/月**：主機開了以後每月會略超過，要不要調高（例如 US$30）由使用者決定；調整屬於防護設定，要另外核准。

使用者已建立 GitHub environment `production`（審核者 DHoper）。

## 下一步

1. LineConsole：用管理員帳號（密碼見參數存放區 `/protogonos/lineconsole/prod/Seed/AdminPassword`）登入 https://lineconsole.protogonosstudio.com ，登入後改密碼；申請解除 SES 沙盒。
2. 之後可改進：Caddy 錯誤日誌會把 CloudFront 的 `X-Origin-Verify` 標頭值寫進 CloudWatch `/protogonos/host`，可在 Caddyfile 過濾掉；`protogonos-sync` 的日誌沒送 CloudWatch（只在主機 journalctl）；加「網站 5xx」「主機 CPU 長時間滿載」的警報。
3. Cloudflare DNS 納入 Terraform（需要一把 DNS 編輯權限的 token 存進這個 repo 的 Secrets）。納入時記得把這次手動加的 5 筆一起匯入。
4. Career Ready 需要後端時：決定 Workers + D1，或用共用主機（`app-host.tf`），在主機上的 PostgreSQL 開新資料庫。
5. 2027-01-16 前：決定升級付費方案或換帳號。
6. **LineConsole 或 Career Ready 存真實用戶資料前**：開 GitHub 機器人帳號（見 DECISIONS「暫不開 GitHub 機器人帳號」）。
7. 憑證 2027-01-10 到期，ACM 應該在那之前自動續期；巡檢會在剩 21 天時報警。

## 使用者待辦（只有他能做）

- AWS MCP 改用 Hypnos 登入，不要用 root（Hypnos 的 MFA 已在 2026-12-15 綁好，裝置名 `Hypnos-S25`；MFA 裝置名稱整個帳號不能重複，root 的叫 `S25`、`A8`）。2026-12-15 查：AWS MCP 目前是 root 登入（root 有 MFA、沒有 root 金鑰）；Hypnos 在 `admin` 群組（AdministratorAccess）、可登入主控台、（當時）沒有 MFA、密碼最後用在 2026-08-31、原本有一把停用中的舊金鑰（尾碼 XTWS，最後用在 2026-08-11），2026-12-15 已刪除，現在 Hypnos 沒有任何金鑰；沒有 IAM Identity Center。2026-12-15 設了帳號別名 `thanatos777`：登入時「帳戶 ID」那格填 `thanatos777` 就好，或用 https://thanatos777.signin.aws.amazon.com/console 。
- Protogonosstudio 的 Google 帳號、GitHub 帳號開兩步驟驗證。
- 刪掉舊 Cloudflare 帳號（oracle-tarot.workers.dev）的三個 Worker。

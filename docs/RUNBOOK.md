# 常見操作

## 新增一個靜態網站

1. `terraform/sites.tf` 的 `local.sites` 加一筆（子網域當 key）。
2. 推到 `infra/<網站名>`，等 Actions 自動套用（免費，屬於 `auto`）。
3. 在 Cloudflare 加 CNAME：`<子網域>` → 輸出裡的 `cloudfront_host`，**灰色雲朵（DNS only）**。
4. 網站 repo 加 `.github/workflows/deploy-aws.yml`（照 delphi-oracle 那份改 BUCKET 和 DISTRIBUTION_ID）。

## 需要資料庫或主機（會花錢）

1. 在 `terraform/` 新增資源，commit 內文寫「為什麼、每月多少錢」。
2. 推到 `infra/<主題>`，分類會是 `approval`，使用者收到信後核准才會建立。
3. 備份放在部署角色刪不掉的地方（見 `docs/DECISIONS.md`）。

## Cloudflare DNS 紀錄（手動管理中）

| 名稱 | 類型 | 指向 | 雲朵 | 用途 |
|---|---|---|---|---|
| `_6a3074aa9d17a4d85001482d6280e568` | CNAME | `_91768abbd91c787b0176bc4f611d1bdf.wzccmgtwzk.acm-validations.aws` | 灰 | AWS 憑證驗證與續期，**不能刪** |
| `tarot` | CNAME | `d3dn3wq8e4a1ju.cloudfront.net` | 灰 | 神諭塔羅 |
| `naming` | CNAME | `dr2t6c9nomez0.cloudfront.net` | 灰 | 問名堂 |
| `career` | CNAME | `d2g7z27mzzt44r.cloudfront.net` | 灰 | Career Ready |
| `origin-lineconsole` | A | 共用主機固定 IP（output `app_host.public_ip`） | 灰 | LineConsole 主機入口（Caddy 用它申請憑證） |
| `lineconsole` | CNAME | output `lineconsole.cloudfront_host` | 灰 | LineConsole |
| `<token>._domainkey` ×3 | CNAME | `<token>.dkim.amazonses.com`（output `lineconsole.ses_dkim_tokens`） | 灰 | 寄信驗證（DKIM） |

## 共用主機（LineConsole 等）

- **登入主機**：AWS 主控台 → EC2 → `protogonos-app-host` → 連線 → Session Manager（沒有 SSH）。
- **看程式日誌**：CloudWatch → 日誌群組 `/protogonos/lineconsole`（Caddy、PostgreSQL 在 `/protogonos/host`）。
- **同步狀態**：主機上 `systemctl status protogonos-sync.timer`、`journalctl -u protogonos-sync -n 50`。
- **改主機上跑什麼**：改 `terraform/files/app-host-compose.yml.tftpl` 或 `app-host-Caddyfile.tftpl`，照流程套用，主機一分鐘內換上。
- **換機密**（例如 JWT 金鑰外洩）：SSM 參數直接改值，再到主機 `cd /etc/protogonos && docker compose restart lineconsole`。
- **資料庫備份**：每天台北 02:00 自動放到 S3 `protogonos-db-backups-305366321097/postgres/<日期>.sql.gz`，留 30 天。手動備一次：主機上 `systemctl start protogonos-backup`。
- **資料庫還原**：主機上 `cd /etc/protogonos && aws s3 cp s3://protogonos-db-backups-305366321097/postgres/<日期>.sql.gz - | gunzip | docker compose exec -T postgres psql -U postgres`（會出現 2 行 ERROR 說 postgres 帳號已存在，正常），再 `docker compose restart lineconsole`。

## 看流量

AWS 主控台 → CloudFront → 左邊 Reports & analytics（請求數、熱門頁面、國家、來源網站）。

## 核准關卡（第一次設定）

GitHub → 這個 repo → Settings → Environments → New environment → 名稱 `production` →
勾 Required reviewers → 加入 DHoper → Save protection rules。

## 出事時

- **網站打不開**：先看 Cloudflare DNS 是不是灰色雲朵、指向對的 cloudfront.net；再看 CloudFront 是否 Enabled。
- **雲端被手動改過（每週一的檢查失敗）**：看該次執行的摘要。若手動改的是對的，把改動寫進 Terraform；若是錯的，重新執行 workflow 讓 Terraform 改回來。
- **要退回某次變更**：在 GitHub 上 revert 那個 commit，推到 `infra/revert-...`，照流程套用。

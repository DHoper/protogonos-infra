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

## 看流量

AWS 主控台 → CloudFront → 左邊 Reports & analytics（請求數、熱門頁面、國家、來源網站）。

## 核准關卡（第一次設定）

GitHub → 這個 repo → Settings → Environments → New environment → 名稱 `production` →
勾 Required reviewers → 加入 DHoper → Save protection rules。

## 出事時

- **網站打不開**：先看 Cloudflare DNS 是不是灰色雲朵、指向對的 cloudfront.net；再看 CloudFront 是否 Enabled。
- **雲端被手動改過（每週一的檢查失敗）**：看該次執行的摘要。若手動改的是對的，把改動寫進 Terraform；若是錯的，重新執行 workflow 讓 Terraform 改回來。
- **要退回某次變更**：在 GitHub 上 revert 那個 commit，推到 `infra/revert-...`，照流程套用。

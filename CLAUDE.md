# protogonos-infra

Protogonos Studio 所有雲端資源（AWS、之後加 Cloudflare）的藍圖。**這個 repo 就是雲端現況的唯一依據**：
不要相信任何會話的記憶，先讀這裡。使用者是初學者，跟他說明時用白話繁體中文，不要丟術語。

## 鐵則

1. **不要直接改雲端。** 不用 AWS MCP、AWS CLI、Cloudflare API 去建、改、刪資源。所有變更都改 `terraform/`，推到分支，讓 GitHub Actions 去做。
   - 例外：只讀的查詢（看日誌、查狀態、查費用）可以。
2. **開分支，不要直接推 main。** 分支名稱 `infra/<主題>`，例如 `infra/career-ready-postgres`。
   - 例外：只改 `docs/*.md`、`CLAUDE.md`、`README.md` 的 commit 可以直接推 main（不會觸發任何部署）。
3. **會花錢的變更要先講清楚。** commit 訊息第一行寫做什麼，內文寫「為什麼需要」和「每月大約多少錢」。使用者核准時看的就是這個。
4. **不要改防護設定來繞過核准**：`.github/workflows/`、`scripts/`、`docs/DECISIONS.md` 裡「防護」相關條目。要改，先在對話裡問使用者，而且這類 commit 一定會被要求核准。
5. **任何 token、密碼、email 都不准進 repo。** repo 是公開的。機密放 GitHub Secrets 或 AWS SSM Parameter Store（`/protogonos/...`）。
6. **會話結束前更新 `docs/STATUS.md`**（整份重寫，不要一直往下加）。

## 流程（自動，不用人分配）

推到 `infra/**` 或 `main` → `plan`（只讀角色預覽）→ `scripts/classify_plan.py` 分類：
- `none`：沒變動
- `auto`：免費、安全（DNS、CloudFront、S3 設定、匯入）→ 直接套用，成功後 main 自動快轉
- `approval`：會花錢、會刪除、改權限、改防護設定 → 等使用者在 GitHub 按 Approve

摘要會貼在該 commit 的留言，也在 Actions 執行頁面上。

## 兩個雲端環境（claude.ai/code 開會話時選）

- **Protogonos 開發**：開發會話用。沒有任何金鑰、連不到 MCP 連接器（沒有 AWS MCP），也連不到 Cloudflare API。只能改程式、推 GitHub、測試網站。
- **Protogonos Studio sites**：維運用。有 Cloudflare token，帳號上的 AWS MCP（root）也能用。只在要處理防護設定、DNS 時開。

## 架構速覽

- AWS 帳號 `305366321097`，主要區域東京 `ap-northeast-1`；CloudFront 憑證在 `us-east-1`。
- 免費方案到 **2027-01-16**，之後要升級付費或換帳號（換帳號時這份藍圖可以整套重建）。
- 靜態網站：私人 S3 → CloudFront（OAC）→ `*.protogonosstudio.com`。見 `terraform/sites.tf`。
- AI 後端：Cloudflare Workers（各網站 repo 的 `worker/`，GitHub Actions 自動部署），不在這個 repo。
- DNS：Cloudflare，**灰色雲朵**（DNS only），目前還是手動管理，紀錄見 `docs/RUNBOOK.md`。
- 狀態檔：S3 `dhoper-terraform-state`（版本保留），用 S3 原生鎖。

## 硬性上限（AWS 端，會話改不了）

`github-terraform-apply` 角色被禁止：開超過 t4g.medium 的主機、超過 db.t4g.medium 或 Multi-AZ 的資料庫、
NAT Gateway、東京與 us-east-1 以外的區域、建立 IAM 使用者或永久金鑰、碰帳單與帳號設定、改自己的權限。
需要放寬時，請使用者在這個會話以外另外處理（見 `docs/DECISIONS.md`）。

## 進一步

- `docs/STATUS.md`：現在做到哪、下一步
- `docs/DECISIONS.md`：為什麼這樣設計
- `docs/RUNBOOK.md`：常見操作（加網站、加資料庫、看流量、出事怎麼辦）

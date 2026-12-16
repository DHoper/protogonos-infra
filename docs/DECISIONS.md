# 設計決策

每一條：決定、原因、日期。新增決策加在最下面。

## 2026-12-11 雲端狀態存在 repo，不存在任何會話

- **決定**：所有 AWS（之後含 Cloudflare）資源都寫成 Terraform，放在這個 repo。
- **原因**：AI 會話的記憶會滿、會被壓縮、會結束。只有 repo 是持續的。任何新會話讀完這裡就能接手。

## 2026-12-11 AI 只能提案，套用交給 CI，花錢與刪除要人核准

- **決定**：會話只能改程式碼、推分支。`plan` 用唯讀角色；`apply` 用另一個角色，只能在 GitHub environment `auto` 或 `production` 裡拿到。`production` 需要 DHoper 核准。
- **原因**：社群經驗（例如 2026-04 PocketOS 事件：AI 拿到權限過大的 token，刪了正式資料庫和備份）顯示，寫在提示裡的規則不是防護，真正有效的是「拿不到權限」。
- **剩餘風險**：會話若刻意修改 `.github/workflows/` 把分類改掉，仍可能繞過核准。對策：改防護設定的 commit 一律要求核准、AWS 端硬性上限（見下一條）、每週巡檢、預算警示。

## 2026-12-11 AWS 端硬性上限

- **決定**：`github-terraform-apply` 角色掛 `guardrails` 政策，禁止大型主機與資料庫、NAT Gateway、其他區域、IAM 使用者與永久金鑰、帳單、改自己的權限。
- **原因**：就算流程被繞過，最壞情況的費用也有上限。
- **怎麼改**：這兩個角色（`github-terraform-plan`、`github-terraform-apply`）刻意不放進 Terraform，避免 Terraform 改到自己的鑰匙。要放寬上限，需在有管理權限的維運會話裡手動修改，並在這裡記錄。

## 2026-12-11 repo 公開

- **決定**：這個 repo 公開。
- **原因**：GitHub 免費方案只有公開 repo 能用 environment 核准關卡；網站 repo 早已公開帳號 ID、儲存空間名稱等資訊。機密（token、email、狀態檔）都不在 repo 裡。

## 2026-12-11 AI 後端放 Cloudflare Workers，不放 EC2

- **決定**：三個網站的 AI 轉接留在 Cloudflare Workers（免費，每天 10 萬次請求內）。
- **原因**：功能只是把請求轉給 DeepSeek，用量小；搬到 EC2 要改寫（KV、D1、Workers AI 語音），每月多 US$22，使用者感覺不到差別。
- **之後**：需要 Postgres、使用者帳號、長時間運行的正式後端，才開共用 EC2（東京 t4g.small，約 US$22/月），開之前走 `approval`。

## 2026-12-11 DNS 暫時手動

- **決定**：Cloudflare DNS 先不納入 Terraform。
- **原因**：需要再一把有 DNS 編輯權限、存在 GitHub Secrets 的 Cloudflare token。紀錄很少（4 筆），先記在 `docs/RUNBOOK.md`。

## 2026-12-11 暫不開 GitHub 機器人帳號

- **現況**：AI 會話用 DHoper 的 GitHub 身分推程式，GitHub 分不出是人還是 AI。理論上會話能用這個身分替自己按核准，或改 repo 設定（拿掉核准關卡、改 Secrets）。
- **決定**：先不開機器人帳號，也不另加規則。靠 AWS 端硬性上限與預算警示兜底。
- **之後**：**Career Ready 後端開始存真實用戶資料前**，開一個機器人帳號（只給 4 個 repo 的寫入權，不在核准名單、不能改設定），把 claude.ai 連的 GitHub 換成它。不用建組織：搬 repo 會改擁有者名稱，弄壞 AWS 的信任設定和 GitHub Pages 網址。

## 2026-12-13 共用主機：EC2 t4g.small，資料庫先裝在主機上（第一個用戶：LineConsole）

- **決定**：開一台東京 t4g.small，用 Docker Compose 跑 Caddy（入口）、各專案的程式、PostgreSQL 17。訪客經 CloudFront 進來，主機的 443 只開給 CloudFront。
- **原因**：LineConsole 要正式收費，需要 Postgres、背景排程、長時間執行；Workers 不適合。照 2026-12-11「AI 後端放 Cloudflare Workers」那條原本的規劃（共用 EC2 約 US$22/月）。
- **資料庫為什麼不用 RDS**：RDS 每月要多約 US$21。還沒有付費客戶前先裝在主機上，用下面的備份兜底；有付費客戶、需要「還原到任一秒」時再搬 RDS（資料量小，搬一次幾分鐘）。
- **備份**：每天台北 02:00 把整個資料庫匯出壓縮，放到 S3 `protogonos-db-backups-<帳號>`，保留 30 天。名稱刻意不用 `dhoper-` 開頭（部署角色刪得掉 `dhoper-*`）；主機也只能放、不能刪。還原流程 2026-12-13 在本機預演過。
- **保護**：主機設 `prevent_destroy`（Terraform 不准刪或重建它），硬碟設成主機終止時不刪。
- **費用**：主機約 US$15.8＋硬碟 20 GB 約 US$1.9＋固定 IP 約 US$3.65，加上 CloudFront、ECR、日誌、備份等零頭，合計約 **US$22–23/月**。
- **不開 NAT Gateway**：主機放公開子網路（固定 IP、防火牆只開 80/443、沒有 SSH，用 Session Manager 登入）。資料庫只在 docker 內部網路，沒有對外開 port。
- **部署方式**：程式 repo 推映像到 ECR；主機每分鐘讀 SSM 的 `compose.yml`、`Caddyfile`、`/protogonos/host/env/*` 並拉新映像（`files/app-host-user-data.sh`）。部署角色不需要碰主機。
- **機密**：資料庫密碼、JWT 金鑰、CloudFront 驗證標頭第一次建立時隨機產生，只存 SSM（`/protogonos/host/env/*`、`/protogonos/lineconsole/prod/*`），Terraform 之後不再覆蓋。

## 2026-12-16 舊的 GitHub Pages 網址直接關掉，不轉址

- **決定**：三個網站搬到 `*.protogonosstudio.com` 後，舊的 `dhoper.github.io/...` 停用，不做自動轉址。
- **原因**：同一個網站兩個網址會分散搜尋結果，舊網址也還能呼叫 AI 後端、共用每日次數。使用者選擇直接關掉。
- **做法**：網站 repo 刪掉發布到 GitHub Pages 的程式、AI 後端只允許新網址；GitHub Pages 本身由使用者在各 repo 的 Settings → Pages 停用（開發會話碰不到這個設定）。

#!/bin/bash
# 共用主機第一次開機時執行一次（之後改這個檔不會重建主機；日常設定走 SSM 參數）。
# 做的事：裝 Docker、設定能從 ECR 拉映像、裝每分鐘同步的排程、裝每天備份資料庫的排程。
set -euo pipefail
exec > >(tee -a /var/log/protogonos-bootstrap.log) 2>&1

COMPOSE_VERSION=v5.8.1
COMPOSE_SHA256=e169103deb35aa6633a78eca0a2a0658275d573dd689a33c839c71badfa00cce

# 剛開機的前幾十秒固定 IP 可能還沒綁上、連不到外面：失敗就等 10 秒重試（最多 5 分鐘）
retry() { for _ in $(seq 1 30); do "$@" && return 0; sleep 10; done; return 1; }

retry dnf install -y docker amazon-ecr-credential-helper
systemctl enable --now docker

# docker compose（AL2023 套件庫沒有，從官方 GitHub 下載並核對檔案雜湊）
mkdir -p /usr/local/lib/docker/cli-plugins
retry curl -fsSL -o /tmp/docker-compose \
  "https://github.com/docker/compose/releases/download/${COMPOSE_VERSION}/docker-compose-linux-aarch64"
echo "${COMPOSE_SHA256}  /tmp/docker-compose" | sha256sum -c -
install -m 0755 /tmp/docker-compose /usr/local/lib/docker/cli-plugins/docker-compose

# 從 ECR 拉映像不用存密碼：用主機權限自動換臨時通行證
mkdir -p /root/.docker
echo '{"credsStore":"ecr-login"}' > /root/.docker/config.json

# 2 GB 記憶體再加 1 GB 置換空間，避免尖峰時程式被系統砍掉
if [ ! -f /swapfile ]; then
  dd if=/dev/zero of=/swapfile bs=1M count=1024
  chmod 600 /swapfile
  mkswap /swapfile
  echo '/swapfile none swap defaults 0 0' >> /etc/fstab
fi
swapon -a || true

mkdir -p /etc/protogonos/caddy

cat > /usr/local/bin/protogonos-sync <<'SCRIPT'
#!/bin/bash
# 每分鐘：讀 SSM 的 compose.yml 與 Caddyfile → 拉 ECR 新映像 → 有變就換容器。
set -euo pipefail
export AWS_REGION=ap-northeast-1
dir=/etc/protogonos

fetch() { # $1 = 參數名稱, $2 = 存到哪
  aws ssm get-parameter --name "/protogonos/host/$1" --query Parameter.Value --output text > "$2.new"
  if cmp -s "$2.new" "$2"; then rm -f "$2.new"; return 1; fi
  mv "$2.new" "$2"
}

caddy_changed=0
fetch compose.yml "$dir/compose.yml" || true

# 機密（例如資料庫密碼）：/protogonos/host/env/* 寫成 compose 的 .env，只有 root 讀得到
umask 077
aws ssm get-parameters-by-path --path /protogonos/host/env/ --with-decryption \
  --query 'Parameters[].[Name,Value]' --output text \
  | awk -F'\t' '{ n = $1; sub(".*/", "", n); print n "=" $2 }' > "$dir/.env.new"
if cmp -s "$dir/.env.new" "$dir/.env"; then rm -f "$dir/.env.new"; else mv "$dir/.env.new" "$dir/.env"; fi
umask 022
fetch Caddyfile "$dir/caddy/Caddyfile" && caddy_changed=1 || true

cd "$dir"
# 自己的映像（ECR）每分鐘檢查；Docker Hub 的（Caddy）一天檢查一次，避免被限流
{ docker compose config --images | grep '\.dkr\.ecr\.' || true; } | xargs -r -n1 docker pull -q > /dev/null \
  || echo "拉新映像失敗，先用主機上現有的版本"
if [ -z "$(find "$dir/.last-full-pull" -mmin -1440 2>/dev/null)" ]; then
  docker compose pull -q && touch "$dir/.last-full-pull"
fi

docker compose up -d --remove-orphans

if [ "$caddy_changed" = 1 ] && docker compose ps --status running --services | grep -qx caddy; then
  docker compose exec -T caddy caddy reload --config /etc/caddy/Caddyfile || docker compose restart caddy
fi

docker image prune -f > /dev/null
SCRIPT
chmod 0755 /usr/local/bin/protogonos-sync

cat > /etc/systemd/system/protogonos-sync.service <<'UNIT'
[Unit]
Description=Sync app host config from SSM and roll out new images
After=docker.service network-online.target
Wants=network-online.target

[Service]
Type=oneshot
Environment=HOME=/root
ExecStart=/usr/local/bin/protogonos-sync
UNIT

cat > /etc/systemd/system/protogonos-sync.timer <<'UNIT'
[Unit]
Description=Run protogonos-sync every minute

[Timer]
OnBootSec=30s
OnUnitActiveSec=60s
AccuracySec=5s

[Install]
WantedBy=timers.target
UNIT

cat > /usr/local/bin/protogonos-backup <<'SCRIPT'
#!/bin/bash
# 每天：把主機上 PostgreSQL 的所有資料庫匯出、壓縮，放到 S3（保留 30 天）。
# 還原：aws s3 cp s3://<bucket>/postgres/<日期>.sql.gz - | gunzip | docker compose exec -T postgres psql -U postgres
#   會看到 2 行 ERROR（postgres 帳號已存在、不能刪自己），是正常的；資料會完整還原（2026-12-13 預演過）。
set -euo pipefail
export AWS_REGION=ap-northeast-1
account=$(aws sts get-caller-identity --query Account --output text)
key="postgres/$(date -u +%Y-%m-%d).sql.gz"
cd /etc/protogonos
docker compose exec -T postgres pg_dumpall -U postgres --clean --if-exists \
  | gzip -9 \
  | aws s3 cp - "s3://protogonos-db-backups-${account}/${key}" --only-show-errors
echo "備份完成：${key}"
SCRIPT
chmod 0755 /usr/local/bin/protogonos-backup

cat > /etc/systemd/system/protogonos-backup.service <<'UNIT'
[Unit]
Description=Back up PostgreSQL on the app host to S3
After=docker.service

[Service]
Type=oneshot
Environment=HOME=/root
ExecStart=/usr/local/bin/protogonos-backup
UNIT

cat > /etc/systemd/system/protogonos-backup.timer <<'UNIT'
[Unit]
Description=Back up PostgreSQL daily at 02:00 Taipei time

[Timer]
OnCalendar=*-*-* 18:00:00 UTC
Persistent=true
RandomizedDelaySec=5min

[Install]
WantedBy=timers.target
UNIT

systemctl daemon-reload
systemctl enable --now protogonos-sync.timer protogonos-backup.timer

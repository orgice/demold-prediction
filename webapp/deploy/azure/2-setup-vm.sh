#!/usr/bin/env bash
# 새 Azure 서버 준비 (서버에 SSH 로 접속해 한 번 실행). 여러 번 실행해도 기존 .env 와 데이터는 그대로 둔다.
#   Docker 설치 · .env 만들기(DB 비밀번호 자동 생성) · 매일 새벽 3시 30분(KST) 백업 등록. 서비스는 켜지 않는다.
#
# 사용:
#   sudo SITE_ADDRESS=formcast.example.com STORAGE_ACCOUNT=stformcast1234 bash 2-setup-vm.sh
set -euo pipefail
: "${SITE_ADDRESS:?접속 주소를 넣으세요 (예: formcast.example.com)}"
: "${STORAGE_ACCOUNT:?1-create-azure.sh 가 알려 준 백업 저장소 이름을 넣으세요}"
[ "$(id -u)" = 0 ] || { echo "sudo 로 실행하세요." >&2; exit 1; }
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
webapp=$(cd "$here/../.." && pwd)

echo "[1/3] Docker 설치"
apt-get update -q
DEBIAN_FRONTEND=noninteractive apt-get install -y -q docker.io docker-compose-v2 docker-buildx curl openssl
systemctl enable --now docker

echo "[2/3] 환경 설정 (.env)"
env="$webapp/.env"
if [ -f "$env" ]; then
  echo "  이미 있어서 그대로 둡니다: $env"
else
  # 비밀번호는 접속 주소(DATABASE_URL)에 그대로 들어가므로 특수문자 없는 16진수로 만든다
  ( umask 077
    sed -e "s|^DB_PASSWORD=.*|DB_PASSWORD=$(openssl rand -hex 24)|" \
        -e "s|^DB_ROOT_PASSWORD=.*|DB_ROOT_PASSWORD=$(openssl rand -hex 24)|" \
        -e "s|^SITE_ADDRESS=.*|SITE_ADDRESS=$SITE_ADDRESS|" \
        -e "s|^APP_URL=.*|APP_URL=https://$SITE_ADDRESS|" \
        -e "s|^COOKIE_SECURE=.*|COOKIE_SECURE=true|" \
        "$webapp/.env.example" > "$env" )
  chown --reference="$webapp/.env.example" "$env"
  echo "  만들었습니다: $env (메일·센서 수집·기상청·AI 값은 비어 있음)"
fi

echo "[3/3] 매일 백업 등록"
printf 'STORAGE_ACCOUNT=%s\n' "$STORAGE_ACCOUNT" > /etc/formcast-backup.env
cat > /etc/systemd/system/formcast-backup.service <<UNIT
[Unit]
Description=FormCast DB backup
After=docker.service network-online.target
Wants=network-online.target
[Service]
Type=oneshot
ExecStart=/usr/bin/env bash "$here/backup.sh"
UNIT
cat > /etc/systemd/system/formcast-backup.timer <<'UNIT'
[Unit]
Description=FormCast DB backup (daily 03:30 KST)
[Timer]
OnCalendar=*-*-* 03:30:00 Asia/Seoul
Persistent=true
[Install]
WantedBy=timers.target
UNIT
systemctl daemon-reload
systemctl enable --now formcast-backup.timer

cat <<INFO

준비 완료. 다음 순서
  전달받은 데이터 넣기   sudo bash $here/restore.sh <handover-…sql.gz>   (끝나면 서비스가 켜집니다)
  상태 점검              sudo bash $here/check.sh
INFO

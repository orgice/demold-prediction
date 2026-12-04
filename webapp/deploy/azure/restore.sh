#!/usr/bin/env bash
# DB 복구: 지금 DB 를 백업 파일의 내용으로 통째로 바꾼다 (지금 내용은 먼저 따로 저장한다).
#   sudo bash restore.sh --list              Azure 에 있는 백업 목록
#   sudo bash restore.sh azure:파일이름       Azure 백업으로 복구
#   sudo bash restore.sh /경로/파일.sql.gz    파일로 복구 (전달받은 handover 파일 등)
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

src=${1:-}
[ -n "$src" ] || { sed -n '2,5p' "$0"; exit 1; }
if [ "$src" = --list ]; then
  [ -n "$STORAGE_ACCOUNT" ] || die "STORAGE_ACCOUNT 설정이 없습니다 ($CONF)"
  blob_list; exit 0
fi
mkdir -p "$BACKUP_DIR"; chmod 700 "$BACKUP_DIR"
case "$src" in
  azure:*)
    [ -n "$STORAGE_ACCOUNT" ] || die "STORAGE_ACCOUNT 설정이 없습니다 ($CONF)"
    name=${src#azure:}
    case "$name" in */*|'') die "파일 이름이 올바르지 않습니다: $name" ;; esac
    file="$BACKUP_DIR/download-$name"
    trap 'rm -f "$file"' EXIT      # 내려받은 사본은 끝나면 지운다 (원본은 Azure 에 있다)
    ( umask 077; blob_curl -o "$file" "$BLOB_URL/$name" ) || die "Azure 에서 받지 못했습니다: $name"
    ;;
  *) file=$src ;;
esac
[ -f "$file" ] || die "파일이 없습니다: $file"
dump_ok "$file" || die "백업 파일이 깨졌거나 중간에 끊겼습니다: $file (DB 는 바꾸지 않았습니다)"

echo "복구할 파일: $file"
echo "지금 DB 의 내용은 모두 이 파일의 내용으로 바뀝니다. 작업하는 동안 화면 접속이 끊깁니다."
read -r -p "계속할까요? (yes): " ok
[ "$ok" = yes ] || die "취소했습니다."

dc up -d --wait db
dc stop backend      # 복구 중에 새 데이터가 들어오지 않게

safety=''
if [ "$(sql "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='demold'")" != 0 ]; then
  safety="$BACKUP_DIR/before-restore-$(date -u +%Y%m%dT%H%M%SZ).sql.gz"
  dump_to "$safety" || die "지금 DB 를 저장하지 못해 멈췄습니다. DB 는 바꾸지 않았습니다. 다시 켜기: docker compose -p $PROJECT --profile https up -d"
  echo "지금 DB 저장: $safety"
fi

sql 'DROP DATABASE demold; CREATE DATABASE demold CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;'
if ! gzip -dc "$file" | in_db 'exec mariadb -udemold --default-character-set=utf8mb4 demold'; then
  echo "복구가 중간에 실패했습니다. 백엔드는 꺼 둔 상태입니다." >&2
  [ -z "$safety" ] || echo "되돌리기: sudo bash $0 $safety" >&2
  exit 1
fi
echo "복구 완료. 서비스를 켭니다."
dc --profile https up -d
echo "확인: sudo bash $(dirname "$0")/check.sh"

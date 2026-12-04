#!/usr/bin/env bash
# [기존 운영 서버 전용] 다른 회사에 넘길 DB 파일 만들기. 원래 DB 의 내용은 바꾸지 않는다.
#   sudo bash export-handover.sh
# 넣지 않는 것: 사용자 계정·로그인 세션·로그인 실패 기록·변경 기록의 내용, 회차의 '알림 받을 메일' (테이블 구조만 넣는다)
# 회차 이름·현장·메모에 적힌 글은 그대로 들어가므로 넘기기 전에 화면에서 확인한다.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

mkdir -p "$BACKUP_DIR"; chmod 700 "$BACKUP_DIR"
file="$BACKUP_DIR/handover-formcast-$(date -u +%Y%m%dT%H%M%SZ).sql.gz"
tmp=_handover_pour      # 메일 주소를 지운 회차 사본 (잠깐 만들었다가 지운다)
private="app_user user_session login_failure audit_log"
dump='mariadb-dump -udemold --single-transaction --quick --no-tablespaces --default-character-set=utf8mb4'
clean() { sql "DROP TABLE IF EXISTS $tmp" || true; rm -f "$file.part"; }
trap clean EXIT

sql "DROP TABLE IF EXISTS $tmp; CREATE TABLE $tmp LIKE pour; INSERT INTO $tmp SELECT * FROM pour; UPDATE $tmp SET notify_emails=NULL"
ignore="--ignore-table=demold.pour --ignore-table=demold.$tmp"
for t in $private; do ignore="$ignore --ignore-table=demold.$t"; done
( umask 077
  { in_db "$dump --no-data demold $private" \
    && in_db "$dump demold $tmp" | sed "s/\`$tmp\`/\`pour\`/g" \
    && in_db "$dump $ignore demold"; } | gzip > "$file.part" )
dump_ok "$file.part" || die "파일이 끝까지 만들어지지 않았습니다."
mv "$file.part" "$file"
echo "전달용 파일: $file ($(du -h "$file" | cut -f1))"
echo "SHA-256: $(openssl dgst -sha256 "$file" | sed 's/.*= //')"
echo "공개 저장소에 올리지 말고, 접근이 제한된 방법으로 전달하세요. 위 SHA-256 값은 다른 경로로 알려 주세요."

#!/usr/bin/env bash
# 상태 점검: 데이터 건수 + 고쳐야 할 설정 (아무것도 바꾸지 않는다)
#   sudo bash check.sh
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"
bad=0
warn() { echo "  [확인 필요] $*"; bad=1; }
ok() { echo "  [정상] $*"; }

echo "== 데이터 (건수)"
for t in pour strength_test excluded_range pressure moisture sensor_10min upload_log app_user audit_log; do
  printf '  %-16s %s\n' "$t" "$(sql "SELECT COUNT(*) FROM $t")"
done
printf '  %-16s %s\n' "측압 마지막 시각" "$(sql 'SELECT MAX(timestamp) FROM pressure')"
printf '  %-16s %s\n' "공시체 강도 합계" "$(sql 'SELECT ROUND(COALESCE(SUM(COALESCE(s1,0)+COALESCE(s2,0)+COALESCE(s3,0)),0),3) FROM strength_test')"

echo "== 설정"
[ -n "$(envval DB_PASSWORD)" ] && [ -n "$(envval DB_ROOT_PASSWORD)" ] && ok "DB 비밀번호 설정됨" \
  || warn "DB 비밀번호가 비어 있어 공개된 기본값을 씁니다"
[ "$(envval SEED_TEST_USERS)" = true ] && warn "SEED_TEST_USERS=true (시험 계정 생성)" || ok "시험 계정 생성 꺼짐"
n=$(sql "SELECT COUNT(*) FROM app_user WHERE login_id IN ('test-admin','test-editor','test-viewer') AND active=1")
[ "$n" = 0 ] && ok "사용 중인 시험 계정 없음" || warn "비밀번호가 공개된 시험 계정 ${n}개가 켜져 있습니다 (화면 › 사용자 관리에서 삭제)"
case "$(envval SITE_ADDRESS)" in ''|localhost) warn "SITE_ADDRESS 가 비어 있거나 localhost 입니다" ;; *) ok "접속 주소 $(envval SITE_ADDRESS)" ;; esac
[ -n "$(envval SMTP_HOST)" ] && ok "알림 메일 켜짐 ($(envval SMTP_HOST))" || echo "  [꺼짐] 알림 메일 자동 발송 (쓰지 않으면 정상)"
[ -n "$(envval DELTA_SHARE_FILE)" ] && ok "센서 자동 수집 파일 지정됨" || echo "  [꺼짐] 센서 자동 수집 (쓰지 않으면 정상)"
[ -n "$(envval LLM_BASE_URL)" ] && [ -n "$(envval LLM_API_KEY)" ] && ok "AI 상담 켜짐 ($(envval LLM_MODEL))" || echo "  [꺼짐] AI 상담 (쓰지 않으면 정상)"
[ "$(sql "SELECT COUNT(*) FROM app_user WHERE role='admin' AND active=1")" != 0 ] && ok "관리자 계정 있음" || warn "관리자 계정이 없습니다 (안내서의 '관리자 계정 만들기')"

echo "== 백업"
last=$(find "$BACKUP_DIR" -name 'formcast-*.sql.gz' -mtime -1 2>/dev/null | sort | tail -n 1)
[ -n "$last" ] && ok "최근 24시간 안에 백업함: $(basename "$last")" || warn "최근 24시간 안에 만든 백업이 없습니다"
[ -n "$STORAGE_ACCOUNT" ] && ok "Azure 저장소 $STORAGE_ACCOUNT" || warn "Azure 저장소 설정이 없어 백업이 이 서버에만 있습니다"
exit $bad

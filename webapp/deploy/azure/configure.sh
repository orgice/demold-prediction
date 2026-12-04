#!/usr/bin/env bash
# 선택 기능 켜고 끄기. 값을 물어보고, 연결을 시험한 뒤 .env 에 저장하고 서비스를 다시 켠다.
#   sudo bash configure.sh ai on                  AI 상담 사용 (Azure OpenAI)
#   sudo bash configure.sh ai off                 AI 상담 미사용 (화면에서 메뉴도 사라짐)
#   sudo bash configure.sh mail on|off            알림 메일 자동 발송
#   sudo bash configure.sh sensor <파일>|off      센서 자동 수집 (Delta Sharing 자격증명 파일)
#   sudo bash configure.sh weather                기상청 예보 인증키
# 시험에 실패하면 .env 를 원래대로 되돌린다.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

usage() { sed -n '2,8p' "$0"; exit 1; }
ask() {   # ask 변수 "질문" [기본값]
  local v; read -r -p "$2${3:+ [$3]}: " v; v=${v:-${3:-}}
  [ -n "$v" ] || die "값이 필요합니다."
  printf -v "$1" '%s' "$v"
}
ask_secret() { local v; read -r -s -p "$2 (입력해도 화면에 보이지 않음): " v; echo; [ -n "$v" ] || die "값이 필요합니다."; printf -v "$1" '%s' "$v"; }
run_once() { dc run --rm --no-deps -T "$@" </dev/null; }

[ -f "$ENV_FILE" ] || die ".env 가 없습니다. 2-setup-vm.sh 를 먼저 실행하세요."
saved=$(umask 077; mktemp); cat "$ENV_FILE" > "$saved"
done_ok=0
restore_env() { [ "$done_ok" = 1 ] || { cat "$saved" > "$ENV_FILE"; echo "설정을 바꾸지 않았습니다 (.env 를 원래대로 되돌림)." >&2; }; rm -f "$saved"; }
trap restore_env EXIT
apply() { done_ok=1; dc --profile https up -d "$@"; }

# AI 용 검색 색인을 담는 곳 (저장소에 올라가지 않는 폴더)
index_dir="$WEBAPP/backend/app/data"; index="$index_dir/guideline_chunks.json"; mark="$index_dir/.made-by-configure"

case "${1:-} ${2:-}" in
  "ai on")
    echo "Azure 에서 만든 AI 리소스의 값을 넣습니다 (안내서 'AI 상담을 사용하는 경우')."
    ask url "리소스 주소 (예: https://이름.openai.azure.com)"
    case "$url" in https://*) ;; *) die "주소는 https:// 로 시작해야 합니다." ;; esac
    url=$(printf '%s' "$url" | sed -E 's#^(https://[^/]+).*#\1#')/openai/v1
    ask_secret key "API 키"
    ask chat "대화 모델 배포 이름" gpt-6-luna
    ask embed "임베딩 모델 배포 이름" text-embedding-3-small
    set_env LLM_PROVIDER azure; set_env LLM_BASE_URL "$url"; set_env LLM_API_KEY "$key"
    set_env LLM_MODEL "$chat"; set_env EMBED_MODEL "$embed"
    echo "연결을 시험합니다."
    dc build -q backend
    run_once backend python -m scripts.check_ai || die "AI 연결 시험에 실패했습니다. 위 오류를 확인하세요."
    if [ -f "$index" ] && [ ! -f "$mark" ]; then
      echo "주의: 직접 만든 가이드라인 색인이 있어 그대로 둡니다. 새 임베딩 모델로 다시 만들기 전에는 키워드 검색만 합니다."
    else
      echo "가이드라인 검색 색인을 새 모델로 만듭니다."
      mkdir -p "$index_dir"
      run_once -v "$index_dir:/app/app/data" backend python scripts/build_guideline_index.py --summary --local \
        || die "색인을 만들지 못했습니다."
      touch "$mark"
    fi
    apply --build
    echo "AI 상담을 켰습니다. 화면을 새로 고치면 메뉴가 보입니다."
    ;;
  "ai off")
    set_env LLM_BASE_URL ""; set_env LLM_API_KEY ""
    apply
    echo "AI 상담을 껐습니다. 예측과 알림은 그대로 동작합니다. Azure 의 AI 리소스는 필요 없으면 직접 지우세요."
    ;;
  "mail on")
    ask host "메일 서버" smtp.azurecomm.net
    ask port "포트" 587
    case "$port" in 587) sec=starttls ;; 465) sec=ssl ;; *) die "587 또는 465 만 지원합니다 (Azure 는 25번을 막습니다)." ;; esac
    ask user "SMTP 사용자 이름"
    ask_secret pass "SMTP 비밀번호 (Azure 는 Entra 앱의 클라이언트 암호)"
    ask from "보내는 주소"
    ask to "시험 메일과 장애 알림을 받을 주소"
    set_env SMTP_HOST "$host"; set_env SMTP_PORT "$port"; set_env SMTP_SECURITY "$sec"
    set_env SMTP_USER "$user"; set_env SMTP_PASSWORD "$pass"; set_env SMTP_FROM "$from"; set_env ALERT_EMAILS "$to"
    echo "시험 메일을 보냅니다."
    run_once -e "TEST_TO=$to" backend python -c '
import os
from app import notify
notify.send_mail([os.environ["TEST_TO"]], "[FormCast] 알림 메일 시험 발송", "FormCast 알림 메일 설정 확인용 메일입니다.")' \
      || die "메일을 보내지 못했습니다. 위 오류를 확인하세요."
    apply
    echo "알림 메일을 켰습니다. $to 로 시험 메일이 왔는지 확인하고, 각 회차의 설정에서 '알림 받을 메일'을 입력하세요."
    ;;
  "mail off")
    set_env SMTP_HOST ""
    apply
    echo "알림 메일 자동 발송을 껐습니다. 대시보드에서 메일 초안은 계속 쓸 수 있습니다."
    ;;
  "sensor off")
    set_env DELTA_SHARE_FILE ""
    apply
    echo "센서 자동 수집을 껐습니다. CSV 업로드는 계속 쓸 수 있습니다."
    ;;
  "sensor "?*)
    [ -f "$2" ] || die "파일이 없습니다: $2"
    grep -q '"bearerToken"' "$2" && grep -q '"endpoint"' "$2" || die "Delta Sharing 자격증명 파일이 아닙니다: $2"
    share=${DELTA_DEST:-/etc/formcast/delta.share}
    mkdir -p "$(dirname "$share")"; install -m 600 "$2" "$share"
    set_env DELTA_SHARE_FILE "$share"
    apply
    dc --profile https up -d --force-recreate backend      # 파일만 새로 바꾼 경우에도 다시 읽게
    echo "센서 자동 수집을 켰습니다. 10분쯤 뒤 '센서 데이터' 화면에서 수집 상태를 확인하고, 올려 둔 원래 파일 $2 은 지우세요."
    ;;
  "weather ")
    ask_secret key "공공데이터포털 인증키 (Decoding)"
    set_env KMA_SERVICE_KEY "$key"
    apply
    echo "인증키를 저장했습니다. 각 회차의 설정에서 '현장 위치'를 고르면 예보를 씁니다."
    ;;
  *) done_ok=1; usage ;;
esac

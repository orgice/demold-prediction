# backup.sh · restore.sh · check.sh 가 같이 쓰는 함수 (직접 실행하지 않는다)
# 설정: /etc/formcast-backup.env (2-setup-vm.sh 가 만든다). 없으면 Azure 업로드 없이 이 서버에만 저장한다.
WEBAPP=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
CONF=${FORMCAST_BACKUP_CONF:-/etc/formcast-backup.env}
# shellcheck disable=SC1090
if [ -f "$CONF" ]; then . "$CONF"; fi
PROJECT=${COMPOSE_PROJECT:-demold_public}     # docker compose -p 이름. 바뀌면 DB 볼륨도 달라진다
BACKUP_DIR=${BACKUP_DIR:-/var/backups/formcast}
KEEP_LOCAL_DAYS=${KEEP_LOCAL_DAYS:-7}
STORAGE_ACCOUNT=${STORAGE_ACCOUNT:-}
BLOB_URL=${BLOB_URL:-https://$STORAGE_ACCOUNT.blob.core.windows.net/db-backup}
IMDS_URL=${IMDS_URL:-http://169.254.169.254}

die() { echo "오류: $*" >&2; exit 1; }
dc() { docker compose -p "$PROJECT" -f "$WEBAPP/docker-compose.yml" --project-directory "$WEBAPP" "$@"; }
# DB 컨테이너 안에서 실행한다. 비밀번호는 컨테이너 환경변수에 있는 값을 쓴다 (명령줄에 드러나지 않음)
in_db() { dc exec -T db sh -c "export MYSQL_PWD=\"\$MARIADB_PASSWORD\"; $1"; }
sql() { in_db 'exec mariadb -udemold -N -B --default-character-set=utf8mb4 demold' <<<"$1"; }

# 압축이 멀쩡하고 덤프가 끝까지 쓰였는지 (중간에 끊긴 파일을 백업으로 믿지 않도록)
dump_ok() { gzip -t "$1" 2>/dev/null && gzip -dc "$1" | tail -n 3 | grep -q -- '-- Dump completed'; }

# 덤프를 임시 파일로 받은 뒤 검사를 통과하면 제 이름을 붙인다
dump_to() {
  ( set -o pipefail; umask 077
    in_db 'exec mariadb-dump -udemold --single-transaction --quick --no-tablespaces --default-character-set=utf8mb4 demold' \
      | gzip > "$1.part" ) || { rm -f "$1.part"; return 1; }
  dump_ok "$1.part" || { rm -f "$1.part"; return 1; }
  mv "$1.part" "$1"
}

# Azure VM 의 신원(관리 ID)으로 저장소에 요청한다. 토큰은 파일·명령줄에 남기지 않는다
blob_curl() {
  local token
  token=$(curl -sS --fail --noproxy '*' -H Metadata:true \
    "$IMDS_URL/metadata/identity/oauth2/token?api-version=2018-02-01&resource=https%3A%2F%2Fstorage.azure.com%2F" \
    | sed -n 's/.*"access_token" *: *"\([^"]*\)".*/\1/p')
  [ -n "$token" ] || { echo "Azure 관리 ID 토큰을 받지 못했습니다." >&2; return 1; }
  curl -sS --fail -H 'x-ms-version: 2021-08-06' -H "x-ms-date: $(LC_ALL=C date -u '+%a, %d %b %Y %H:%M:%S GMT')" \
    -K - "$@" <<<"header = \"Authorization: Bearer $token\""
}
blob_list() { blob_curl "$BLOB_URL?restype=container&comp=list" | grep -o '<Name>[^<]*' | sed 's/<Name>//' | sort; }

# ---- .env 읽고 쓰기 ----
ENV_FILE=${ENV_FILE:-$WEBAPP/.env}
envval() {
  [ -f "$ENV_FILE" ] || return 0
  sed -n "s/^$1=//p" "$ENV_FILE" | tail -n 1 | sed "s/^'\(.*\)'\$/\1/"
}
# 값은 작은따옴표로 감싼다 (docker compose 가 $ 를 변수로 바꾸지 않게)
set_env() {
  case "$2" in *"'"*|*$'\n'*) die "$1 값에는 작은따옴표나 줄바꿈을 쓸 수 없습니다" ;; esac
  local tmp; tmp=$(umask 077; mktemp "$ENV_FILE.XXXXXX")
  K=$1 V=$2 awk 'BEGIN{k=ENVIRON["K"]; line=k"="(ENVIRON["V"]==""?"":"\047" ENVIRON["V"] "\047")}
    index($0,k"=")==1 {if(!done) print line; done=1; next} {print} END{if(!done) print line}' "$ENV_FILE" > "$tmp"
  cat "$tmp" > "$ENV_FILE"; rm -f "$tmp"     # 파일 소유자·권한을 그대로 두려고 내용만 바꾼다
}

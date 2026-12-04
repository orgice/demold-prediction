#!/usr/bin/env bash
# DB 백업: 이 서버에 저장하고, Azure 저장소 설정이 있으면 올린다.
#   sudo bash backup.sh            매일 새벽 자동 실행 (2-setup-vm.sh 가 등록)
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

mkdir -p "$BACKUP_DIR"; chmod 700 "$BACKUP_DIR"
file="$BACKUP_DIR/formcast-$(date -u +%Y%m%dT%H%M%SZ).sql.gz"
dump_to "$file" || die "DB 덤프에 실패했습니다. 백업 파일을 만들지 않았습니다."
echo "백업 완료: $file ($(du -h "$file" | cut -f1))"

if [ -n "$STORAGE_ACCOUNT" ]; then
  # Content-MD5 를 함께 보내면 전송 중 깨진 파일을 Azure 가 거부한다
  md5=$(openssl dgst -md5 -binary "$file" | base64)
  blob_curl -T "$file" -H 'x-ms-blob-type: BlockBlob' -H "Content-MD5: $md5" \
    -H 'Content-Type: application/gzip' -o /dev/null "$BLOB_URL/$(basename "$file")" \
    || die "Azure 업로드에 실패했습니다. 이 서버의 파일은 남아 있습니다: $file"
  echo "Azure 업로드 완료: $STORAGE_ACCOUNT/db-backup/$(basename "$file")"
else
  echo "주의: STORAGE_ACCOUNT 설정이 없어 이 서버에만 저장했습니다."
fi

# 백업이 성공했을 때만 오래된 파일을 지운다
find "$BACKUP_DIR" -name 'formcast-*.sql.gz' -mtime "+$KEEP_LOCAL_DAYS" -delete

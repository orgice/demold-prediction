#!/usr/bin/env bash
# CSV 로 처음 데이터 넣기 (전달용 DB 파일이 없을 때). 넣은 뒤 서비스를 켠다.
#   sudo bash load-csv.sh ~/formcast-data
# 폴더 안에 두는 것:
#   sensors/       센서 CSV (측압·수분, 하위 폴더 가능)
#   pours.csv      회차 목록 (형식: webapp/backend/seed/pours.example.csv)
#   strength.csv   공시체 결과 (형식: webapp/backend/seed/strength.example.csv, pour_no 는 pours.csv 의 행 순서)
# 여러 번 실행해도 같은 센서 행과 이름이 같은 회차는 다시 넣지 않는다.
# 이름이 같은 회차는 통째로 건너뛰므로, 회차나 공시체를 고치려면 화면에서 고친다.
set -euo pipefail
. "$(dirname "${BASH_SOURCE[0]}")/common.sh"

[ -d "${1:-}" ] || { sed -n '2,9p' "$0"; exit 1; }
dir=$(cd "$1" && pwd)
for f in pours.csv strength.csv; do [ -f "$dir/$f" ] || die "$dir/$f 이 없습니다."; done
[ -n "$(find "$dir/sensors" -type f -name '*.csv' 2>/dev/null | head -n 1)" ] \
  || die "$dir/sensors 에 센서 CSV 가 없습니다. 센서 값이 있어야 타설 시각을 추정할 수 있습니다."

dc up -d --wait db
dc build -q backend
dc run --rm --no-deps -T -v "$dir:/import:ro" -v "$dir/pours.csv:/app/seed/pours.csv:ro" \
  -v "$dir/strength.csv:/app/seed/strength.csv:ro" backend python -m scripts.seed /import/sensors </dev/null \
  || die "데이터를 넣지 못했습니다. 위 오류를 고친 뒤 다시 실행하면 이어서 넣습니다."
dc --profile https up -d
echo "완료. 화면에서 회차마다 '타설 시점 확인'과 '설정'(부재·설계강도·해체 기준)을 확인하세요."

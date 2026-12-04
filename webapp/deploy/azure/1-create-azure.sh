#!/usr/bin/env bash
# Azure 자원 만들기 (Azure Cloud Shell 의 Bash 에서 한 번 실행)
#   가상 서버(VM) 1대 · 고정 공인 IP · 방화벽(NSG) · 백업 저장소(Blob)를 만든다.
#
#   실행하는 사람에게 구독(또는 리소스 그룹)의 '소유자' 권한이 필요하다 (VM 에 백업 저장 권한을 주기 때문).
#   비용이 발생한다. 만들기 전에 요약을 보여 주고 yes 를 물어본다.
#
# 사용:
#   SSH_PUB_KEY=~/formcast.pub ADMIN_CIDR=203.0.113.10/32 DNS_LABEL=회사이름-formcast bash 1-create-azure.sh
set -euo pipefail

: "${SSH_PUB_KEY:?서버에 접속할 SSH 공개키 파일 경로를 넣으세요 (예: ~/formcast.pub)}"
: "${ADMIN_CIDR:?SSH 를 허용할 회사 IP 대역을 넣으세요 (예: 203.0.113.10/32)}"
: "${DNS_LABEL:?서버 주소 앞부분을 넣으세요 (영문 소문자·숫자·하이픈, 예: mycompany-formcast)}"
RG=${RG:-rg-formcast}
LOCATION=${LOCATION:-koreacentral}
VM=${VM:-vm-formcast}
VM_SIZE=${VM_SIZE:-Standard_B2s_v2}          # 2 vCPU · 8 GB
DISK_GB=${DISK_GB:-128}
ADMIN_USER=${ADMIN_USER:-formcast}
WEB_CIDR=${WEB_CIDR:-Internet}               # 화면 접속을 허용할 대역. 좁히면 인증서 자동 발급이 안 될 수 있다
STORAGE=${STORAGE:-stformcast$(openssl rand -hex 5)}   # 전 세계에서 겹치지 않아야 한다
BACKUP_DAYS=${BACKUP_DAYS:-35}               # 백업 보관 일수

[ -f "$SSH_PUB_KEY" ] || { echo "SSH 공개키 파일이 없습니다: $SSH_PUB_KEY" >&2; exit 1; }
grep -q 'PRIVATE KEY' "$SSH_PUB_KEY" && { echo "개인키입니다. 공개키(.pub)를 넣으세요." >&2; exit 1; }
case "$ADMIN_CIDR" in
  */0|'*'|Internet|Any) echo "SSH 를 인터넷 전체에 열 수 없습니다. 회사 IP 대역을 넣으세요." >&2; exit 1 ;;
esac

cat <<INFO
구독           $(az account show --query name -o tsv)
리소스 그룹    $RG ($LOCATION)
서버           $VM  $VM_SIZE  디스크 ${DISK_GB}GB  Ubuntu 24.04
주소           $DNS_LABEL.$LOCATION.cloudapp.azure.com
SSH 허용       $ADMIN_CIDR
화면 허용      $WEB_CIDR (443, 80)
백업 저장소    $STORAGE (${BACKUP_DAYS}일 보관)
INFO
read -r -p "이대로 만들까요? 비용이 발생합니다. (yes): " ok
[ "$ok" = yes ] || { echo "취소했습니다."; exit 1; }

az group create -n "$RG" -l "$LOCATION" -o none

echo "[1/4] 네트워크와 방화벽"
az network nsg create -g "$RG" -n nsg-formcast -o none
az network nsg rule create -g "$RG" --nsg-name nsg-formcast -n allow-ssh-admin --priority 100 \
  --access Allow --protocol Tcp --source-address-prefixes "$ADMIN_CIDR" --destination-port-ranges 22 -o none
az network nsg rule create -g "$RG" --nsg-name nsg-formcast -n allow-web --priority 110 \
  --access Allow --protocol Tcp --source-address-prefixes "$WEB_CIDR" --destination-port-ranges 80 443 -o none
az network vnet create -g "$RG" -n vnet-formcast --address-prefixes 10.20.0.0/16 \
  --subnet-name snet-formcast --subnet-prefixes 10.20.1.0/24 -o none
az network vnet subnet update -g "$RG" --vnet-name vnet-formcast -n snet-formcast \
  --network-security-group nsg-formcast -o none
# 고정 공인 IP: 들어오는 접속과 나가는 통신(센서 수집·기상청·메일)에 모두 쓴다
az network public-ip create -g "$RG" -n pip-formcast --sku Standard --allocation-method Static \
  --dns-name "$DNS_LABEL" -o none

echo "[2/4] 서버 (몇 분 걸립니다)"
az vm create -g "$RG" -n "$VM" --image Canonical:ubuntu-24_04-lts:server:latest --size "$VM_SIZE" \
  --admin-username "$ADMIN_USER" --authentication-type ssh --ssh-key-values "$SSH_PUB_KEY" \
  --os-disk-size-gb "$DISK_GB" --storage-sku StandardSSD_LRS \
  --vnet-name vnet-formcast --subnet snet-formcast --nsg "" --public-ip-address pip-formcast \
  --assign-identity '[system]' -o none

echo "[3/4] 백업 저장소"
az storage account create -g "$RG" -n "$STORAGE" -l "$LOCATION" --sku Standard_ZRS --kind StorageV2 \
  --min-tls-version TLS1_2 --allow-blob-public-access false --allow-shared-key-access false -o none
az storage container-rm create -g "$RG" --storage-account "$STORAGE" -n db-backup -o none
# 실수로 지운 백업을 14일 안에 되살릴 수 있게
az storage account blob-service-properties update -g "$RG" -n "$STORAGE" \
  --enable-delete-retention true --delete-retention-days 14 \
  --enable-container-delete-retention true --container-delete-retention-days 14 -o none
policy=$(mktemp)
cat > "$policy" <<JSON
{"rules":[{"enabled":true,"name":"delete-old-backups","type":"Lifecycle","definition":{
  "filters":{"blobTypes":["blockBlob"],"prefixMatch":["db-backup/"]},
  "actions":{"baseBlob":{"delete":{"daysAfterModificationGreaterThan":$BACKUP_DAYS}}}}}]}
JSON
az storage account management-policy create -g "$RG" --account-name "$STORAGE" --policy "@$policy" -o none
rm -f "$policy"

echo "[4/4] 서버에 백업 저장 권한 주기 (비밀번호·키 없이 서버 신원으로 접근)"
vm_id=$(az vm show -g "$RG" -n "$VM" --query identity.principalId -o tsv)
st_id=$(az storage account show -g "$RG" -n "$STORAGE" --query id -o tsv)
az role assignment create --assignee-object-id "$vm_id" --assignee-principal-type ServicePrincipal \
  --role "Storage Blob Data Contributor" --scope "$st_id/blobServices/default/containers/db-backup" -o none

ip=$(az network public-ip show -g "$RG" -n pip-formcast --query ipAddress -o tsv)
cat <<INFO

완료. 아래 값을 기록해 두세요.
  접속            ssh $ADMIN_USER@$ip
  서버 주소       $DNS_LABEL.$LOCATION.cloudapp.azure.com
  백업 저장소     $STORAGE
회사 도메인을 쓰려면 DNS 의 A 레코드를 $ip 로 지정하세요.
INFO

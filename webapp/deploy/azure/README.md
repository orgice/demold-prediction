# FormCast Azure 설치 안내서

FormCast를 회사의 Microsoft Azure에 직접 설치하고 운영하는 방법입니다. GitHub의 코드와 함께 받은 자료만으로 진행할 수 있습니다. Linux 명령을 다룰 수 있는 담당자가 순서대로 실행하면 됩니다.

## 1. 설치 전에 확인하기

### 받은 자료

| 자료 | 용도 |
|---|---|
| GitHub 주소 | `https://github.com/orgice/demold-prediction` 프로그램 전체와 설치 스크립트 |
| `pours.csv`, `strength.csv` | 시험 타설 회차 목록과 공시체 압축강도 결과. 강도 예측은 공시체 결과로 계산하므로 꼭 필요합니다. |
| 매뉴얼과 시스템 구성 문서 | 화면 사용 방법, 프로그램 구조 |

### 회사가 준비할 것

| 준비물 | 비고 |
|---|---|
| Azure 구독의 **소유자** 권한 | 서버가 백업 저장소를 쓰도록 권한을 주는 데 필요합니다. |
| 관리자 PC가 쓰는 회사 공인 IP | 서버 관리 접속(SSH)은 이 IP에서만 허용합니다. |
| 센서 CSV 원본 | 회사가 가진 측압·수분 CSV. `pours.csv`에 있는 타설일의 파일이 모두 필요합니다. |
| 회사 도메인 (선택) | 없으면 Azure가 주는 주소를 씁니다. |
| 공공데이터포털 인증키 (선택) | ‘기상청 단기예보’와 ‘지상(종관, ASOS) 시간자료’ 활용신청. 없으면 최근 24시간 기온이 반복된다고 보고 예측합니다. |
| 센서 자격증명 파일 (선택) | 센서 플랫폼 담당자가 발급하는 Delta Sharing 파일. 없으면 CSV를 올려 씁니다. |

### 설치할 버전 고르기

AI 상담과 알림 메일은 따로 켜고 끌 수 있습니다. 둘 다 끈 상태로 설치되며, 나중에 언제든 바꿀 수 있습니다.

| 기능 | 사용 | 미사용 |
|---|---|---|
| AI 상담 | 질문에 AI가 예측 결과와 해체 기준을 찾아 답합니다. Azure AI 사용료가 듭니다. 질문과 조회한 회차 정보가 Azure AI로 전송됩니다. | 화면에서 AI 메뉴가 사라집니다. 예측, 그래프, 알림은 그대로 동작합니다. |
| 알림 메일 | 해체 기준에 도달하기 하루 전에 자동으로 메일을 보냅니다. 메일 발송 계정이 필요합니다. | 대시보드에서 메일 초안을 열어 직접 보냅니다. |

### 만들어지는 구성

한국 중부 지역에 가상 서버 1대(2코어, 메모리 8GB, Ubuntu 24.04)를 만들고, 그 안에서 화면·서버 프로그램·MariaDB를 Docker로 실행합니다. 화면은 HTTPS로 인터넷에 열리고 로그인해야 볼 수 있습니다. 데이터베이스는 매일 새벽 3시 30분에 백업해 별도 Azure 저장소에 35일 동안 보관합니다.

비용은 가상 서버, 디스크, 공인 IP, 백업 저장소에서 발생하며 AI와 메일은 쓴 만큼 더해집니다. 실제 금액은 회사의 Azure 계약 조건으로 확인하세요.

## 2. 설치하기

### 2-1. 접속 키 만들기 (관리자 PC)

```bash
ssh-keygen -t ed25519 -f ~/.ssh/formcast
```

`formcast`는 비밀로 보관하고, `formcast.pub`만 다음 단계에서 씁니다.

### 2-2. Azure 서버 만들기 (Azure Cloud Shell)

Azure Portal 위쪽의 Cloud Shell을 Bash로 열고 `formcast.pub`를 업로드한 뒤 실행합니다. `ADMIN_CIDR`에는 회사 공인 IP를, `DNS_LABEL`에는 다른 곳과 겹치지 않는 이름을 넣습니다.

```bash
git clone https://github.com/orgice/demold-prediction.git ~/formcast
cd ~/formcast/webapp/deploy/azure
SSH_PUB_KEY=~/formcast.pub \
ADMIN_CIDR=203.0.113.10/32 \
DNS_LABEL=mycompany-formcast \
bash 1-create-azure.sh
```

만들 내용을 보여 주면 확인하고 `yes`를 입력합니다. 끝나면 나오는 **접속 명령, 서버 주소, 백업 저장소 이름**을 적어 둡니다. 회사 도메인을 쓰려면 DNS의 A 레코드를 서버 IP로 지정하고, 적용된 뒤에 다음으로 넘어갑니다.

### 2-3. 서버 준비 (새 서버)

관리자 PC에서 서버에 접속해 실행합니다. `SITE_ADDRESS`에는 앞에서 적어 둔 서버 주소나 회사 도메인을 넣습니다.

```bash
ssh -i ~/.ssh/formcast formcast@<서버 IP>
git clone https://github.com/orgice/demold-prediction.git ~/formcast
cd ~/formcast/webapp/deploy/azure
sudo SITE_ADDRESS=mycompany-formcast.koreacentral.cloudapp.azure.com \
     STORAGE_ACCOUNT=<백업 저장소 이름> \
     bash 2-setup-vm.sh
```

Docker를 설치하고, DB 비밀번호를 자동으로 만들어 `webapp/.env`에 저장하고, 매일 백업을 등록합니다.

### 2-4. 데이터 넣기

관리자 PC에 아래처럼 폴더를 만듭니다. 파일 이름 `pours.csv`와 `strength.csv`는 바꾸지 않습니다.

```bash
formcast-data/
  pours.csv        받은 파일
  strength.csv     받은 파일
  sensors/         회사가 가진 측압·수분 CSV 전부
```

폴더를 서버로 보냅니다.

```bash
scp -r -i ~/.ssh/formcast formcast-data formcast@<서버 IP>:
```

서버에서 데이터를 넣습니다. 프로그램을 만들고 센서 값을 읽느라 몇 분 걸리며, 끝나면 서비스가 켜집니다.

```bash
cd ~/formcast/webapp/deploy/azure
sudo bash load-csv.sh ~/formcast-data
```

- 회차마다 ‘추정 타설’ 시각과 공시체 건수가 나오면 정상입니다. 중간에 멈추면 원인을 고치고 다시 실행하세요. 이미 들어간 센서 값은 중복되지 않습니다.
- 타설 시각은 측압으로 **추정한 값**입니다. 실제 시각을 알면 각 회차의 ‘타설 시점 확인’에서 고치세요. 예측이 달라집니다.
- 부재, 설계기준강도, 해체 기준은 CSV에 없습니다. 각 회차의 ‘설정’에서 입력하세요.
- `handover-formcast-….sql.gz` 파일을 따로 받았다면 `load-csv.sh` 대신 `sudo bash restore.sh <파일>`을 실행합니다. 이때는 CSV가 필요 없습니다.

### 2-5. 관리자 계정 만들기

비밀번호를 두 번 입력합니다.

```bash
cd ~/formcast/webapp
sudo docker compose -p demold_public exec backend \
     python -m scripts.create_admin <관리자 ID> <이름>
```

브라우저에서 `https://<서버 주소>`를 열어 로그인합니다. 다른 사용자는 화면의 ‘사용자 관리’에서 추가합니다.

### 2-6. 센서와 기상청 연결 (선택)

센서 자격증명 파일은 2-4처럼 `scp`로 서버에 올린 뒤 실행합니다.

```bash
cd ~/formcast/webapp/deploy/azure
sudo bash configure.sh sensor ~/config.share
sudo bash configure.sh weather
```

기상청 예보는 각 회차의 ‘설정’에서 현장 위치를 골라야 적용됩니다.

### 2-7. 점검

```bash
sudo bash backup.sh
sudo bash check.sh
```

‘확인 필요’가 하나도 없으면 기본 설치가 끝난 것입니다. 서버에 남은 데이터 폴더와 자격증명 사본은 지웁니다.

## 3. AI 상담

### 미사용 버전

추가로 할 일이 없습니다. 쓰다가 끌 때만 아래를 실행합니다.

```bash
sudo bash configure.sh ai off
```

### 사용 버전

1. Azure Portal에서 **Azure OpenAI**(Microsoft Foundry) 리소스를 한국 중부에 만듭니다.
2. 모델 배포에서 대화 모델 **gpt-6-luna**를 ‘글로벌 표준’으로 배포합니다.
3. 같은 방법으로 임베딩 모델 **text-embedding-3-small**을 배포합니다. 배포 이름은 모델 이름과 같게 두면 편합니다.
4. 리소스의 ‘키 및 엔드포인트’에서 엔드포인트 주소와 키를 복사합니다.
5. 서버에서 아래를 실행하고 물어보는 값을 넣습니다.

```bash
cd ~/formcast/webapp/deploy/azure
sudo bash configure.sh ai on
```

연결을 먼저 시험하고, 성공하면 해체 기준 검색 자료를 새로 만든 뒤 AI 메뉴를 켭니다. 실패하면 이유를 보여 주고 설정을 원래대로 되돌립니다.

- **데이터 처리 위치:** ‘글로벌 표준’은 질문이 한국 밖의 Azure 지역에서 처리될 수 있습니다. 사내 규정으로 허용되지 않으면 미사용 버전을 쓰거나, 한국에서만 처리하는 배포 방식이 있는지 Azure에서 확인하세요.
- **모델 교체:** Microsoft 안내로는 gpt-6-luna가 2028년 3월, 임베딩 모델이 2028년 2월에 종료됩니다. 다른 모델로 바꿀 때도 같은 명령을 다시 실행합니다. 도구 호출(function calling)을 Chat Completions에서 지원하는 모델이어야 합니다.
- **답변의 한계:** AI는 강도를 계산하지 않고 예측 결과를 찾아 설명합니다. AI 답변만으로 해체를 결정하지 마세요.

## 4. 알림 메일

### 미사용 버전

추가로 할 일이 없습니다. 쓰다가 끌 때만 아래를 실행합니다.

```bash
sudo bash configure.sh mail off
```

### 사용 버전

1. Azure Portal에서 **Email Communication Services**와 **Communication Services** 리소스를 만들고, 보내는 도메인을 인증해 연결합니다.
2. Entra ID에 앱을 등록하고 클라이언트 암호를 만듭니다. 그 앱에 Communication Services 리소스의 ‘Communication and Email Service Owner’ 역할을 줍니다.
3. Communication Services의 ‘SMTP 사용자 이름’에서 그 앱에 연결된 사용자 이름을 만듭니다.
4. 서버에서 아래를 실행합니다. 비밀번호에는 클라이언트 암호를 넣습니다.

```bash
cd ~/formcast/webapp/deploy/azure
sudo bash configure.sh mail on
```

시험 메일이 도착하면 각 회차의 ‘설정’에서 ‘알림 받을 메일’을 입력합니다. 처음에는 이 주소가 비어 있습니다.

- 회사에 다른 메일 서버가 있으면 587번 또는 465번 포트로 그 서버를 쓸 수 있습니다.
- Microsoft 365 메일 계정은 권하지 않습니다. FormCast가 쓰는 ID·비밀번호 방식을 Microsoft가 2026년 12월 말부터 기본으로 끌 예정입니다.
- 클라이언트 암호는 만료일이 있습니다. 만료 전에 새로 만들어 같은 명령을 다시 실행하세요.
- Microsoft가 Communication Services 제품군의 일부 종료를 안내하고 있습니다. 만들기 전에 이메일 기능의 지원 기간을 확인하세요.

## 5. 설치 확인표

| 확인 | 항목 |
|---|---|
| ☐ | `https://` 주소로 열리고 브라우저 경고가 없다 |
| ☐ | 회차 5건과 공시체 결과가 화면에 보이고, 회차마다 강도 예측 그래프가 나온다 |
| ☐ | 회차마다 타설 시각을 확인하고 부재·설계기준강도·해체 기준을 입력했다 |
| ☐ | `check.sh`에 ‘확인 필요’가 없다 |
| ☐ | `sudo bash restore.sh --list`에 오늘 백업이 보인다 |
| ☐ | 관리자 계정이 2개 이상 있다 |
| ☐ | (센서 사용) 센서 데이터 화면에 새 측정값이 들어온다 |
| ☐ | (AI 사용) AI 상담에 회차를 물으면 화면의 예측값과 같은 값으로 답한다 |
| ☐ | (AI 미사용) 위쪽 메뉴에 AI 상담이 없다 |
| ☐ | (메일 사용) 시험 메일이 도착했고 회차마다 받을 주소를 넣었다 |
| ☐ | `webapp/.env`와 센서 자격증명을 Azure Key Vault 같은 회사 비밀 저장소에 보관했다 |

## 6. 운영하기

| 주기 | 할 일 |
|---|---|
| 매주 | `sudo bash check.sh`로 백업과 설정을 확인합니다. **백업이 실패해도 메일로 알려 주지 않습니다.** 이유는 `sudo journalctl -u formcast-backup`에서 봅니다. |
| 매월 | Ubuntu 보안 업데이트와 재부팅, 디스크 남은 공간 확인, 퇴사자 계정 정리 |
| 분기마다 | 별도 시험 서버에서 백업을 실제로 복구해 봅니다. |

### 백업으로 되돌리기

```bash
cd ~/formcast/webapp/deploy/azure
sudo bash restore.sh --list
sudo bash restore.sh azure:formcast-<날짜>.sql.gz
```

지금 데이터를 먼저 따로 저장한 뒤 바꿉니다. 하루 한 번 백업하므로 마지막 백업 뒤에 입력한 내용은 사라질 수 있습니다.

### 프로그램 업데이트

```bash
cd ~/formcast
sudo bash webapp/deploy/azure/backup.sh
git pull
cd webapp
sudo docker compose -p demold_public --profile https up -d --build
```

코드를 직접 고치거나 업데이트 시점을 회사가 정하려면, GitHub 저장소를 회사 저장소로 복사하고 `git clone` 주소를 그 저장소로 바꿔 쓰세요.

### 하지 말아야 할 것

- `docker compose down -v`를 실행하지 마세요. **데이터베이스까지 지워집니다.**
- 명령의 `-p demold_public`을 바꾸지 마세요. 빈 데이터베이스로 새로 시작합니다.
- 설치한 뒤 `.env`의 `DB_PASSWORD`를 고치지 마세요. DB의 비밀번호는 그대로라 접속이 끊깁니다.
- `.env`, 자격증명, 백업 파일을 GitHub에 올리지 마세요.

## 7. 문제가 생겼을 때

| 증상 | 확인할 것 |
|---|---|
| 2-2에서 권한 또는 정책 오류 | 구독의 소유자 권한이 있는지, 회사 정책이 한국 중부 지역·공인 IP·서버 크기를 막는지 확인합니다. 서버 크기는 명령 앞에 `VM_SIZE=…`를 붙여 바꿀 수 있습니다. |
| 화면이 열리지 않거나 인증서 경고 | 주소가 서버 IP를 가리키는지, 80·443 포트가 열려 있는지 봅니다. 인증서 기록은 `sudo docker compose -p demold_public logs caddy`에 있습니다. |
| 서버에 SSH로 접속되지 않음 | 회사 공인 IP가 바뀌었으면 Azure Portal의 `nsg-formcast`에서 `allow-ssh-admin` 규칙의 IP를 고칩니다. |
| 백업이 Azure에 올라가지 않음 | 권한은 만든 뒤 적용되기까지 몇 분 걸릴 수 있습니다. 잠시 뒤 `backup.sh`를 다시 실행합니다. |
| AI 시험에서 401 / 404 / 429 | 401은 키, 404는 주소나 배포 이름, 429는 사용 한도를 확인합니다. |
| 예측이 나오지 않음 | 회차의 타설 시작 시각과 연결된 센서, 그 기간의 온도 데이터가 있는지 봅니다. |
| 그 밖의 오류 | `sudo docker compose -p demold_public logs --tail 200 backend`에서 원인을 찾습니다. |

`docker compose` 명령은 `~/formcast/webapp` 폴더에서 실행합니다.

## 8. 꼭 알아둘 점

- **예측은 참고 정보입니다.** 거푸집 해체는 현장양생 공시체 강도를 확인하고 현장 책임자가 결정해야 합니다.
- **겨울철 예측은 검증되지 않았습니다.** 0℃ 부근의 데이터가 없습니다.
- **설치 스크립트의 확인 범위:** CSV 넣기, 백업, 복구, AI 전환은 시험용 DB와 모의 서버로 확인했습니다. 실제 Azure에서 처음부터 끝까지 설치해 보지는 않았습니다. 정식 사용 전에 5장의 확인표를 모두 점검하세요.
- **코드 사용 범위:** 저장소에 라이선스 표시가 없으므로 사용·수정·재배포 범위는 전달 계약을 따릅니다.

### 참고한 Microsoft 안내

- [AI 모델의 도구 호출 조건](https://learn.microsoft.com/en-us/azure/foundry/openai/how-to/reasoning)
- [AI 모델 종료 일정](https://learn.microsoft.com/en-us/azure/foundry/openai/concepts/model-retirement-schedule)
- [AI 배포 방식과 데이터 처리 위치](https://learn.microsoft.com/en-us/azure/foundry/foundry-models/concepts/deployment-types)
- [Communication Services 메일 설정](https://learn.microsoft.com/en-us/azure/communication-services/quickstarts/email/send-email-smtp/smtp-authentication)
- [Azure 서버의 메일 포트 제한](https://learn.microsoft.com/en-us/azure/virtual-network/troubleshoot-outbound-smtp-connectivity)
- [Microsoft 365 메일의 ID·비밀번호 방식 종료](https://techcommunity.microsoft.com/blog/exchange/exchange-online-to-retire-basic-auth-for-client-submission-smtp-auth/4114750)

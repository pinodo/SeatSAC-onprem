# SeatSAC (싯싹) 온프레미스 — 공통 컨텍스트

> 기준 2026-12-18 · 🏠 온프레미스 폐쇄망 전환(ADR-127~138). `docs/` 6개 문서를 순서대로 합친 파일이다.
> **고칠 때는 `docs/`의 원본을 PR로 고치고 이 파일을 다시 만든다**(`docs/` → `CLAUDE.md`). 노션과 다르면 이 파일(레포)이 우선이다. EKS 시절 합본은 `docs/legacy-eks/CLAUDE.md`.

## 0. 먼저 읽을 것

**프로젝트**: 실시간 좌석 선점·무중단 배포·MSA saga·AI 챗봇을 시연하는 영화 예매 사이트를 **데스크탑 한 대 위의 폐쇄망 Kubernetes**로 옮겨 운영하는 1인 프로젝트(김종식, 2026-12-18~). 단계 P0(반입 묶음) → P1(반입 서버) → P2(VM·k8s) → P3(플랫폼) → P4(데이터·인증·LLM) → P5(앱·노출) → P6(운영 연습).

| 데모 | 증명할 것 |
| --- | --- |
| D1 무중단 배포 | booking·gateway 블루/그린 중 k6 부하에서 오류율 0%, 실패 버전 자동 롤백 |
| D2 실시간 좌석 | 같은 좌석 100명 → 성공 1명, 선점 p95 300ms 목표(4스레드라 넘으면 측정값 공개), 다른 화면 반영 1초 |
| D3 AI 비용 | 반복·유사 질문에서 LLM 호출 0(Gemini 기준선 새로 측정) |
| D4 MSA | 쿠폰 → 체크아웃 saga(모의 CARD)·보상, 서비스 정지/가동(`/ops`) |
| D5 폐쇄망 운영 | 반입 묶음만으로 재설치, worker VM 장애, MySQL 백업·복구 |

**절대 규칙**

- 비밀 값(Gemini 키·LiteLLM 키·Cloudflare 터널 토큰·Keycloak 관리자·Sealed Secrets 개인 키·kubeconfig·Ansible Vault·DB 비밀번호 평문)을 코드·문서·PR·커밋에 쓰지 않는다. 두 레포 모두 Public — Secret은 SealedSecret 암호문만
- 롯데시네마 원본·fixture·시드는 비공개 `lotte-seed`에만(반입 묶음·Gitea에도 넣지 않음). 롯데 실제 예매 API 호출 금지, 롯데 포스터 표시 금지
- 클러스터를 `kubectl apply/edit/delete`로 직접 고치지 않는다(GitOps만). 사람이 Zot에 이미지를 만들지 않는다(반입 묶음만). 망 안 VM에 인터넷을 열지 않는다 — 밖으로 나가는 연결은 Cloudflare Tunnel과 LiteLLM → Gemini 두 개뿐
- 계약(`contracts/`)을 먼저 PR로 고치고 구현한다. 필드·엔드포인트 추가만, 온프레미스에서 안 쓰는 것은 지우지 않고 플래그로 끈다
- 이름·설정·메트릭은 아래 표에 있는 것만 쓰고, 새로 만들면 표에 먼저 추가한다
- 서비스는 자기 스키마만(`DB_HOST_{SVC}` — 값은 모두 MySQL 1대), 다른 서비스 데이터는 API·메시지로. 메시지 소비는 inbox로 중복 무시, 상태 전이는 조건부 UPDATE. ops-api 정지/가동이 바꾼 replicas는 시연 뒤 되돌린다
- ai가 부르는 쓰기 API는 사용자가 확인 버튼을 누른 뒤의 `POST /seats/hold` 하나뿐(공개 API 경로, 사용자 토큰 그대로). LLM에는 질문·스키마·SQL만 보낸다(Gemini 무료 티어는 입력이 제품 개선에 쓰일 수 있음)
- 새 이미지는 AVX2 없이 돌아야 한다(i5-3470)

---


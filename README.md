# SeatSAC (싯싹) — 온프레미스 폐쇄망 에디션

> 실시간 좌석 선점 · 무중단 배포 · MSA saga · AI 챗봇을 시연하는 영화 예매 사이트.
> 원래 AWS EKS(Terraform)에서 돌던 팀 프로젝트를 **데스크탑 한 대 위의 폐쇄망 Kubernetes**로 옮기는 개인 프로젝트다.
> 원본: 팀 프로젝트 `SeatSAC` main `128e989`(2026-11-29). EKS 시절 README·문서·Terraform은 [`legacy-eks/`](legacy-eks/)·[`docs/legacy-eks/`](docs/legacy-eks/)에 보관했다.
> 배포 매니페스트: [`seatsac-onprem-gitops`](https://github.com/pinodo/seatsac-onprem-gitops).

## 무엇이 바뀌었나

| 영역 | EKS 시절 | 지금 (온프레미스) | ADR |
| --- | --- | --- | --- |
| 클러스터 | EKS + Karpenter | Kubespray(kubeadm) · KVM VM 3대 · Calico | 128·138 |
| 인프라 코드 | Terraform | Ansible (`infra/ansible/`) | 128 |
| 외부 노출 | CloudFront + ALB + WAF | 도메인 + Cloudflare(TLS·WAF·Access) + Tunnel → Envoy Gateway(Gateway API) + MetalLB | 129 |
| 인증 | Cognito | Keycloak (OIDC, `groups`·`azp`) | 130 |
| DB | RDS 6개 | MySQL StatefulSet 1개, 스키마 6개 | 131 |
| 캐시 | ElastiCache Valkey 2개 | Valkey StatefulSet 2개 | 131 |
| 메시징 | SNS + SQS | ElasticMQ(SQS 호환), 큐 직접 팬아웃 | 132 |
| 비밀 값 | Secrets Manager + ESO | Sealed Secrets | 133 |
| 이미지·배포 | ECR, main 머지 = 배포 | 망 밖 빌드 → 반입 묶음 → Zot · Gitea 미러 → ArgoCD | 134 |
| LLM | Anthropic API 직접 | ai → LiteLLM → Gemini(밖으로 나가는 연결은 이 경로와 터널 두 개뿐) | 135 |
| 결제 | 포트원 + 토스페이 | 모의 결제(CARD), `APP_PAYMENT_MOCK_OPEN` | 136 |
| 리포트 | Loki → S3 → Athena | ops-api가 Loki 직접 조회 → CSV | 137 |
| 알림 | Lambda | `notification` Deployment | 132 |

## 구성

```
[인터넷] ── Cloudflare ──(터널: 아웃바운드)───────────┐
                                                       │
[호스트 i5-3470 · 16GB · SSD 240GB · Ubuntu 24.04]    │   = 반입 서버(망 경계)
  Zot 레지스트리 · Gitea 미러 · dnsmasq · chrony · squid(허용 목록: Gemini만) · 내부 CA · NFS 백업
        │
  ── libvirt isolated 네트워크 192.168.100.0/24 (NAT 없음) ──
        │                 │                      │
     cp-1 (2C/3G)     worker-1 (2C/5G)       worker-2 (2C/5G)
                      앱 9개 + frontend · MySQL · Valkey 2 · ElasticMQ · Keycloak · LiteLLM · cloudflared · 관측
```

## 레포 구조

```
services/        gateway · catalog · booking · user · payment · coupon (Java 21 · Spring Boot 3.5)
                 ai · ops-api (Python 3.12 FastAPI) · notification (P5에서 추가)
frontend/        React(Vite) → nginx 이미지
libs/            Java 공통 모듈
contracts/       OpenAPI · 이벤트 스키마 · 계약 CI
infra/compose/   로컬 Compose
infra/ansible/   호스트·VM·Kubespray 플레이북 (P1~P2)
infra/airgap/    반입 묶음 만들기·검증·적재 (P0)
tests/k6/        부하 테스트
docs/            규약 · 계약 · 실행 계약 · 데이터 모델 · 결정 · 레포 규칙 · 런북
legacy-eks/      EKS 시절 Terraform · Lambda · 워크플로 · README (보관, 돌지 않음)
```

## 진행 단계

| 단계 | 내용 | 상태 |
| --- | --- | --- |
| 문서 | 기능명세서 v6 · API 명세서 v3.0 · `docs/` 개정 | ✅ |
| P0 | 반입 묶음(망 밖) | ⏳ |
| P1 | 반입 서버(호스트) | ⏳ |
| P2 | VM 3대 + Kubernetes (Ansible · Kubespray) | ⏳ |
| P3 | 플랫폼(ArgoCD · Envoy Gateway · MetalLB · cert-manager · Sealed Secrets · 관측) | ⏳ |
| P4 | 데이터·인증·LLM(MySQL · Valkey · ElasticMQ · Keycloak · LiteLLM) | ⏳ |
| P5 | 앱 이전 + Cloudflare Tunnel | ⏳ |
| P6 | 운영 연습(백업·복구 · VM 장애 · 재설치) | ⏳ |

런북: [`docs/runbook.md`](docs/runbook.md).

## 로컬에서 돌리기

```bash
docker compose -f infra/compose/docker-compose.yml up -d   # MySQL · Valkey 2 · ElasticMQ (Keycloak · LiteLLM은 P4에서 추가)
./gradlew :services:catalog:bootRun --args='--spring.profiles.active=local'
cd services/ai && uv sync && uv run uvicorn seatsac_ai.main:app --port 8085
cd frontend && npm ci && npm run dev
```

Gemini 키는 `infra/compose/.env`에만 두고 커밋하지 않는다.

## 문서

| 문서 | 내용 |
| --- | --- |
| [`docs/conventions.md`](docs/conventions.md) | 이름·포트·키·오류 코드·설정 이름 |
| [`docs/contracts.md`](docs/contracts.md) | API·메시지 목록 |
| [`docs/service-runtime-contract.md`](docs/service-runtime-contract.md) | 앱 ↔ 인프라 약속(자원·설정·네트워크·LiteLLM) |
| [`docs/data-model.md`](docs/data-model.md) | 스키마·상태 전이 |
| [`docs/decisions.md`](docs/decisions.md) | ADR 요약(127~138 온프레미스) |
| [`docs/repo-workflow.md`](docs/repo-workflow.md) | 브랜치·PR·CI·반입 |
| [`CLAUDE.md`](CLAUDE.md) | 위 6개 합본(`docs/` → 다시 생성) |

## 지켜야 할 것

- 두 레포는 Public이다. Gemini 키·Cloudflare 터널 토큰·Keycloak 관리자·Sealed Secrets 개인 키·kubeconfig·Ansible Vault 비밀번호는 Git에 넣지 않는다(SealedSecret 암호문만)
- 롯데시네마 원본·시드는 비공개 `lotte-seed`에만. 반입 묶음에도 넣지 않는다
- 클러스터는 GitOps로만 바꾼다

# 레포·브랜치·PR·CI 규칙

> 기준 2026-12-18 · 🏠 온프레미스 폐쇄망 전환(ADR-127~138). 1인 운영(김종식). EKS 시절 규칙(4인 승인·일정 동결·ECR·Terraform CI)은 [`legacy-eks/repo-workflow.md`](legacy-eks/repo-workflow.md).
> 🏠 **main 머지 ≠ 바로 배포**다. 망 밖에서 이미지를 만들고, 반입 묶음을 망 안으로 옮긴 뒤 ArgoCD가 Gitea 미러를 sync해야 배포된다(ADR-134).

---

## 1. 레포

| 레포 | 공개 | 내용 |
| --- | --- | --- |
| `pinodo/seatsac-onprem` (앱) | **Public** | 서비스, frontend, 계약, Ansible·반입 스크립트, 테스트, 문서. EKS 자료는 `legacy-eks/`·`docs/legacy-eks/` |
| `pinodo/seatsac-onprem-gitops` | **Public** | Kustomize 매니페스트, ArgoCD Application, SealedSecret(암호문). CI가 이미지 태그만 커밋 |
| `lotte-seed` | **항상 Private** | 수집 스크립트, 원본 스냅샷, 좌석 배치·편성 시드 SQL. 🏠 반입 묶음·Gitea에도 넣지 않는다 |
| 🏠 Gitea 미러 (망 안) | 망 안에서만 | 두 레포를 반입 묶음의 git bundle로 갱신. ArgoCD의 원본 |

```
seatsac-onprem/
├── settings.gradle.kts · gradle/ · build-logic/        빌드 설정 공통
├── libs/common-core · common-web · common-test         런타임 규약 (오류·traceId·헤더·로그·내부 클라이언트)
├── services/{gateway,catalog,booking,user,payment,coupon}/   Java, 각 Dockerfile, db/migration
├── services/ai/ · services/ops-api/                     Python(FastAPI)
├── services/notification/                               🏠 Python — 알림 큐 소비(lambdas/notification 코드 재사용, P5)
├── frontend/                                            React(Vite) → 🏠 nginx 이미지
├── contracts/{openapi,events,schemas,tools}/            계약 + 계약 CI
├── lambdas/notification/                                원래 Lambda 코드(notification 서비스가 가져다 씀)
├── infra/compose/                                       로컬 Compose (🏠 + Keycloak·LiteLLM)
├── infra/ansible/                                       🏠 호스트(반입 서버)·VM·Kubespray 플레이북
├── infra/airgap/                                        🏠 반입 묶음 만들기·검증·적재 스크립트
├── infra/scripts/                                       np-check.sh · msa-check.sh
├── tests/k6/
├── docs/   conventions · contracts · service-runtime-contract · data-model · decisions · repo-workflow · runbooks/ · legacy-eks/
├── legacy-eks/   infra/terraform · lambdas/{cognito-presignup,karpenter-sweep} · .github/workflows(AWS 전용, 돌지 않음) · MIGRATION_NOTES.md
└── .github/ workflows/ · scripts/ · CODEOWNERS · pull_request_template.md

seatsac-onprem-gitops/
├── bootstrap/            ArgoCD 설치 values · root Application(App of Apps)
├── apps/onprem/          플랫폼·데이터·서비스 Application
├── platform/             metallb · envoy-gateway · cert-manager · sealed-secrets · argo-rollouts · kube-prometheus-stack · loki · alloy · cloudflared
├── data/                 mysql(+ db-bootstrap Job·백업 CronJob) · valkey · valkey-ai · elasticmq · keycloak · litellm
├── base/{service}/       Deployment 또는 Rollout · Service(+preview) · HPA · NetworkPolicy · PodMonitor · Flyway Job · SealedSecret
├── overlays/onprem/      common(cinema-infra-endpoints) · {service}(ConfigMap · image-tag)
├── analysis/             AnalysisTemplate (booking·gateway)
├── observability/        대시보드 · PrometheusRule
└── legacy-eks/           EKS 시절 매니페스트(보관, ArgoCD가 읽지 않음)
```

## 2. 브랜치·커밋

| 항목 | 규칙 |
| --- | --- |
| 기본 브랜치 | `main` 보호(ruleset), 직접 push 금지 |
| 브랜치 이름 | `{type}/{기능ID 또는 단계ID}-{설명}`. 🏠 변환 작업은 `infra/onprem-P{n}-…`, `feat/onprem-…` |
| type | `feat` · `fix` · `refactor` · `test` · `docs` · `infra` · `ci` · `chore` |
| 예 | `infra/onprem-P1-host`, `feat/onprem-gateway-oidc`, `docs/onprem-transition` |
| 머지 | Squash merge |
| 커밋 메시지 | Conventional Commits + ID: `feat(gateway): onprem Keycloak 클레임 검증`, `infra(ansible): P2 Kubespray 오프라인 인벤토리` |
| 🏠 릴리스 태그 | `onprem-v{n}` — 반입 묶음을 만든 main 커밋에. 묶음 이름 `bundle-{날짜}-{sha7}` |
| 🏠 동결 | 일정 동결 없음. 시연·측정 중에는 반입·sync하지 않는다 |

## 3. PR

| 항목 | 규칙 |
| --- | --- |
| 🏠 승인 | **0명**(1인) + 필수 검사 통과(ruleset) |
| 필수 검사 | `java`·`gitleaks`·`image`·`frontend`·`python`(pr-check), `lint (OpenAPI · JSON Schema · 예시)`·`하위 호환 (base 대비)`(contract-check) — 바뀐 것이 없으면 건너뜀 = 성공(그대로) |
| 크기 | 400줄 이하 권장(문서 이동·생성 코드 제외) |
| 템플릿 | 변경 요약 · 단계/기능 ID · 테스트 방법 · 계약 변경 여부 · DB 마이그레이션 단계 · 🏠 배포 영향(설정·SealedSecret·gitops·**반입 묶음에 새 이미지·차트가 필요한지**) |
| 계약 깨는 변경 | 라벨 `contract-break-ok` + PR 본문에 이유 |

문서: `docs/` 6개를 고치면 `python3 docs/tools/build_claude_md.py`로 `CLAUDE.md`를 다시 만들어 같은 PR에 넣는다.

리뷰 체크리스트(혼자서도 PR 본문에 확인): DB는 확장 → 전환 → 정리 · 계약은 추가만 · 소비자는 모르는 필드 무시 · booking 만료·릴레이는 preview 파드도 돈다 · 설정 이름이 런타임 계약 3장과 같은지 · 🏠 새 이미지가 AVX2 없이 도는지.

## 4. 🏠 CI/CD 워크플로 (모두 망 밖 GitHub Actions)

| 워크플로 | 트리거 | 하는 일 |
| --- | --- | --- |
| `pr-check` | PR | 그대로: `java`(Testcontainers MySQL·Valkey·ElasticMQ) · `gitleaks` · `image`(바뀐 서비스만 빌드·비루트·Trivy) · `frontend` · `python` · `lambda`(notification 단위 테스트) |
| `contract-check` | PR | 그대로 |
| `pr-labeler` | PR | 그대로 |
| 🏠 `build-images` (P0에서 추가) | main 머지(`services/**`·`frontend/**`) + 수동 | 바뀐 서비스만 x86 이미지 → Trivy(CRITICAL·수정 가능이면 실패) → `docker save` tar를 Actions 산출물로(보존 7일) → gitops `overlays/onprem/{svc}/image-tag` `newTag` 커밋. 레지스트리 push 없음. booking·gateway가 같이 바뀌면 booking만(블루/그린 동시 금지) |
| 🏠 `airgap-bundle` (P0에서 추가) | 수동 | 이미지 tar·Helm 차트·플랫폼 이미지 목록·Kubespray 오프라인 파일 목록·두 레포 git bundle을 묶어 `bundle-*.tar` + `SHA256SUMS` 산출물로. 실제 내려받기가 큰 것(apt 미러·Kubespray 바이너리)은 맥북·호스트에서 `infra/airgap/fetch.sh`로 |
| ~~`build-push`·`frontend-deploy`·`infra-plan`·`cluster-schedule`~~ | — | 삭제 → `legacy-eks/.github/workflows/`(GitHub이 읽지 않는 위치라 돌지 않는다) |

- 반입 순서: 산출물 내려받기(맥북) → 호스트로 복사 → `infra/airgap/load.sh`(Zot 적재·Gitea 미러 갱신·체크섬 확인) → ArgoCD sync
- 롤백 = gitops에서 태그 커밋을 revert → 미러 갱신 → sync. 이전 이미지는 Zot에 남아 있다(정리는 최근 10개 유지)
- 공통 모듈(`libs/`·`build-logic/`)만 바뀐 머지는 이미지를 만들지 않는다

## 5. 지켜야 할 것

| 규칙 | 이유 |
| --- | --- |
| 🏠 비밀 값을 Git·문서·PR에 쓰지 않는다: **Gemini API 키 · LiteLLM 마스터·가상 키 · Cloudflare 터널 토큰 · Keycloak 관리자 비밀번호 · Sealed Secrets 개인 키 · kubeconfig · Ansible Vault 비밀번호 · DB 비밀번호 평문** | 두 레포 모두 Public. gitleaks가 막는다. SealedSecret 암호문은 올려도 된다 |
| 롯데 원본·fixture·시드는 `lotte-seed`에만 | 준수 조건(공개 금지) |
| 롯데 실제 예매 API 호출 금지, 롯데 포스터 이미지 표시 금지 | 준수 조건 |
| 🏠 클러스터를 `kubectl apply/edit/delete`로 직접 고치지 않는다(GitOps만). 예외: ops-api 정지/가동(시연 뒤 되돌림), 긴급 시 해당 앱 auto-sync 끄고 작업 → Git 반영 | GitOps |
| 🏠 사람이 Zot에 이미지를 직접 만들지 않는다 — 반입 묶음의 이미지만 적재 | 무엇이 돌고 있는지 Git·CI 산출물로 추적 |
| 🏠 망 안 VM에 인터넷을 열지 않는다(squid 허용 목록에 Gemini만). 필요한 것은 반입 묶음으로 | 폐쇄망 원칙(F-61) |
| 🏠 내부 주소(`*.seatsac.internal`, `192.168.100.0/24`)는 공개 레포에 써도 된다. 집 공인 IP·도메인 계정 정보·Cloudflare 계정 ID는 쓰지 않는다 | Public 레포 |
| 작업·진척은 노션만 | 그대로 |
| `.gitleaksignore`는 값이 실제 비밀이 아닐 때만, 현재 레포 커밋 기준 fingerprint로 | 원본 팀 커밋 해시는 이 레포에 없다 |

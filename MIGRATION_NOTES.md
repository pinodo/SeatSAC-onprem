# SeatSAC-impl 이전 메모

원본: `sesac-mzc-final-2/SeatSAC` main `128e989` (+ `SeatSAC-gitops` main `3488384`). 이 폴더는 그 복사본을 1인 개발용으로 고친 것이다. 원본은 수정하지 않았다.

## 이미 고친 것
| 파일 | 내용 |
| --- | --- |
| `.github/CODEOWNERS` | 삭제 (docs·README·CI 문구 정리) |
| `infra/terraform/global/global.tfvars` | `github_owner=pinodo`, `github_repo=SeatSAC-impl`, ID 비움(개인 계정 OIDC sub), 팀 IAM 사용자·CloudFront ID 비움 → **TODO 채우기** |
| `infra/terraform/envs/staging-k8s/variables.tf` | `gitops_repo_url` → `pinodo/SeatSAC-gitops-impl` |
| `.github/workflows/build-push.yml` | gitops 저장소 기본값 → `SeatSAC-gitops-impl` (Variable `GITOPS_REPO_NAME`로 덮어쓸 수 있음) |
| `.github/ISSUE_TEMPLATE/config.yml` | 링크 → `pinodo/SeatSAC-impl` |
| `.trivyignore` | CVE 3건 만료일 `2026-11-30` → `2027-01-31` (이미 만료돼 Java 이미지 빌드가 실패했다) |
| `infra/terraform/envs/staging/staging-lite.tfvars` | **신규**. 비용 절감 + 새 계정 첫 apply 값. `-var-file=staging.tfvars -var-file=staging-lite.tfvars` |

## 직접 해야 하는 것 (런북 `docs/runbooks/rebuild-new-account.md` 2·3장)
1. GitHub: ruleset 필수 검사만 두고 승인 0명. Secrets `AWS_ECR_PUSH_ROLE_ARN`·`AWS_TERRAFORM_PLAN_ROLE_ARN`·`AWS_FRONTEND_DEPLOY_ROLE_ARN`·`AWS_CLUSTER_SCHEDULE_ROLE_ARN`·`EKS_PUBLIC_ACCESS_CIDRS`·`GITOPS_APP_PRIVATE_KEY`, Variables `GITOPS_APP_ID`·`FRONTEND_BUCKET`·`CLOUDFRONT_DISTRIBUTION_ID`·`VITE_COGNITO_*`·`AI_/COUPON_/OPS_BUILD_PUSH_ENABLED=true`.
2. GitHub App(`seatsac-build-push` 같은 것)을 pinodo 계정에 새로 만들고 `SeatSAC-gitops-impl`에 Contents 읽기/쓰기로 설치.
3. 새 계정: bootstrap → `backend.hcl` → `global.tfvars`의 IAM 사용자 이름 → global → staging → staging-k8s(플래그는 하나씩) 순서.
4. `.gitleaksignore`는 원본 커밋 해시 기준이다. 이력을 새로 만들면 해시가 달라져 오탐 예외가 안 먹는다 → 첫 push 뒤 gitleaks 결과를 보고 다시 만든다.
5. 비밀(Anthropic 키·포트원)은 `TF_VAR_*`로만. 커밋 금지.

## 아직 안 한 것 (노션 「SeatSAC-AI 서비스 보강」 7.x 코드)
이 압축 파일은 **환경 이전만** 끝낸 상태다. replica 소비자(7.1.3), RAG(7.2.1), 워크플로(7.2.3) 등 AI 기능 구현은 포함하지 않았다.

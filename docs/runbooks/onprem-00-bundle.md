# onprem-00 반입 묶음 (P0, 망 밖)

> 목적: 인터넷이 없는 VM에 필요한 모든 것을 한 묶음으로 만든다. 맥북(또는 인터넷이 되는 호스트 상태)에서 실행한다. 결과물: `bundle-{날짜}-{sha7}.tar` + `SHA256SUMS`.

## 0. 준비
- 맥북: Docker(또는 colima), `skopeo`, `helm`, `git`, Python 3.12
- 레포 두 개 최신 main, `infra/airgap/images.txt`(플랫폼·데이터 이미지 목록, 버전 고정)

## 1. 묶음에 들어가는 것
| 구분 | 내용 | 만드는 곳 |
| --- | --- | --- |
| 앱 이미지 | 서비스 9개 + frontend, `docker save` tar | CI `build-images` 산출물 |
| 플랫폼·데이터 이미지 | ArgoCD·Argo Rollouts·Envoy Gateway·MetalLB·cert-manager·Sealed Secrets·Prometheus 스택·Loki·Alloy·cloudflared·MySQL·Valkey 2·ElasticMQ·Keycloak·LiteLLM·Flyway | `infra/airgap/fetch.sh images` (skopeo copy → oci 디렉터리) |
| Helm 차트 | 위 플랫폼 차트 `.tgz` | `fetch.sh charts` |
| Kubespray | 오프라인 파일 목록(`contrib/offline/generate_list.sh`)의 바이너리·이미지 | `fetch.sh kubespray` |
| OS 패키지 | Ubuntu 24.04 apt 부분 미러(containerd 의존·nfs·chrony 등) | `fetch.sh apt` |
| git | 두 레포 `git bundle` | `fetch.sh git` |

## 2. 확인
1. `infra/airgap/verify.sh bundle-*.tar` — 체크섬·목록 대조
2. **AVX2 없는 CPU 확인**: 호스트(i5-3470)에서 앱·Valkey bundle·LiteLLM·Keycloak 이미지를 한 번씩 띄워 본다(`Illegal instruction`이면 버전을 바꾼다)
3. 크기 기록(SSD 240GB — 묶음 + Zot + VM 디스크 합이 80%를 넘지 않게)

> P0에서 `infra/airgap/` 스크립트를 만든다. 이 문서는 그 체크리스트다.

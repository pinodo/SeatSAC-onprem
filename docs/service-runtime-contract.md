# 서비스 실행 계약 (앱 ↔ 인프라)

> 기준 2026-12-18 · 🏠 온프레미스 폐쇄망(ADR-127~138). 서비스 코드와 인프라(Ansible·gitops·CI)가 **맞닿는 모든 약속**. 이름 규칙은 `docs/conventions.md`, API는 `contracts/`.
> EKS 시절 원본(노드 그룹·Karpenter·RDS 6·Pod Identity·NAT·Multi-AZ)은 [`legacy-eks/service-runtime-contract.md`](legacy-eks/service-runtime-contract.md).
> 🏠 범위: 데스크탑 1대(i5-3470 4스레드·16GB·SSD 240GB, Ubuntu 24.04) 위 KVM VM 3대 — `cp-1`(2vCPU·3GB, control plane 전용) · `worker-1`·`worker-2`(각 2vCPU·5GB). 호스트는 반입 서버(3GB 남김). Kubespray(kubeadm)·Calico. AZ 대신 노드 2대에 나눠 둔다.

---

## 1. 모든 서비스 공통

| 항목 | 앱이 할 일 | 인프라가 할 일 |
| --- | --- | --- |
| 포트 | 8080 하나 (앱·actuator 같은 포트) | Service `{svc}:8080`, 포트 이름 `http` |
| 헬스 | `management.endpoint.health.probes.enabled=true`. readiness 그룹 = `readinessState,db`(gateway는 `readinessState`만). liveness에 외부 의존 넣지 않음 | 프로브(2장) |
| 메트릭 | `micrometer-registry-prometheus`, `/actuator/prometheus`, 공통 태그 `application={svc}`, `http.server.requests` 히스토그램 | PodMonitor `{svc}`(15초, `rollouts-pod-template-hash` 라벨 붙임) |
| 종료 | `server.shutdown=graceful`, `timeout-per-shutdown-phase=20s`. booking은 SIGTERM 때 SSE 정상 종료 | `preStop: sleep 5`, `terminationGracePeriodSeconds: 35` |
| 🏠 로그 | stdout JSON 한 줄. 파일 로그 금지 | Alloy → Loki(🏠 **파일시스템 PVC**, local-path, 보존 7일). Grafana Explore `{namespace="cinema-onprem"} \| json \| traceId="…"` |
| 공통 코드 | `libs/common-*` 의존 | `libs/**` 변경 시 `pr-check`가 Java 서비스 전부 테스트 |
| 🏠 시간 | JDBC URL `connectionTimeZone=UTC`, `Clock.systemUTC()` | MySQL `default-time-zone=+00:00`, 노드는 호스트 chrony(NTP)에 맞춤 |
| 설정 주입 | 3장 이름만 읽는다. 기본값은 `application-local.yml`에만 | `envFrom`: ConfigMap `cinema-infra-endpoints` + `{svc}-config` + Secret `{svc}-secrets` |
| 🏠 이미지 | `bootJar` → `build/libs/app.jar`, Dockerfile은 4장 | **망 밖** CI `build-images`가 빌드·Trivy → `docker save` tar → 반입 → Zot `registry.seatsac.internal/cinema/{svc}:{sha7}`. gitops에는 태그만 |
| 비루트 | 쓰기 경로 `/tmp`만 | `runAsNonRoot`, `readOnlyRootFilesystem` + `/tmp` emptyDir |
| 🏠 CPU 명령어 | 이미지는 **AVX2 없이** 돌아야 한다(Ivy Bridge). Java·Python 서비스는 해당 없음, fastembed(onnxruntime)·Valkey bundle은 반입 전 호스트에서 기동 확인 | P0 반입 묶음 확인 항목 |

## 2. 🏠 서비스별 배포 방식·자원

worker 2대 합 10GB(시스템·kubelet 예약 빼면 약 8.5GB 할당 가능) 안에 들어가게 다시 잡았다. **값은 Compose 측정 뒤 확정**(P5) — 아래는 시작 값이다.

| 서비스 | 배포 | replicas | requests cpu / mem | limits mem | 데이터 |
| --- | --- | --- | --- | --- | --- |
| gateway | **블루/그린** (Rollout) | 2 (HPA 끔, 블루/그린 전환 순간 4) | 150m / 384Mi | 640Mi | — |
| booking | **블루/그린** (Rollout) | 2 (HPA 2~3, CPU 70%) | 200m / 384Mi | 640Mi | MySQL `booking_db` · Valkey |
| catalog | 롤링 (maxUnavailable 0, maxSurge 1) | 2 (HPA 2~3) | 100m / 384Mi | 640Mi | `catalog_db` · Valkey |
| coupon | 롤링 | 2 | 100m / 384Mi | 640Mi | `coupon_db` · Valkey |
| user | 롤링 | 1 | 100m / 320Mi | 512Mi | `user_db` |
| payment | 롤링 | 1 | 100m / 320Mi | 512Mi | `payment_db` |
| ai | 롤링 | 1 | 200m / 768Mi (임베딩 모델 포함) | 1.2Gi | ai Valkey · `ai_db` |
| ops-api | 롤링 | 1 | 50m / 192Mi | 320Mi | — |
| notification | 롤링 | 1 | 20m / 96Mi | 192Mi | — |
| frontend | 롤링 (nginx) | 1 | 20m / 32Mi | 64Mi | — |

| 데이터·플랫폼 (`cinema-data`) | 시작 값 (requests mem) | 저장 |
| --- | --- | --- |
| MySQL 8.4 | 1Gi (`innodb_buffer_pool_size=512M`) | PVC 20GB (local-path, 노드 고정) |
| Valkey(일반) · Valkey bundle(ai) | 128Mi · 384Mi | AOF 끔(재시작 시 비움 — 선점·캐시는 휘발 허용, 4장 `seat-seq` 규칙) |
| ElasticMQ | 192Mi | 메모리(재시작 시 큐 비움 — 아웃박스가 다시 보낸다) |
| Keycloak | 512Mi | 자체 DB = MySQL 스키마 `keycloak`(계정 `keycloak`) |
| LiteLLM | 256Mi (limits 512Mi) | 상태 없음(가상 키는 설정 파일, 11장) |

- JVM `-XX:MaxRAMPercentage=75`. limits cpu는 두지 않는다
- 🏠 **topologySpread**: replicas 2인 서비스는 `topology.kubernetes.io/zone`(= 노드 이름, Ansible이 붙임)으로 나눈다, `whenUnsatisfiable: ScheduleAnyway`. worker 1대를 끄면 남은 1대에서 돌아야 하므로 HPA 최대·블루/그린 순간 파드 수를 1대 용량으로 확인(런북 onprem-06)
- 🏠 Karpenter·`ng-ai`·노드 가동 스케줄 없음. ai는 전용 노드 없이 worker에 뜬다. 부하·전환 테스트 중 ai를 멈출 때는 ops-api 「정지」(replicas 0)
- 두 서비스 동시 블루/그린 금지(그대로). 프로브: `startupProbe` 5초 × 30회(🏠 CPU가 느려 Java 기동이 길면 × 48), `readinessProbe` 5초 / 실패 3, `livenessProbe` 10초 / 실패 3
- 블루/그린: active `{svc}`, preview `{svc}-preview`, `prePromotionAnalysis` 통과 후 전환, `previewReplicaCount: 1`, `scaleDownDelaySeconds: 60`. 🏠 gateway의 ALB 대상 그룹 확인은 없다 — Envoy Gateway가 Service 엔드포인트를 바로 본다
- booking 만료 스캔·아웃박스 릴레이는 preview 파드에서도 돈다 → 조건부 UPDATE로 한 번만
- 🏠 MySQL 연결 수: Hikari 풀 booking 10·나머지 5. 최대 booking 3 × 10 + 블루/그린 순간 + 나머지 ≈ 80 < `max_connections` 200

## 3. 설정·Secret (서비스가 읽는 이름)

### 🏠 ConfigMap `cinema-infra-endpoints` (gitops `overlays/onprem/common`, 평문)

클러스터 안 주소라 공개 레포에 두어도 된다. 키 이름은 EKS와 같게 유지해 `{svc}-config`의 `${키}`를 바꾸지 않는다.

| 키 | 값 | 쓰는 곳 |
| --- | --- | --- |
| `DB_HOST_{BOOKING,PAYMENT,USER,CATALOG,COUPON,AI}` | 모두 `mysql.cinema-data` | 각 서비스 `SPRING_DATASOURCE_URL`·Flyway Job |
| `VALKEY_HOST` · `AI_VALKEY_HOST` | `valkey.cinema-data` · `valkey-ai.cinema-data` | `SPRING_DATA_REDIS_HOST` · ai |
| `SQS_ENDPOINT` (새 키) | `http://elasticmq.cinema-data:9324` | 메시징 쓰는 서비스 `APP_MESSAGING_ENDPOINT`·`spring.cloud.aws.sqs.endpoint` |
| `SQS_{COUPON,PAYMENT}_COMMANDS_URL` · `SQS_BOOKING_REPLIES_URL` · `SQS_{USER_BOOKING,AI_CATALOG}_EVENTS_URL` · `SQS_NOTIFICATION_URL` | `http://elasticmq.cinema-data:9324/queue/cinema-onprem-{이름}` | `APP_MESSAGING_*` |
| ~~`SNS_{BOOKING,CATALOG}_EVENTS_ARN`~~ | 삭제 — 팬아웃은 큐 직접 발송(conventions 5장). 발행 설정 `APP_MESSAGING_EVENTS_QUEUE_URLS`(쉼표 목록) | booking·catalog |
| `OIDC_ISSUER_URI` · `OIDC_CLIENT_ID` · `OIDC_JWKS_URI` | `https://auth.{도메인}/realms/seatsac` · `seatsac-web` · `http://keycloak.cinema-data:8080/realms/seatsac/protocol/openid-connect/certs` | gateway·ops-api `APP_OIDC_*` |
| `PUBLIC_API_BASE_URL` | `http://gateway.cinema-onprem:8080/api` | ai |
| `PROMETHEUS_URL` · `LOKI_URL` | `http://kube-prometheus-stack-prometheus.monitoring:9090` · `http://loki.monitoring:3100` | ops-api |
| ~~`REPORTS_BUCKET`·`ATHENA_WORKGROUP`·`COGNITO_*`·`PORTONE_*`~~ | 삭제 | — |

### 공통 (ConfigMap `{svc}-config`)

| 키 | 값 |
| --- | --- |
| `SPRING_PROFILES_ACTIVE` | 🏠 `onprem` |
| `SPRING_DATASOURCE_URL` | 🏠 `jdbc:mysql://${DB_HOST_{SVC}}:3306/{svc}_db?connectionTimeZone=UTC&sslMode=REQUIRED` (MySQL 자동 생성 인증서로 암호화만. 검증까지는 여유 시 cert-manager 내부 CA) |
| `SPRING_DATASOURCE_USERNAME` | `{svc}_app` |
| `SPRING_DATASOURCE_HIKARI_MAXIMUM_POOL_SIZE` | `5` (booking `10`) |
| `SPRING_FLYWAY_ENABLED` | `false` (Flyway 훅 Job) |
| `SPRING_DATA_REDIS_HOST` / `_PORT` / `_SSL_ENABLED` | `${VALKEY_HOST}` / `6379` / 🏠 `false` |
| 🏠 `AWS_REGION` · `AWS_ACCESS_KEY_ID` · `AWS_SECRET_ACCESS_KEY` | `ap-northeast-2` · `x` · `x` (ElasticMQ 더미 — 메시징 쓰는 서비스만) |

### 서비스별 (🏠 바뀐 것만 — 나머지 키·기본값은 legacy 3장 그대로)

| 서비스 | ConfigMap | Secret `{svc}-secrets` |
| --- | --- | --- |
| gateway | 🏠 `APP_OIDC_ISSUER_URI=${OIDC_ISSUER_URI}`·`APP_OIDC_CLIENT_ID=${OIDC_CLIENT_ID}`·`APP_OIDC_JWKS_URI=${OIDC_JWKS_URI}`(검증: `iss`·`azp`·`typ=Bearer`·`exp`, 등급은 `groups`), `APP_PORTONE_WEBHOOK_ROUTE_ENABLED=false`, `APP_AI_ENABLED`, `APP_GATEWAY_MAX_BODY_SIZE=64KB` | 없음 |
| booking | `APP_CHECKOUT_SAGA_ENABLED=true`, 🏠 `APP_PAYMENT_MOCK_OPEN=true`(화면 체크아웃 CARD를 키 없이), 🏠 `APP_MESSAGING_EVENTS_QUEUE_URLS=${SQS_NOTIFICATION_URL},${SQS_USER_BOOKING_EVENTS_URL}`, `APP_OUTBOX_RELAY_ENABLED=true` | `SPRING_DATASOURCE_PASSWORD`, `APP_PAYMENT_MOCK_KEY` |
| catalog | 🏠 `APP_MESSAGING_EVENTS_QUEUE_URLS=${SQS_AI_CATALOG_EVENTS_URL}`(로컬 모드와 같은 큐 직접 발송), `APP_OUTBOX_RELAY_ENABLED=true` | `SPRING_DATASOURCE_PASSWORD` |
| payment | 🏠 `APP_PORTONE_ENABLED=false`, 모의 결제 `APP_PAYMENT_MOCK_DELAY_CARD=9999` 그대로 | `SPRING_DATASOURCE_PASSWORD` (포트원 키 없음) |
| user | 🏠 `APP_PROFILE_SOURCE=claims`(토큰 `email`·`name` — Cognito `GetUser` 대신), `APP_BOOKING_HISTORY_MODE=local`, `APP_MESSAGING_CONSUMER_ENABLED=true` | `SPRING_DATASOURCE_PASSWORD` |
| coupon | `APP_MESSAGING_CONSUMER_ENABLED=true`·`APP_OUTBOX_RELAY_ENABLED=true` | `SPRING_DATASOURCE_PASSWORD` |
| ai | 9장 | `APP_AI_LLM_API_KEY`, DB 비밀번호 2개 |
| ops-api | 10장 | 없음 |
| notification | 12장 | 없음 |
| frontend | 빌드 때 `VITE_*`(conventions 8장). 런타임 설정 없음 | 없음 |

- 서비스 간 타임아웃 기본 연결 1초·응답 3초(그대로)
- 🏠 Secret은 **SealedSecret**(ADR-133): `kubeseal`로 암호화한 매니페스트만 gitops에. sync 순서 SealedSecret(wave -3) → ConfigMap(-2) → Flyway Job(-1) → 앱(0). 값을 바꾸면 env로 읽는 앱은 재시작
- 🏠 로컬(`local`): Compose MySQL·Valkey 2·ElasticMQ·Keycloak·LiteLLM, 계정 비밀번호 `local`. 로그인도 로컬 Keycloak(`http://localhost:8180/realms/seatsac`)

## 4. 이미지·DB 마이그레이션

```dockerfile
# services/{svc}/Dockerfile — 모든 Java 서비스 공통
FROM eclipse-temurin:21-jre
RUN useradd -r -u 10001 -d /app -s /usr/sbin/nologin app
WORKDIR /app
COPY build/libs/app.jar app.jar
# Flyway Job이 복사해 감 (gateway는 이 줄 없음). Dockerfile은 줄 끝 주석이 없다 — 주석은 따로 한 줄
COPY src/main/resources/db/migration /app/db/migration
USER 10001
EXPOSE 8080
ENV JAVA_TOOL_OPTIONS="-XX:MaxRAMPercentage=75 -Djava.security.egd=file:/dev/./urandom"
ENTRYPOINT ["java", "-jar", "app.jar"]
```

| 항목 | 규칙 |
| --- | --- |
| 마이그레이션 실행 | ArgoCD 훅 Job `{svc}-flyway`(**Sync 단계 wave -1**: SealedSecret wave -3 → ConfigMap `{svc}-config` wave -2 → Job → Deployment/Rollout wave 0, 실패하면 sync 중단): initContainer(같은 앱 이미지)가 `/app/db/migration`을 emptyDir로 복사 → `flyway/flyway:11.7.2`(🏠 Zot에 반입한 이미지)가 `{svc}_migrator`로 `migrate`. 🏠 URL `jdbc:mysql://$(DB_HOST_{SVC}):3306/{svc}_db?useSsl=true&trustServerCertificate=true`(MariaDB Connector/J 2.7 — MySQL 자동 생성 인증서라 검증은 하지 않고 암호화만, 내부 CA 발급은 여유 시), 계정은 `{svc}-migrator-secrets` |
| 파일 위치 | `services/{svc}/src/main/resources/db/migration/V{yyyyMMddHHmm}__{설명}.sql` |
| 호환 | 블루/그린·롤링 중 두 버전이 같은 DB를 쓴다 → 확장 → 전환 → 정리. 컬럼 삭제·이름 변경은 다음 배포 |
| 실패 | Job 실패 = sync 실패 → 새 버전이 뜨지 않는다. 고친 마이그레이션은 새 V 번호로(이미 적용된 파일 수정 금지) |
| 🏠 시드 | 롯데 배치·편성은 `lotte-seed`의 SQL을 `catalog_migrator`로 1회 적재. **반입 묶음·Gitea에 넣지 않고** 비공개 경로(USB 등)로 옮긴다(런북 onprem-04). Flyway에 넣지 않음. 편성 기간이 끝난 날짜는 catalog가 앞선 날 편성을 복사해 이어 붙인다 |
| 🏠 반입 | 이미지는 망 밖에서 빌드해 tar로 반입(`infra/airgap/`). 노드는 Zot만 본다(containerd `registry.mirrors`로 `docker.io`·`quay.io`·`ghcr.io`·`registry.k8s.io`도 Zot으로) |

## 5. 필수 메트릭 (대시보드·자동 롤백이 이 이름에 의존)

| 메트릭 | 타입 | 라벨 값 | 서비스 | 쓰는 곳 |
| --- | --- | --- | --- | --- |
| `http_server_requests_seconds_*` (Spring 기본) | histogram | `status`, `uri`, `method` | 전체 (ai는 같은 이름으로 직접 낸다) | 5xx 비율·p95, 블루/그린 분석 |
| `booking_seat_hold_total` | counter | `result`=`success`·`conflict`·`active_hold`·`error` | booking | 신호등·동시성 데모. `success`는 PENDING 커밋(발행 전), `conflict`=409 `SEAT_UNAVAILABLE`, `active_hold`=409 `ACTIVE_HOLD_EXISTS`, `error`=5xx(Catalog 503·Valkey·RDS). **4xx 거절(검증·시작된 회차·없는 회차)은 세지 않는다** → 신호등 분모 = 네 라벨 합 |
| `booking_sse_connections` | gauge | — | booking | SSE 재연결 확인 (블루/그린 전환·노드 재기동 때 0으로 떨어졌다 다시 오르는 게 정상) |
| `booking_payment_call_total` | counter | `result`=`approved`·`declined`·`timeout`·`error` | booking | **자동 롤백**(`declined`는 실패율에서 제외). TOSSPAY(ADR-112): 준비(`prepare`)는 세지 않는다(돈이 안 움직임). 완료 확인(`verify`)은 APPROVED → `approved`, FAILED·CANCELED → `declined`, **결제창 미완료(PROCESSING)는 세지 않는다**(사용자가 늦게 닫은 것을 장애로 보지 않게), 응답 없음 → `timeout`, 4xx → `error`(409 `NOT_VERIFIABLE`은 호출자 실수라 세지 않음) |
| `booking_hold_expiry_lag_seconds` | histogram | — | booking | 만료 반영 2초 목표. 노드 0대 구간(ADR-34) 뒤 첫 스윕은 밀린 만큼(수 시간) 큰 값이 한 번 찍히는 게 정상 → 경보는 파드 기동 후 10분 제외(3.1.7) |
| `booking_notification_publish_total` | counter | `result`=`sent`·`retry`·`failed`, `destination`=`NOTIFICATION`·`PAYMENT_COMMANDS`·`BOOKING_EVENTS`(11/24 — 아웃박스 행의 보낼 곳. `BOOKING_EVENTS`는 6.2.4 SNS, `COUPON_COMMANDS`는 coupon `sqs` 어댑터 때 추가) | booking (릴레이) | 알림 경보 🏠 큐 두 개(알림·user)로 직접 보내 건수가 2배 |
| `booking_outbox_pending` | gauge | — | booking | 릴레이 밀림 |
| `catalog_cache_requests_total` | counter | `result`=`hit`·`miss` | catalog | 캐시 적중률 |
| `catalog_seat_counts_fallback_total` | counter | — | catalog | 300ms 초과 대체 횟수 |
| `payment_request_total` | counter | `result`=`approved`·`declined`·`processing`·`canceled` | payment | 결제 결과 분포(OPS-05) — MOCK은 생성 때 판정, TOSSPAY는 준비 때 `processing`·verify 확정 때 `approved`·`declined`·`canceled`. 자동 롤백은 booking 쪽 `booking_payment_call_total`을 쓴다 |
| `payment_cancel_total` | counter | `reason`=취소 요청 `reason`(계약 `payment.internal.openapi.yaml` enum 값만) | payment | 환불 사유별 건수(OPS-05) |
| `payment_pg_call_total` | counter | `result`=`ok`·`error`·`timeout`, `op`=`get`·`cancel` | payment | 포트원 호출 결과(ADR-112). 웹훅 수신은 `http_server_requests`(`uri=/webhooks/portone`)로 본다 — 🏠 포트원 끔: 0으로 남는 것이 정상 |
| `payment_refund_unresolved_total` | counter | — | payment | 환불 미완료(FAILED + pgTransactionId + canceledAt null) 행이 결제 생성 뒤 15분이 지나도 끝나지 않았으면 **스윕(1분)마다 1씩** 센다 — 건수가 아니라 「남아 있는 행 × 분」이다. 경보는 `increase(...[5m]) > 0`, 0이 아니면 포트원 콘솔과 대조(사람) — 🏠 포트원 끔: 0으로 남는 것이 정상 |
| `ai_chat_total` | counter | `path`=`cache_exact`·`cache_semantic`·`preset`·`nl2sql`·`my_bookings`·`rejected`·`out_of_scope`·`clarify`·`hold_confirm`·`hold_result`·`hold_guide`·`rag`(6.4.7, 플래그가 켜져 있을 때만), `result`=`ok`·`error` | ai | 경로별 처리 수 — **토큰 절감 데모의 분모**. `clarify`(되묻기)는 LLM을 부르지만 답이 없는 경로다. `hold_*`(채팅으로 좌석 잡기)는 **기본 켜짐, 끄려면 `APP_AI_SEAT_HOLD_ENABLED=false`(3.4.19)** — 플래그가 켜져 있을 때만 0으로 등록되고, 조회 답이 아니므로 **토큰 절감 계산의 분모·분자에서 `hold_*`를 제외**한다(`path!~"hold_.*"`). `preset`에는 LLM이 프리셋을 고른 답과 **문맥 이어받기 답 중 캐시가 비어 내부 틀을 직접 실행한 것(LLM 0회·토큰 0, 3.4.22)**이 함께 들어간다 — 이어받기 건수는 로그 `context carried`로 구분한다 |
| `ai_tokens_total` | counter | `kind`=`input`·`output`·`cache_read`·`cache_write`, `path` | ai | 토큰 사용량. 절감 그래프는 `input+output`(우리 캐시 효과), 프롬프트 캐싱은 `cache_read`로 **따로** 표시 |
| `ai_cache_learned_total` | counter | `result`=`stored`·`known`·`dropped`·`skipped`·`full`·`error` | ai | 스스로 배우기: LLM이 프리셋을 골라 답한 말투를 장부(`ai:learned:v2`)에 적은 결과. `stored`=새로 배움, `known`=이미 같은 답으로 있음, `dropped`=같은 말투에 다른 답이 나와 지움, `skipped`=조건 밖(프리셋 `phrasings`에 있는 말투·SQL이 프리셋 SQL과 다름·날짜 말 없이 오늘로 굳은 SQL·값으로 뽑지 못한 날짜 말이 남은 질문·60자 초과), `full`=200줄 참, `error`=Valkey 실패 |
| `ai_cache_requests_total` | counter | `layer`=`exact`·`semantic`, `result`=`hit`·`miss` | ai | 캐시 적중률. 질문으로 캐시를 조회한 경우만 센다 — 문맥 이어받기(3.4.22)가 내부 틀 항목을 꺼낸 답은 `ai_chat_total{path="cache_exact"}`에는 잡히지만 여기에는 세지 않는다(그래서 `cache_exact` 합계가 `exact` `hit`보다 클 수 있다) |
| `ai_llm_call_seconds` | histogram | `result`=`ok`·`timeout`·`overloaded`·`rate_limited`·`error` | ai | LLM 지연·장애 |
| `ai_sql_exec_seconds` · `ai_rejected_total` | histogram · counter | — · `reason`(SQL 검증 거부 사유) | ai | SQLite 실행 시간 · 검증기 동작 |
| `ai_snapshot_age_seconds` · `ai_quota_rejected_total` | gauge · counter | `scope`=`today`·`other` · `window`=`minute`·`day` | ai | 스냅샷 신선도(오늘 1분·나머지 10분) · 한도 초과 |
| `ai_unmet_demand_total` | counter | `category`=`action_request`·`site_feature`·`recommendation`(조건 없는 영화 추천 요청, 3.4.25)·`unrelated`·`unknown` | ai | 범위 밖(OUT_OF_SCOPE)으로 끝난 요청의 분류별 수 — 다음 개발 후보의 근거. 욕설·인사·잡담(`chitchat`)은 수요가 아니라 세지 않는다. `unknown`은 `out_of_scope` 도구의 `category`가 정해진 값이 아닌 경우(도구 없이 끝난 폴백은 세지 않는다). 로그는 9장 |
| `ai_rag_search_total` | counter | `result`=`hit`·`miss` | ai | 이용 안내 검색 결과(6.4.7). `miss`는 하한을 넘는 조각이 없어 `OUT_OF_SCOPE`로 끝난 경우 — 안내 문서를 더 쓸 근거 |
| `booking_checkout_total` · `booking_checkout_seconds` · `booking_checkout_compensation_total` | counter · histogram · counter | `result`=`confirmed`·`failed`·`expired`·`coupon_rejected`·`payment_retryable` · — · `reason`=`payment_declined`·`step_timeout`·`hold_expired`(쿠폰 거절은 보상이 아니라 `result`로 센다) | booking | 체크아웃 saga(ADR-116). 자동 롤백은 기존 `booking_payment_call_total` 그대로 |
| `booking_checkout_step_seconds` · `booking_checkout_verify_retry_total` | histogram · counter | `step`=`accepted`·`coupon_reserved`·`payment_prepared`·`verified`·`applied` · — | booking | 동기/비동기 비교 측정(API 명세서 v1.5 21-3) — 단계별 시간·결제 재확인 횟수 |
| `payment_command_total` · `payment_command_seconds` | counter · histogram | `type`, `result`=`ok`·`duplicate`·`error` · `type` | payment | saga 명령 처리 |
| `payment_outbox_publish_total` · `payment_outbox_pending` | counter · gauge | `result`=`sent`·`retry`·`failed` · — | payment (결과 릴레이) | saga 결과 발송·밀림(#182 — booking `booking_notification_publish_total`·`booking_outbox_pending`과 같은 규칙) 🏠 큐 두 개(알림·user)로 직접 보내 건수가 2배 |
| `coupon_command_total` | counter | `type`, `result`=`ok`·`duplicate`·`rejected`·`error` | coupon | saga 명령 처리(거절 포함) |
| `{svc}_message_consumed_total` | counter | `type`(메시지 type), `result`=`ok`·`duplicate`·`error` | 메시지 받는 서비스 | inbox 중복·실패. DLQ 깊이는 CloudWatch |
| `coupon_claim_total` · `coupon_stock_remaining` | counter · gauge | `result`=`issued`·`sold_out`·`not_eligible`·`duplicate`·`closed` · — | coupon | 선착순 시연 |
| `coupon_outbox_publish_total` · `coupon_outbox_pending` | counter · gauge | `result`=`sent`·`retry`·`failed` · — | coupon (결과 릴레이) | saga 결과 발송·밀림(6.3.2 — payment `payment_outbox_*`와 같은 뜻) |
| `catalog_outbox_publish_total` · `catalog_outbox_pending` | counter · gauge | `result`=`sent`·`retry`·`failed` · — | catalog (변경 이벤트 릴레이) | `screening.changed`·`movie.changed` 발송·밀림(6.3.4a — coupon과 같은 뜻). 릴레이가 꺼져 있는 동안 `pending`이 쌓이는 것이 정상이고, 처음 켠 날은 회차·영화 수(약 8,400)까지 올랐다가 줄어든다 |
| `ops_action_total` | counter | `action`=`stop`·`start`·`report`, `result`=`ok`·`denied`·`error` | ops-api | 관리자 조작(감사 로그와 함께) |
| `cinema:http_requests:rate5m` | recording rule | `application` | 인프라 (gitops `observability/prometheusrule.yaml`, 3.1.7) | 신호등 계산용 서비스별 요청률(actuator 제외). **앱이 만드는 지표가 아니다** |
| `cinema:http_5xx_ratio:rate5m` · `cinema:http_p95_seconds:rate5m` | recording rule | `application` | 인프라 (3.1.7) | 최근 5분 5xx 비율 · p95(SSE `…/stream` 제외). 트래픽이 없으면 값이 없다 |
| `cinema:http_5xx_state` · `cinema:http_latency_state` · `cinema:service_state` | recording rule | `application` | 인프라 (3.1.7) | 신호등 상태 0 정상 · 1 주의 · 2 장애. 5xx 주의 ≥ 1%·장애 ≥ 5%, p95 주의 ≥ 300ms·장애 ≥ 1s, `service_state`는 둘 중 큰 값. 값이 없으면 대시보드가 회색 "트래픽 없음" |

블루/그린 분석(`SeatSAC-gitops/analysis/`):

| 대상 | 조건 (preview 파드, 4분 지연 뒤 1분 × 3회 ≈ 6분, 하나라도 실패하면 abort = 전환 없음) |
| --- | --- |
| 공통 | 분석 트래픽 Job(`rollout-smoke`, k6)이 `{svc}-preview:8080`으로 조회 요청을 preview Ready를 기다린 뒤(최대 150초) 6분(요청 제한 5초) 보내고 **응답 200이 95% 미만이면 Job 실패**(404처럼 5xx가 아닌 고장도 잡음) · `/actuator/**` 제외 요청 **≥ 20건/분** (세 측정 모두, 트래픽 0이면 통과가 아니라 실패. 분석은 preview 확장과 동시에(Ready 전) 시작하므로 preview 기동·Job 지연은 4분 지연으로 흡수) |
| booking | 5xx 비율 ≤ 1% **그리고** `booking_payment_call_total{result=~"timeout\|error"}` / (`approved`+`declined`+`timeout`+`error`) ≤ 5% (결제 호출 0건이면 통과 — 분석 트래픽에 결제 경로를 넣는 것은 BKG-10 이후) |
| gateway | 5xx 비율 ≤ 1% — 쿼리에 `uri!~"/ai.*"` 추가(LLM 지연·장애가 gateway 자동 롤백을 일으키지 않게, ADR-86·78 보완). rc1 전에 머지 |

- ai는 블루/그린 분석 대상이 아니다. AI 지표는 데모 신호등과 **별도 대시보드**(`SeatSAC AI`)에만
- 실제 사용자 트래픽은 active로만 간다 → preview에는 분석 Job 요청만 들어온다. 앱이 할 일은 없다(조회 API가 데이터를 바꾸지 않으면 됨)
- booking 분석 회차(`SMOKE_SCREENING_ID`)는 **시드에 있는 실제 회차**(좌석 있는 상영관)여야 한다 — 없는 회차는 catalog 404에서 끝나 Valkey·MySQL을 타지 않고, 200 검사로 **모든 booking 배포가 abort**된다. 고르는 법은 런북 6-D-0. 좌석 현황은 지난 회차도 200이라 고정값으로 둔다(결제 경로를 넣을 때는 선점이 `SCREENING_STARTED`로 막히므로 **미래 회차**가 필요). 시드를 다시 적재해 ID가 바뀌면 gitops도 고친다
- 분석 중(약 6분) preview 파드에서도 만료 스캔·아웃박스 릴레이가 돈다(2장) — 새 버전이 전환 전에 실제 예매 데이터를 건드린다는 뜻. 조건부 UPDATE·점유라 안전
- 5xx 비율 쿼리는 `uri!~"/actuator.*"`(probe 제외)
- preview가 `progressDeadlineSeconds: 600` 안에 Ready가 안 되면 abort(`progressDeadlineAbort`)

preview·active 구분은 파드 라벨 `rollouts-pod-template-hash`로 한다(앱은 아무것도 안 해도 됨).

| 🏠 `notification_message_total` | counter | `result`=`ok`·`error` | notification | 알림 소비(원래 Lambda 로그를 지표로) |
| 🏠 `elasticmq_queue_messages` | gauge | `queue`(DLQ 포함) | exporter(인프라) | DLQ 1건 이상이면 경보 — CloudWatch 대신 |
| 🏠 `litellm_*`(LiteLLM 기본) | — | — | LiteLLM | 요청·토큰·지출 — AI 대시보드 |

## 6. 🏠 네트워크

| 규칙 | 내용 |
| --- | --- |
| 망 | VM은 libvirt **isolated** 네트워크(NAT 없음) `192.168.100.0/24`. 호스트 `.1`이 DNS(dnsmasq `*.seatsac.internal`)·NTP·Zot·Gitea·squid. 맥북은 호스트로 SSH |
| 밖으로 나가는 연결 | **두 개뿐**: ① `cloudflared`(Cloudflare Tunnel, 외부 노출 — 아웃바운드 443) ② LiteLLM → 호스트 squid(허용 목록 `generativelanguage.googleapis.com`) → Gemini. 그 밖의 egress는 squid가 막고 로그를 남긴다(F-61 확인) |
| Ingress | Envoy Gateway(Gateway API) — `Gateway` 하나, `HTTPRoute`: `/api` → gateway, `/ops` → ops-api, `/` → frontend, `auth.{도메인}` → Keycloak. LoadBalancer IP는 MetalLB L2(`192.168.100.240-250`). `cloudflared`가 이 IP로 보낸다 |
| SSE | 한 세트(그대로의 뜻): ① gateway 라우트 `/screenings/*/seats/stream` 응답 타임아웃 없음 ② Envoy Gateway `BackendTrafficPolicy`·`ClientTrafficPolicy` 유휴 시간 120초 이상, 버퍼링 끔 ③ Cloudflare는 SSE를 그대로 흘린다(캐시 우회 규칙 `/api/*`, 압축 끔) ④ booking 응답 헤더 `text/event-stream`, `Cache-Control: no-cache`. 15초 heartbeat가 Cloudflare 100초 유휴 제한보다 짧다 |
| NetworkPolicy | 앱 namespace **ingress 기본 거부** + 허용: Envoy Gateway(`namespaceSelector: envoy-gateway-system`) → gateway·ops-api·frontend, gateway → catalog·booking·user·coupon·ai, catalog → booking, booking → catalog·payment, user → booking·catalog, ops-api → ai·coupon, 🏠 **ai → gateway**(공개 API를 클러스터 안에서), 분석 Job `rollout-smoke` → booking·gateway, k6 → gateway(실행 중에만), `monitoring` → 전체(8080) |
| 🏠 egress | 앱 namespace **egress 기본 거부** + 허용: DNS(kube-dns), `cinema-data`(3306·6379·9324·8080·4000), 앱 namespace 안. `cinema-data`의 **LiteLLM만** 호스트 squid(3128) egress 허용. 확인 `infra/scripts/np-check.sh` |
| CNI | Calico(Kubespray 기본, NetworkPolicy 지원) |
| TLS | 외부: Cloudflare 엣지 인증서. 내부: cert-manager 자체 CA(`seatsac-internal-ca`) — Zot·Gitea·Keycloak 관리 화면. 서비스 간 HTTP 평문(NetworkPolicy로 막음, 서비스 메시는 범위 밖) |

## 7. 🏠 단계별 완료 확인 (P0~P6)

| 단계 | 넘겨주는 것 | 확인 방법 |
| --- | --- | --- |
| P0 반입 준비 | `bundle-{날짜}.tar`(Kubespray 오프라인 파일·apt 미러·Helm 차트·플랫폼·앱 이미지·gitops 스냅샷) + `SHA256SUMS` | 망 밖에서 `infra/airgap/verify.sh` 통과, 앱 이미지가 AVX2 없는 호스트에서 기동 |
| P1 반입 서버 | Zot·Gitea·dnsmasq·chrony·squid·내부 CA (Ansible `host` 플레이북) | VM에서 `registry.seatsac.internal` pull, `git.seatsac.internal` clone, 시간 동기 |
| P2 클러스터 | VM 3대 + Kubespray(오프라인 변수) | 인터넷 없이 `kubectl get nodes` 3대 Ready |
| P3 플랫폼 | ArgoCD(Gitea 원본) · MetalLB · Envoy Gateway · cert-manager · Sealed Secrets · Argo Rollouts · kube-prometheus-stack · Loki · Alloy | ArgoCD Application 전부 Synced·Healthy |
| P4 데이터·인증 | MySQL·db-bootstrap Job·Valkey 2·ElasticMQ·Keycloak(realm 가져오기)·LiteLLM | Flyway Job 전부 성공, Keycloak 로그인, LiteLLM `/health/readiness` 200 |
| P5 앱·노출 | 서비스 9개 + frontend + `cloudflared` | 도메인으로 D1~D4 시나리오 통과 |
| P6 운영 | 백업·복구·VM 장애·재설치 | 런북 onprem-06 기록 |

## 8. 🏠 남은 정리

- [ ] P0 `infra/airgap/` 반입 묶음 스크립트 · `build-images` 워크플로
- [ ] P1 Ansible `host` 플레이북(Zot·Gitea·dnsmasq·chrony·squid·CA)
- [ ] P2 Ansible `vms`(libvirt) + Kubespray 오프라인 인벤토리
- [ ] P3 gitops `platform/*`
- [ ] P4 gitops `data/*` · Keycloak realm export · LiteLLM 설정
- [ ] P5 앱 코드 변경(아래) · gitops `base/*`·`overlays/onprem/*` · Cloudflare Tunnel
- [ ] P6 mysqldump CronJob · etcd 스냅샷 · 복구 리허설
- [ ] 앱 코드: gateway OIDC 클레임(`groups`·`azp`) · user 클레임 프로필 · booking/catalog 큐 직접 팬아웃 · booking `APP_PAYMENT_MOCK_OPEN` · ops-api Keycloak·Loki 리포트·CSV 엔드포인트 · ai `APP_AI_LLM_BASE_URL` · notification Deployment · frontend nginx 이미지·OIDC·모의 카드 화면

## 9. ai 서비스 (Python)

| 항목 | 앱이 할 일 | 인프라가 할 일 |
| --- | --- | --- |
| 런타임 | Python 3.12, FastAPI + uvicorn(워커 1), `uv.lock`, pytest, ruff | `pr-check` `python` |
| 포트·헬스·메트릭 | 8080, `/actuator/health/{liveness,readiness}`, `/actuator/prometheus` | Java와 같은 템플릿. startupProbe 5초 × 30회 |
| 이미지 | `python:3.12-slim`, UID 10001, 임베딩 모델을 빌드 때 `/app/models`에(실행 중 다운로드 없음 — 🏠 폐쇄망에서 필수) | 🏠 fastembed(onnxruntime)가 AVX2 없이 도는지 P0에서 확인 |
| 🏠 노드 | 전용 노드·taint 없음 | worker 어디든 |
| 로그 | 질문 원문·SQL 리터럴·결과 행·LLM 응답 본문·토큰·좌석 이름·예매 ID 금지(그대로). `questionHash`·`sqlTemplate` | Loki |

### 9-1. 설정 (ConfigMap `ai-config` · `cinema-infra-endpoints` · Secret `ai-secrets`)

| 키 | 값 | 비고 |
| --- | --- | --- |
| `APP_ENV` | `onprem` | 🏠 |
| `AI_VALKEY_HOST` · `PUBLIC_API_BASE_URL` | `cinema-infra-endpoints`(🏠 gitops 평문) — `valkey-ai.cinema-data` · `http://gateway.cinema-onprem:8080/api` | 이름 그대로 읽음. 🏠 공개 API는 클러스터 안 gateway로 부른다(6장) |
| `APP_AI_VALKEY_PORT` / `APP_AI_VALKEY_TLS` | `6379` / `false` | 🏠 클러스터 안 + NetworkPolicy라 TLS 끔 |
| 🏠 `APP_AI_MODEL` | `seatsac-chat` | LiteLLM 모델 별칭 → Gemini(11장). 모델 교체는 LiteLLM 설정만 |
| 🏠 `APP_AI_LLM_BASE_URL` | `http://litellm.cinema-data:4000` | Anthropic SDK의 `base_url`. LiteLLM이 Anthropic 형식 `/v1/messages`를 받아 Gemini로 넘긴다(ADR-135) |
| 🏠 `APP_AI_LLM_API_KEY` (Secret `ai-secrets`) | LiteLLM 가상 키 | ai는 Gemini 진짜 키를 모른다. 키 예산·분당 한도는 LiteLLM이 따로 건다 |
| `APP_AI_REQUEST_DEADLINE_SECONDS` | `25` | 요청 하나의 **전체 기한**(LLM 호출·SQL 실행·재요청 전부). 넘으면 남은 호출을 하지 않고 503 `AI_LLM_UNAVAILABLE`(`reason` `TIMEOUT`). 아래 시간 예산 |
| `APP_AI_LLM_TIMEOUT_SECONDS` | `15` | LLM 호출 1회 상한. 실제로는 `min(15, 전체 기한까지 남은 시간)`. 내부 REST 3초의 예외 |
| `APP_AI_LLM_MAX_CALLS_PER_QUERY` | `3` | 도구 선택 1 + 검증 실패 재요청 1 + SQL 오류 재요청 1. 3회를 다 써도 **전체 기한 25초 안**에서만(15초 × 3을 보장하지 않는다) |
| `APP_AI_PROMPT_CACHE_ENABLED` | `true` | 🏠 Gemini(LiteLLM 경유)에서는 효과 없음 — `cache_read`·`cache_write` 지표가 0인 것이 정상 |
| `APP_AI_SQL_TIMEOUT_SECONDS` / `APP_AI_MAX_ROWS` | `5` / `500` | progress handler로 5초 중단(전체 기한이 더 짧으면 그쪽), `fetchmany(500)`. 읽기 전용 방식은 9-2 |
| `APP_AI_SNAPSHOT_TODAY_INTERVAL` / `APP_AI_SNAPSHOT_OTHER_INTERVAL` / `APP_AI_SNAPSHOT_DAYS` | `60s` / `600s` / `7` | 오늘 회차 1분, 나머지 10분, 오늘~+6일 |
| `APP_AI_SNAPSHOT_REFRESH_ON_CHAT` / `APP_AI_SNAPSHOT_REFRESH_TIMEOUT_SECONDS` | `true` / `2.0` | 질문 시점 잔여석 갱신: SQL이 `remaining_seats`를 읽으면 실행 직전에 **그 SQL의 날짜 × 극장** 회차만 새로 받는다(SQL 조건 분석기 `sql/conditions.py`, 극장 조건이 없으면 극장 전부). 날짜는 2개까지 — 날짜 조건을 읽지 못하면(범위 비교·OR) 오늘만, 3개 이상이면 앞의 2개만 새로 받고 나머지는 주기 갱신 값으로 답하며 답 문장에 알린다(catalog 호출 최대 8번). 같은 범위 동시 질문은 한 번만, 확인 불가(TOTAL)가 섞이면 한 번 더. 2초 안에 못 받거나 실패하면 기존 스냅샷으로 답하고 답 문장에 알린다. 잔여석은 물었을 때만 SELECT 하고, 날짜가 없으면 되묻는다(`CLARIFY`) |
| `APP_AI_CACHE_TTL` / `APP_AI_SESSION_TTL` | `1h` / `30m` | |
| `APP_AI_SEAT_HOLD_ENABLED` | `true` | **기본 켜짐, 끄려면 `APP_AI_SEAT_HOLD_ENABLED=false`(3.4.19)**. 채팅으로 좌석 잡기 — 확인 버튼을 누른 뒤에만 선점한다. ConfigMap에 넣지 않으면 앱 기본값(켜짐)으로 동작하고, 끌 때만 gitops `overlays/onprem/ai`의 `ai-config`에 `APP_AI_SEAT_HOLD_ENABLED=false` 한 줄을 넣는다. **staging은 gitops에서 `false`로 두고(끄는 gitops PR을 이 코드보다 먼저 머지), 로컬 확인 뒤 켠다.** 꺼져 있으면 LLM 도구 목록·system·처리 경로가 좌석 잡기가 없던 때와 같다. 켜져 있어도 ai Valkey나 `PUBLIC_API_BASE_URL`이 없으면 꺼진 것으로 동작한다 |
| `APP_AI_SEAT_HOLD_CONFIRM_TTL` | `120s` | 좌석 잡기(위 행)가 켜져 있을 때만 쓴다. 확인 버튼을 기다리는 시간. 지나면 대기 행동(`ai:pending:*`)이 사라져 확인을 눌러도 잡지 않는다 |
| `APP_AI_CACHE_WARM_PRESETS` | `true` | 프리셋 `phrasings`(버튼 질문 말투)를 기동 때·캐시 TTL 절반마다 정확 일치·의미 캐시에 넣는다(`cache/warm.py`). 버튼 질문은 첫 사용자부터 토큰 0. 끄면 첫 질문은 LLM. 문맥 이어받기 내부 틀 7개(`context_templates.yaml`, 3.4.22)도 같이 넣되 키가 따로(`ctx {presetId}`)이고 의미 캐시에는 넣지 않는다 — 직접 친 질문은 적중하지 않고 이어받기 요청만 쓴다(끄면 이어받은 답의 `path`가 `PRESET`). 기본값으로 동작해 gitops 변경 불필요 |
| `APP_AI_CACHE_LEARN_ENABLED` | `true` | 스스로 배우기(`cache/learned.py`): LLM이 프리셋을 골라 답한 새 말투를 `ai:learned:v2`에 적고 예열 루프가 캐시에 계속 다시 넣는다 — 캐시 TTL(1시간) 뒤에도 그 말투는 토큰 0. 끄면 새로 적지도 다시 넣지도 않는다(이미 적힌 줄은 키 TTL 7일 뒤 사라짐, 바로 지우려면 `DEL ai:learned:v2`). 한계: LLM이 조건을 빼먹고 프리셋을 고른 답은 구분하지 못해 최대 7일 캐시로 나간다. 기본값으로 동작해 gitops 변경 불필요 |
| `APP_AI_SEMANTIC_CACHE_ENABLED` / `APP_AI_SEMANTIC_THRESHOLD` | `true` / `0.92` | rc2까지 의미 캐시가 안 되면 `false`로 정확 일치 캐시만(B1) |
| `APP_AI_RAG_ENABLED` | `false` | 이용 안내 검색(RAG, 6.4.7). 꺼져 있으면 LLM 도구 목록·system·처리 경로가 지금과 같다. 켜기는 평가(6.4.6) 뒤 gitops `overlays/onprem/ai` PR 1회(ai만 롤링 재시작) |
| `APP_AI_RAG_TOP_K` / `APP_AI_RAG_MIN_SCORE` | `3` / ⏳ | LLM에 주는 조각 수 / 코사인 유사도 하한. 하한은 6.4.6 평가 문항으로 재서 정한다 — 의미 캐시의 0.92를 그대로 쓰지 않는다(질문끼리가 아니라 질문과 문서를 비교해 값이 낮게 나온다) |
| `APP_AI_LIMIT_PER_MINUTE` / `APP_AI_LIMIT_PER_DAY` | `10` / `100` | 🏠 설계 값으로 원복(사용자당, 동시 1건). LiteLLM 가상 키 한도와 이중으로 건다 — Gemini 무료 티어 보호 |
| `APP_AI_DATA_SOURCE` | `snapshot` | `snapshot`(지금처럼 메모리 SQLite) · `db`(자기 스키마 `ai_db`, ADR-120). `db`로 바꾸기는 DB·이벤트·마이그레이션이 준비된 뒤 gitops `overlays/onprem/ai` PR 1회(ai만 롤링 재시작). 되돌리기는 `snapshot` |
| `APP_AI_UNMET_DEMAND_ENABLED` | `false` | 6.4.3·6.4.4 수요 저장·통계만 별도로 켠다(11/26 승인). 영화 검색은 기존 스냅샷을 유지하므로 `APP_AI_DATA_SOURCE=db` 전환·복제본(6.4.2)을 기다리지 않는다. 꺼짐·DB 미설정·장애면 통계는 503, 기존 채팅은 유지 |
| `APP_AI_DB_PORT` / `APP_AI_DB_SSL_CA` | `3306` / 비움 | 🏠 TLS는 암호화만(MySQL 자동 생성 인증서). 내부 CA로 검증하려면 cert-manager가 발급한 CA 경로 |
| `DB_HOST_AI` · `SQS_AI_CATALOG_EVENTS_URL` | `cinema-infra-endpoints` — `mysql.cinema-data` · `http://elasticmq.cinema-data:9324/queue/cinema-onprem-ai-catalog-events` | 이름 그대로 읽음 |
| ai DB 비밀번호 | Secret `ai-secrets`(🏠 SealedSecret)에 키 2개 — `APP_AI_DB_PASSWORD`(`ai_app`)·`APP_AI_QUERY_DB_PASSWORD`(`ai_query`) | 계정은 db-bootstrap Job이 만든다(data-model 5장) |
| `ai_db` 마이그레이션 | `services/ai/db/migration/` → 이미지 `/app/db/migration`. Flyway 훅 Job `ai-flyway`가 `ai_migrator`로 실행(앱 자동 실행 없음) | 🏠 `ai-migrator-secrets`(SealedSecret)·db-bootstrap Job이 계정을 만든다. gitops `base/ai/flyway-job.yaml`은 P5에서 다른 서비스와 같은 틀로 |
| ~~`ANTHROPIC_API_KEY`~~ | 🏠 쓰지 않음 | `APP_AI_LLM_API_KEY`로 대체 |

**시간 예산** (`/api/ai/chat` 한 번, 바깥이 항상 안쪽보다 길다)

| 층 | 상한 | 넘으면 |
| --- | --- | --- |
| 🏠 Cloudflare 원본 응답 대기 | 100초(무료 플랜 기본) | 524 |
| 🏠 Envoy Gateway 라우트 타임아웃 | 60초(`/api` HTTPRoute `timeouts.request`) | 504 |
| gateway `/api/ai/**` 라우트 `response-timeout` | **28초** (`28000`) | 503 `SERVICE_UNAVAILABLE`(`UPSTREAM_TIMEOUT`) |
| ai 요청 전체 기한 `APP_AI_REQUEST_DEADLINE_SECONDS` | **25초** | 503 `AI_LLM_UNAVAILABLE` `TIMEOUT` |
| └ LLM 호출 1회 (🏠 LiteLLM → Gemini) | min(15초, 남은 시간) × 최대 3회 | 다음 호출 없이 위 503. LiteLLM `timeout`은 15초, 재시도 0(ai가 기한을 관리) |
| └ 잔여석 갱신 · SQL 실행 · 좌석 잡기 호출 | 그대로(legacy 9-1) | 그대로 |
| `ai:inflight:{userId}` 잠금 | 40초 | 25초 기한보다 길다 |

### 9-2. 실행 규칙

- **ai는 다른 서비스의 스키마·일반 Valkey에 연결하지 않는다.** 데이터는 공개 API(`PUBLIC_API_BASE_URL`)로 채운 메모리 SQLite, 캐시·세션·한도는 ai Valkey. 11/23(노션 ADR-120): `APP_AI_DATA_SOURCE=db`면 **자기 인스턴스 `ai_db`만** 쓴다(`DB_HOST_AI`, 앱 `ai_app`·NL2SQL 실행 `ai_query` 읽기 전용 계정 — 실행 상한 5초·500행 그대로, MySQL `MAX_EXECUTION_TIME`). 복제본은 SQS `ai-catalog-events` 소비 + 최초 백필(공개 API) + 10분 전체 대조. 범위 밖 질문은 `ai_db.unmet_demand`. 다른 서비스 DB·기존 Valkey는 계속 금지. 기본값은 `snapshot`(복제본 준비 뒤 gitops로 `db`). `ng-ai`가 0대인 동안(평소) `ai-catalog-events`는 받는 파드가 없어 큐에 쌓이고 보존 기간이 지나면 사라진다 — DLQ로 가지 않아 경보도 울리지 않는다. 그래서 복제본은 이벤트만 믿지 않고 **기동 때 백필 + 10분 전체 대조**로 맞춘다(ai를 켠 직후 답은 첫 백필이 끝난 뒤부터, 그 전은 503 `AI_SNAPSHOT_NOT_READY`)
- **이용 안내 검색(RAG)**(`APP_AI_RAG_ENABLED` 기본 `false`, 6.4.7 — ADR-126): 켜져 있을 때만 LLM 도구에 `search_guide`가 추가된다. LLM이 이 도구를 고르면 ai가 질문을 임베딩해 메모리의 안내 조각(data-model 6-5)에서 상위 `APP_AI_RAG_TOP_K`개를 찾고, 하한을 넘는 조각만 LLM에 돌려줘 **그 조각만 근거로** 답하게 한다 → `path: RAG`, `sources`에 쓴 조각의 `id`·`title`. LLM 호출은 2회(도구 선택 1 + 답 1, `APP_AI_LLM_MAX_CALLS_PER_QUERY` 3 안). 하한을 넘는 조각이 없으면 지금처럼 `OUT_OF_SCOPE`(`site_feature`)로 끝나고 수요 기록에 남는다. RAG 답은 캐시에 저장하지 않는다(처음에는 단순하게 — 저장은 평가 뒤 검토). 외부 호출·DB·Valkey 키는 늘지 않는다. 로그에는 `path=RAG`와 `sourceIds`(문서 id)만 더 남긴다
- **수요 → 백로그 워크플로우**(6.4.8, LangGraph — ADR-126): `services/ai/backlog/`에 둔다. `eval/`처럼 **이미지에 들어가지 않고**(Dockerfile은 `src`만 복사) 클러스터에 배포하지 않는다 — 사람이 로컬에서 실행한다. 의존성 `langgraph`는 `pyproject.toml`의 별도 그룹 `workflow`에만 넣어 서비스 이미지(`--no-dev`)에 들어가지 않는다. 입력은 관리자 통계 API(6.4.4) 응답을 저장한 JSON 파일 — 분류·요약·횟수뿐이고 질문 원문·userId가 없다(6-4 `unmet_demand` 규칙). 단계: ① 읽기 ② 비슷한 요약 묶기 ③ 횟수가 기준 미만이면 건너뜀 ④ 상위 묶음의 기능 제안서 초안(LLM, 개발 전용 키) ⑤ **사람 승인 대기**(체크포인트 파일 — 껐다 켜도 이어진다) ⑥ 승인된 것만 마크다운 파일로 저장. 노션 WBS 등록은 사람이 한다(이슈는 노션 WBS만 — ADR-48·64). 코드·PR을 만드는 단계는 없다. `ai_db`·Valkey·다른 서비스에 쓰지 않는다
- 회차 ID 넘기기(계약 `screeningIds`): 검증을 통과한 SQL을 실행할 때 행 하나가 회차 하나이면 회차 ID 열을 덧붙였다 떼어 `screeningIds`로 보낸다(프리셋·NL2SQL·캐시 적중 모두 같은 실행 경로, data-model 6-1). LLM에게 주는 프롬프트·스키마 설명과 로그 `sqlTemplate`은 덧붙이기 전 SQL 그대로다. 덧붙인 SQL만 실패하면 남은 시간 안에서 원래 SQL로 한 번 다시 실행해 답은 그대로 내고(`screeningIds: null`) WARNING 한 줄(오류 종류만)을 남긴다. ai는 화면 주소를 만들지 않는다
- SQLite 읽기 전용: `:memory:`를 URI `mode=ro`로 열면 비어 있는 읽기 전용 DB가 되어 적재할 수 없다. 그래서 **적재 → 잠금 → 교체** 순서로 한다. ① 갱신마다 **새** `:memory:` 연결을 쓰기 가능으로 열어 적재 ② 끝나면 그 연결에 `PRAGMA query_only=ON` + `set_authorizer`(SELECT·READ·FUNCTION만 허용, 나머지 DENY — `PRAGMA query_only=OFF`·`ATTACH`·쓰기 SQL도 여기서 막힌다. `query_only`만으로는 SQL로 다시 끌 수 있다) ③ 질의용 참조를 새 연결로 바꾸고 이전 연결은 진행 중 질의가 끝나면 닫는다(이중 버퍼). 질의 쪽은 쓰기 가능한 연결을 받을 수 없다. 적재 실패면 이전 스냅샷을 그대로 쓰고 `ai_snapshot_age_seconds`가 늘어난다
- 스냅샷 적재 호출(오늘 1분마다 4회, 10분마다 약 50회, **잔여석을 읽는 질문마다 날짜 수 × 극장 수**(「오늘 건대입구」 1회, 극장을 안 정하면 4회, 확인 불가가 섞이면 한 번 더))은 🏠 클러스터 안 gateway → catalog로 들어간다. 질문 시점 호출은 질문 하나에 최대 8회(날짜 2 × 극장 4 — 9-1)이고, 사용자당 동시 1건(`ai:inflight`)으로 묶이며(staging 한도는 11/18부터 분당 600·하루 300 — 9-1), 같은 범위 동시 질문은 한 번을 같이 쓴다. **부하 테스트(4.2.1)·블루/그린 전환 테스트(4.2.2) 중에는 ai replicas 0(ops-api 정지) · 플래그 off, 좌석 데모 중에는 ai replicas 0 · AI 질의 금지(플래그는 rc2에서 켜 둔 채)** → 테스트 환경 = 데모 환경 (런북 6-G)
- **채팅으로 좌석 잡기**(`APP_AI_SEAT_HOLD_ENABLED` **기본 켜짐**, 3.4.19 — ADR 번호는 노션 등록 후 확정. 끄려면 gitops `overlays/onprem/ai`의 `ai-config`에 `APP_AI_SEAT_HOLD_ENABLED=false` 한 줄 — ai만 롤링 재시작, gateway 블루/그린 없음): ai가 쓰기 API(`POST /seats/hold`)를 부르는 **유일한** 경우. 사용자의 확인 버튼 없이는 부르지 않는다 — 확인 요청 때 잡을 내용과 일회용 확인 ID를 `ai:pending:{userId}:{sessionId}`(2분)에 두고, 같은 사용자·같은 세션에서 그 확인 ID가 실린 확인이 오면 한 번 꺼내 쓰고 지운다(`GETDEL`). 선점에 성공하면 그 결과를 `ai:held:{userId}:{sessionId}`(선점이 남은 동안, 최대 5분)에 두어, 응답만 실패해 같은 확인 ID가 다시 오면 선점을 다시 하지 않는다 — `GET /bookings/{bookingId}`(사용자 토큰 그대로)로 그 예매를 한 번 다시 보고, 아직 PENDING이면 같은 결과를, 그 사이 취소·만료·결제 실패면 `HOLD_ENDED`, 결제 완료면 `ALREADY_PAID`, 확인하지 못하면 `UPSTREAM_UNAVAILABLE` 안내를 준다(결제 화면 링크 없음). 사용자 토큰은 저장하지 않고 확인 요청에 실려 온 `Authorization`을 그대로 넘긴다. 호출은 `PUBLIC_API_BASE_URL`(🏠 클러스터 안 gateway — 공개 API 경로만)로만. 좌석 현황·예매 결과는 LLM에 보내지 않는다. 결제는 채팅에서 하지 않는다. 좌석 데모·부하 테스트·전환 테스트 중에는 위 스냅샷 규칙대로 ai replicas 0(부하·전환 테스트는 gateway 플래그 off까지)라 ai 자체가 답하지 않으므로 기본 켜짐이어도 좌석 잡기가 나가지 않는다 — 이 플래그를 따로 끌 필요는 없다. ai를 켠 채 좌석 측정을 해야 하면 그때만 `false`로 끈다

## 10. ops-api 서비스 (Python)

| 항목 | 내용 |
| --- | --- |
| 🏠 인증 | Keycloak JWKS(`OIDC_JWKS_URI`)로 Access Token 검증(`iss`·`azp`·`typ`) + `groups` ∋ `ADMIN`(아니면 403). JWKS를 받지 못하면 503(`upstream` `keycloak`). 바깥에 Cloudflare Access가 한 겹 더 있다 |
| 상태 조회 | 정해 둔 PromQL만 + Kubernetes API 읽기. 🏠 노드 `zone` = VM 이름, `capacityType` = null |
| 정지/가동 | 그대로(정지 전 값을 ConfigMap `ops-api-state`에 먼저 적고 scale, 블루/그린 중 409). 대상에 🏠 `notification` 추가 |
| 🏠 리포트 | Loki `query_range`(그날 하루, `errorCategory` 있는 줄, 최대 5만 줄) → CSV를 메모리에 5분 → `GET /ops/reports/errors/{queryId}/csv`로 직접 내려준다. Athena·S3·Glue·내보내기 CronJob 없음(ADR-137). 열에 IP·토큰·질문 원문 없음 |
| 설정 | `OPS_OIDC_*`(= `OIDC_*`), `OPS_PROMETHEUS_URL`, 🏠 `OPS_LOKI_URL`, `OPS_SERVICES_{AI,COUPON}_URL`, `OPS_STATE_CONFIGMAP=ops-api-state` |
| RBAC | Role(`cinema-onprem`): deployments·rollouts·hpa·pods get/list, `*/scale` get/patch, ConfigMap `ops-api-state` get/patch · ClusterRole: nodes get/list. 서비스 Application `ignoreDifferences: /spec/replicas` |
| 자원 | 2장 |

정지 버튼이 바꾼 replicas는 Git과 다르다(의도된 GitOps 예외, ADR-119). 시연 뒤 「가동」으로 되돌린다.

## 11. 🏠 LiteLLM (LLM 게이트웨이, ADR-135)

| 항목 | 내용 |
| --- | --- |
| 배치 | `cinema-data`, Deployment 1 replica, 256Mi~512Mi, Service `litellm:4000`. 이미지 `ghcr.io/berriai/litellm`(반입, 버전 고정) |
| 역할 | ai가 보내는 **Anthropic 형식 `/v1/messages`** 를 받아 Gemini로 넘긴다(도구 호출 포함). ai 코드는 `base_url`만 바꾼다 |
| 모델 별칭 | `seatsac-chat` → `gemini/{모델}`(무료 티어에서 쓸 수 있는 Flash 계열 — 반입 시점에 확인해 ConfigMap `litellm-config`에 고정) |
| 가상 키 | 1개(ai). 키별 `rpm_limit`·`tpm_limit`·`max_budget`을 Gemini 무료 한도 아래로 — 앱 한도(분당 10·하루 100)와 이중. 키 정의는 설정 파일(DB 없이) |
| Secret | `litellm-secrets`(SealedSecret): `GEMINI_API_KEY`, `LITELLM_MASTER_KEY`, ai 가상 키 |
| egress | `HTTPS_PROXY=http://192.168.100.1:3128`(호스트 squid). NetworkPolicy로 LiteLLM 파드만 squid 허용. squid 허용 목록 `generativelanguage.googleapis.com` 하나 |
| 로그·지표 | 요청 본문 로그 끔(`turn_off_message_logging: true`), `/metrics` Prometheus |
| 개인정보 | Gemini 무료 티어는 입력이 제품 개선에 쓰일 수 있다. LLM으로 가는 것은 질문 문장·스키마 설명·SQL뿐(좌석 현황·예매 결과·토큰은 보내지 않음 — 9-2) |

## 12. 🏠 notification (예매 완료 알림, Lambda 대체)

| 항목 | 내용 |
| --- | --- |
| 코드 | `lambdas/notification`의 처리 함수를 그대로 쓰고, 바깥에 SQS long polling 루프(20초, 배치 10)와 `/actuator/health/*`·`/actuator/prometheus`만 더한 작은 Python 프로세스(`services/notification`) |
| 큐 | `cinema-onprem-notification-events`, DLQ `-dlq`(maxReceiveCount 3) |
| 동작 | 로그 한 줄(`eventId`·`bookingId`·`traceId`) — 원래 Lambda와 같다. inbox(`processed_message`) 없음(중복 로그 허용) |
| 자원 | 2장. NetworkPolicy egress: `cinema-data` 9324만 |

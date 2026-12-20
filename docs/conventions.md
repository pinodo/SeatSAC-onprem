# 네이밍·공통 규약 (conventions)

> 기준 2026-12-18 · 🏠 온프레미스 폐쇄망 전환(ADR-127~138). EKS 시절 원본은 [`docs/legacy-eks/conventions.md`](legacy-eks/conventions.md).
> 범위: 서비스 9개(gateway·catalog·booking·user·payment·coupon·ai·ops-api + 🏠 notification) + frontend.
> 표시: 🏠 = 온프레미스에서 바뀐 행. 표시가 없는 행은 EKS 시절 규칙 그대로다. 이 문서가 노션과 다르면 이 문서를 따르고, 바꿀 때는 PR로 고친다.

---

## 1. 서비스·포트·경로

| 서비스 | 언어 | 컨테이너·Service 포트 | 로컬 호스트 포트 | 클러스터 주소 |
| --- | --- | --- | --- | --- |
| gateway | Java (Spring Cloud Gateway, WebFlux) | 8080 | 8080 | `http://gateway:8080` |
| catalog | Java (Spring MVC) | 8080 | 8081 | `http://catalog:8080` |
| booking | Java | 8080 | 8082 | `http://booking:8080` |
| user | Java | 8080 | 8083 | `http://user:8080` |
| payment | Java | 8080 | 8084 | `http://payment:8080` |
| ai | Python 3.12 (FastAPI·uvicorn) | 8080 | 8085 | `http://ai:8080` |
| coupon | Java (Spring MVC) | 8080 | 8086 | `http://coupon:8080` |
| ops-api | Python 3.12 (FastAPI) | 8080 | 8087 | `http://ops-api:8080` (외부는 Envoy Gateway HTTPRoute `/ops`, gateway를 거치지 않음) |
| 🏠 notification | Python 3.12 (큐 소비, 원래 Lambda 코드) | 8080(헬스·메트릭만) | 8088 | `http://notification:8080` |
| 🏠 frontend | React (Vite) → nginx 정적 이미지 | 8080 | 5173 (`/api` → 8080 프록시) | `http://frontend:8080` |

| 🏠 데이터·플랫폼 (namespace `cinema-data`) | 이미지 | 클러스터 주소 | 로컬(Compose) |
| --- | --- | --- | --- |
| MySQL 8.4 StatefulSet 1개, 스키마 6개 | `mysql:8.4` | `mysql.cinema-data:3306` | 3306 |
| Valkey 8.2 (일반) | `valkey/valkey:8.2` | `valkey.cinema-data:6379` | 6379 |
| Valkey bundle (ai, 벡터 검색 모듈) | `valkey/valkey-bundle` | `valkey-ai.cinema-data:6379` | 6380 |
| ElasticMQ (SQS 호환) | `softwaremill/elasticmq-native` | `elasticmq.cinema-data:9324` | 9324 |
| Keycloak (OIDC) | `quay.io/keycloak/keycloak` | `keycloak.cinema-data:8080`, 외부 `https://auth.{도메인}` | 8180 |
| LiteLLM (LLM 게이트웨이) | `ghcr.io/berriai/litellm` | `litellm.cinema-data:4000` | 4000 |

| 경로 | 규칙 |
| --- | --- |
| 🏠 외부 | `https://{도메인}` → Cloudflare(엣지 TLS·WAF) → Cloudflare Tunnel(`cloudflared` 파드) → Envoy Gateway(Gateway API). HTTPRoute: `/api/*` → gateway, `/ops/*` → ops-api, `/*` → frontend. Keycloak은 `auth.{도메인}` |
| 외부 API | gateway가 `/api` 제거(StripPrefix=1) |
| 내부 API | `/internal/**` — Gateway 라우팅 금지, NetworkPolicy로 호출자 제한 |
| 헬스 | `/actuator/health/liveness`, `/actuator/health/readiness`. Python 서비스(ai·ops-api·notification)도 같은 경로 |
| 메트릭 | `/actuator/prometheus` (Python은 `prometheus_client`) |
| 🏠 관리자 API | `https://{도메인}/ops/**` → Cloudflare Access(허용 이메일) → 터널 → Envoy Gateway HTTPRoute `/ops` → `ops-api:8080`. **gateway 라우트가 아니다**(gateway를 정지해도 관리자 화면이 동작, ADR-119). ops-api가 Keycloak Access Token을 직접 검증하고 `groups`에 `ADMIN`이 있어야 한다. `/api/admin/**`은 계속 없음 |
| Gateway 404 | `/api/internal/**`, `/api/actuator/**`(경로 차단 필터가 인증보다 먼저라 **항상** 404), `/api/payments/**`, `/api/auth/**`, `/api/admin/**`, `/api/ai/**`(플래그 `APP_AI_ENABLED=false`일 때), 🏠 `/api/webhooks/portone`(`APP_PORTONE_ENABLED=false` — 라우트 없음). 나머지는 인증이 라우팅보다 먼저라 **유효한 토큰일 때만** 404, 토큰이 없으면 401 `TOKEN_REQUIRED`, 잘못된 토큰이면 401 `INVALID_TOKEN`. `/api/ai/**` 라우트는 metadata `response-timeout: 28000`(ms) |

## 2. 코드·API 이름

| 대상 | 규칙 | 예 |
| --- | --- | --- |
| URL 경로 | 소문자 복수 명사, 단어는 `-`, ID는 `{camelCase}` | `/screenings/{screeningId}/seats`, `/seat-counts` |
| JSON 필드·쿼리 파라미터 | camelCase | `screeningId`, `hasLayout` |
| 코드 값(enum)·오류 코드·`reason` | UPPER_SNAKE | `PAYMENT_FAILED`, `SEAT_UNAVAILABLE` |
| 이벤트 `type` | 좌석 이벤트는 UPPER (`HELD`), SQS 메시지는 `{도메인}.{과거분사}`. 명령도 과거분사로 「…-requested」, 결과는 「…ed」(ADR-117) | `booking.confirmed`, `coupon.reservation-requested`, `payment.approved` |
| `operationId` | camelCase 동사 시작 | `holdSeats`, `getBooking` |
| 페이징 응답 | `{ content, page, size, totalElements, totalPages }`, `page` 0부터, `size` 기본 20·최대 50 | — |
| 페이징 없는 목록 | `{ items }` (2.2.4 D8, API 명세서 1-3의 "JSON 배열"을 대체) | `GET /theaters` |
| Java 패키지 | `com.seatsac.{service}`, 공통은 `com.seatsac.common.{core,web,test}` | `com.seatsac.booking.hold` |
| Python 패키지 | `services/ai/src/seatsac_ai/{api,snapshot,llm,sql,cache,quota}`(6.4.7 `guide` — 이용 안내 검색) — `libs/`(Java)는 쓰지 않는다. 오류 형식·traceId 규칙은 `seatsac_ai.common`에서 같은 계약(`error.v1.json`)으로 구현 | `seatsac_ai.sql.validator` |
| 계약 파일 | `contracts/openapi/{service}.openapi.yaml`, `openapi/internal/{service}.internal.openapi.yaml`, `events/{이름}.v{N}.json`, `schemas/{이름}.v{N}.json` | `openapi/coupon.openapi.yaml`, `openapi/ops.openapi.yaml`, `events/coupon.reservation-requested.v1.json` |
| OpenAPI 확장 | `x-feature-id`, `x-caller` | — |

## 3. 데이터베이스

| 스키마 | 소유 | 앱 계정 (DML) | 마이그레이션 계정 (DDL) |
| --- | --- | --- | --- |
| `catalog_db` | catalog | `catalog_app` | `catalog_migrator` |
| `booking_db` | booking | `booking_app` | `booking_migrator` |
| `user_db` | user | `user_app` | `user_migrator` |
| `payment_db` | payment | `payment_app` | `payment_migrator` |
| `coupon_db` | coupon | `coupon_app` | `coupon_migrator` |
| `ai_db` | ai | `ai_app`(+ NL2SQL 실행용 읽기 전용 `ai_query`) | `ai_migrator` |

🏠 **MySQL 1대(StatefulSet) 안에 스키마 6개**다(ADR-131 — EKS의 서비스별 RDS 인스턴스 6개를 대체). 엔드포인트 키 `DB_HOST_{SVC}`는 그대로 두고 값이 모두 `mysql.cinema-data`다 — 나중에 인스턴스를 나눌 때 앱·gitops를 바꾸지 않게. 서비스는 자기 스키마에만 접속한다(계정 권한으로 막음) — 다른 서비스 데이터는 API·이벤트 복제본으로.

- 테이블·컬럼 `snake_case`, 테이블 단수형. 다른 스키마 FK 없음(ID 컬럼만)
- 상태 컬럼은 `VARCHAR` + 앱 enum (MySQL ENUM 금지 — 블루/그린 중 값 추가가 어려움)
- 문자셋 `utf8mb4` / `utf8mb4_0900_ai_ci`, 서버 `time_zone=UTC`
- Flyway: `services/{svc}/src/main/resources/db/migration/V{yyyyMMddHHmm}__{설명}.sql`. 확장 → 전환 → 정리 순서로, 컬럼 삭제·이름 변경은 다음 배포에
- ai(Python)는 `services/ai/db/migration/` → 이미지 `/app/db/migration/`. 별도 Flyway Job이 `ai_migrator`로 실행
- 시드(롯데시네마 배치·편성)는 앱 레포에 넣지 않는다 → 비공개 `lotte-seed`. 🏠 반입 묶음에도 넣지 않고 비공개 경로(USB 등)로 따로 옮겨 1회 적재
- 남의 데이터는 **이벤트 복제본**(자기 스키마 안의 사본, 필요한 컬럼만, `version`이 클 때만 덮어씀)

## 4. Valkey 키·채널

| 키 | 소유 | TTL | 값·비고 |
| --- | --- | --- | --- |
| `catalog:movies:*`, `catalog:movie:{id}`, `catalog:theaters:*`, `catalog:screenings:{date}:{theaterId}:{movieId\|all}`, `catalog:layout:{auditoriumId}:{version}` | catalog | 10분 | 변경 시 삭제. 잔여 좌석은 캐시 금지 |
| `seat:{screeningId}:{seatId}` | booking | 선점 TTL (`APP_SEAT_HOLD_TTL_SECONDS`, 기본 300초) | holdId(UUID) |
| `user-hold:{screeningId}:{userId}` | booking | 선점 TTL (기본 300초) | 회차당 진행 중 선점 1건 |
| `seat-seq:{screeningId}` | booking | 없음 | 회차별 이벤트 일련번호. 이벤트마다 +1, **키가 없으면 현재 시각 ms × 1000부터** 시작(`seq-next.lua`) — Valkey 재시작으로 키가 사라져도 번호가 뒤로 가지 않아 열린 화면이 빈틈으로 보고 다시 받는다 |
| `hold-expiry` (sorted set) | booking | 없음 | 멤버 `{screeningId}:{holdId}`, 점수 = 만료 시각 |
| `idem:{userId}:{Idempotency-Key}` | booking | 24시간 | 요청 해시 + 처리 상태 + 첫 응답 (03a `idem:{키}` 대체) |
| `coupon:stock:{eventId}` | coupon | 이벤트 종료 + 1일 | 선착순 남은 수량(`DECR`, 음수면 `INCR`로 되돌리고 매진, DB INSERT 실패도 `INCR`). 원본 수량은 `coupon_db.coupon_event.total_quantity` — 키가 없으면 `total_quantity − 발급 수`로 `SET NX`. `DECR` 뒤 프로세스가 죽거나 결과를 모르면 되돌리지 않는다(덜 발급되는 쪽), 대조는 발급이 멈춘 뒤에만 — data-model 7-2 |
| `coupon:idem:{userId}:{Idempotency-Key}` | coupon | 24시간 | 발급 요청 멱등(booking `idem:`과 같은 모양 — 같은 키 다른 이벤트 409 `IDEMPOTENCY_KEY_CONFLICT`, 처리 중 409 `IDEMPOTENCY_IN_PROGRESS`, 끝났으면 첫 응답 재생) |

| Pub/Sub 채널 | 발행 | 구독 | 메시지 |
| --- | --- | --- | --- |
| `seat-events:{screeningId}` | booking (DB 커밋 후) | booking 각 파드 → SSE | `contracts/events/seat-event.v1.json` `screeningId` 포함 |

- 03a의 `refresh:{사용자ID}:{토큰ID}`는 **삭제**(🏠 Keycloak이 Refresh Token 관리). 요청 수 제한 `rl:`은 만들지 않는다(ADR-62)
- 새 키는 `{서비스}:{대상}:{id}` 형식으로 만들고 이 표에 소유를 추가한다


#### ai Valkey (`valkey-ai.cinema-data`, ai 전용 — 위 표의 Valkey와 **다른 StatefulSet**)

| 키 | TTL | 값·비고 |
| --- | --- | --- |
| `ai:exact:v2:{sha256(정규화 질문)}` | 1시간 | 정확 일치 캐시: SQL 템플릿 + 슬롯 + 경로(프리셋·NL2SQL). **결과는 캐시하지 않는다**(스냅샷에서 다시 실행). `v2`는 캐시 버전 — 저장 SQL의 뜻이 바뀌면 올리고 옛 키는 TTL로 사라진다(#140: 잔여석은 물었을 때만) |
| `ai:semcache:v2:{id}` (HASH, 인덱스 `ai_semcache_v2_idx`) | 1시간 | 의미 캐시: 슬롯을 `{time}`·`{date}`·`{theater}`·`{movie}`·`{n}`으로 바꾼 질문의 임베딩(384차원 FLOAT32, COSINE) + SQL 템플릿 + 슬롯 종류 |
| `ai:learned:v2` (HASH, 필드 = sha256(정규화 질문) 앞 24자) | 줄마다 7일(배운 때부터 — 값의 `learnedAt`을 보고 예열 루프가 지운다). 키 전체 TTL은 마지막으로 적은 때부터 7일 | 스스로 배운 말투 장부(`cache/learned.py`): LLM이 **프리셋을 골라** 답한 새 말투의 정규화 질문 + 캐시 항목(SQL 템플릿·슬롯 종류). 저장 SQL이 지금의 프리셋 SQL과 같을 때만 적고(NL2SQL은 적지 않음), 날짜 빈칸을 `:today`·`:d1~:d3`으로 바꾼 SQL은 질문에 "오늘·내일·모레"가 있을 때만 적고, 값으로 뽑지 못한 날짜 말("주말·어제·다음 주" 등 낱말 목록)이 남은 질문은 적지 않는다. 예열 루프가 캐시 TTL 절반마다 `ai:exact`·`ai:semcache`에 다시 넣는다. 최대 200줄(동시 요청이면 몇 줄 넘을 수 있음), 템플릿 질문 60자 이하만(슬롯 값은 빈칸이지만 나머지 글자는 질문 그대로라 긴 문장은 두지 않는다). 같은 말투에 다른 답이 나오면 그 줄을 지우고, 프리셋이 없어졌거나 SQL·질문 정규화 규칙이 바뀐 줄은 다시 넣을 때 지운다. 수동 초기화는 `APP_AI_CACHE_LEARN_ENABLED=false` 뒤 `DEL ai:learned:v2`(끄지 않으면 다시 배운다) |
| `ai:session:{userId}:{sessionId}` | 30분 | 후속 질문 문맥(직전 질문·SQL·경로) + 최근 답 5개가 조회한 조건 `ctx [{id, date, theater, movie, time, timeDirection}]`(문맥 이어받기 3.4.22 — 답 아래 영화 버튼이 `continueFrom`으로 그 `id`를 보낸다. 값은 날짜·극장명·영화 제목·시각(○시 이후/이전)뿐). 파드가 바뀌어도 유지. **키에 `X-User-Id`를 넣어 사용자별로 격리**한다 — 다른 사용자의 `sessionId`를 보내도 그 사용자 키에는 닿지 않는다. `sessionId`는 서버가 UUID로 발급하고, 요청의 `sessionId`가 이 사용자 키에 없으면(만료·남의 것·위조) 새 세션으로 시작한다(오류 아님) |
| `ai:pending:{userId}:{sessionId}` | **2분**(`APP_AI_SEAT_HOLD_CONFIRM_TTL`) | **기본 켜짐, 끄려면 `APP_AI_SEAT_HOLD_ENABLED=false`(3.4.19)** — 플래그가 켜져 있을 때만 쓴다. 채팅으로 좌석 잡기의 확인을 기다리는 행동(확인 ID·회차 ID·`seatIds`·좌석 이름·ai가 만든 `Idempotency-Key`·사용자 ID, 또는 회차 고르기 목록). `GETDEL`로 한 번만 꺼낸다. 사용자 토큰은 넣지 않는다 |
| `ai:held:{userId}:{sessionId}` | **선점이 남은 동안, 최대 5분**(booking이 준 `expiresAt`까지 — 선점 TTL 300초를 넘지 않는다) | 좌석 잡기 플래그가 켜져 있을 때만 쓴다. 방금 **성공한** 선점의 결과(확인 ID·사용자 ID·회차 ID·`bookingId`·좌석 이름·금액·만료 시각). 응답이 화면에 닿지 못해 같은 확인 ID가 같은 세션으로 다시 오면 선점을 다시 하지 않고, `GET /bookings/{bookingId}`로 그 예매가 아직 PENDING인지 본 뒤 같은 `HOLD_RESULT`를 준다(끝난 예매면 `HOLD_ENDED`·`ALREADY_PAID` 안내)(지우지 않고 읽는다). 사용자 토큰·`seatIds`·`Idempotency-Key`는 넣지 않는다. 실패·결과 모름(`UPSTREAM_UNAVAILABLE`)은 남기지 않는다 |
| `ai:quota:min:{userId}:{yyyyMMddHHmm}` · `ai:quota:day:{userId}:{yyyyMMdd}` | 60초 · 1일 | 사용 한도 카운터(🏠 설계 값 분당 10·하루 100으로 원복 — 런타임 계약 9-1). gateway 요청 수 제한(ADR-62)과 별개인 **ai 앱 안** 한도 |
| `ai:inflight:{userId}` | **40초** | 사용자당 동시 1건. `SET NX PX 40000`, 값은 요청마다 새 토큰. 끝나면 **값이 내 토큰일 때만** 지운다(Lua 비교 후 `DEL` — 늦게 끝난 요청이 다음 요청의 잠금을 지우지 않게). TTL 40초가 gateway 라우트 28초·요청 전체 기한 25초(`APP_AI_REQUEST_DEADLINE_SECONDS`)보다 길어 갱신 없이도 처리 중 만료되지 않는다. 파드가 죽어 못 지운 경우만 TTL로 풀린다 |
| `ai:semcheck:0~2` (HASH, 인덱스 `ai_semcheck_idx`) | 120초 | 확인용(런북 6-G-6 의미 캐시 벡터 검색 확인). `HSET`·`EXPIRE`를 `MULTI/EXEC`로 함께 걸고 실행 끝에 키·인덱스를 지운다. 앱은 쓰지 않는다 |

- "내 예매" 같은 **개인 질문은 캐시하지 않는다**(다른 사용자에게 적중 방지). 좌석 잡기 답도 캐시·세션 문맥에 남기지 않는다
- 🏠 StatefulSet 설정(`valkey.conf`, 파라미터 그룹 대신): `maxmemory-policy noeviction`, `reserved-memory-percent 50`(벡터 검색 필수 조건), TLS 끔(클러스터 안 + NetworkPolicy). `allkeys-lru`로 두면 메모리가 찰 때 한도·동시 1건 키(`ai:quota:*`·`ai:inflight:*`)도 지워져 한도를 우회할 수 있어서 **아무 키도 지우지 않는** `noeviction`으로 한다
- 그래서 **모든 `ai:*` 키에 TTL**을 단다(위 표). 의미 캐시는 앱이 최대 5,000건으로 제한(넘으면 저장하지 않음 — 1건 약 2.5KB, 합 약 13MB로 가용 메모리 약 250MB의 5%)
- 메모리가 차서 쓰기가 실패하면: 캐시 저장 실패는 **무시**(적중 안 됨과 같음), 한도·동시 1건 키 쓰기 실패는 **거부**(503 `AI_LLM_UNAVAILABLE`, `reason` `QUOTA_STORE_UNAVAILABLE`) — 한도 확인 없이 LLM을 부르지 않는다. 경보: 메모리 80%


## 5. 메시징 (🏠 ElasticMQ)

| 대상 | 이름 | 비고 |
| --- | --- | --- |
| 🏠 브로커 | ElasticMQ(SQS API 호환) `http://elasticmq.cinema-data:9324` | AWS SDK 그대로, 엔드포인트만 바꾼다. 자격 증명은 더미(`AWS_ACCESS_KEY_ID=x`) |
| 🏠 큐 이름 | `cinema-onprem-{이름}` — `notification-events`, `user-booking-events`, `ai-catalog-events`, `coupon-commands`, `payment-commands`, `booking-replies` | EKS의 `cinema-staging-*`와 같은 구조 |
| 🏠 팬아웃 | SNS 토픽 없음 → **보내는 서비스가 구독 큐마다 직접 발송**(아웃박스 행이 큐마다 따로라 행마다 다른 `eventId` — `booking.confirmed`의 알림 큐는 기존 `NOTIFICATION` 행, user 큐는 `BOOKING_EVENTS` 행) | `booking.confirmed` → `notification-events` + `user-booking-events`, `booking.canceled` → `user-booking-events`, `screening.changed`·`movie.changed` → `ai-catalog-events` (ADR-132) |
| DLQ | `{큐}-dlq`, maxReceiveCount 3 (ElasticMQ `deadLettersQueue`) | 🏠 깊이는 작은 exporter로 Prometheus에 |
| 메시지 속성 | `type`, `traceId`, `correlationId`(saga = `checkoutId`) | String |
| 본문 | envelope `{eventId, type, version, occurredAt, producer, traceId, correlationId, payload}` | `contracts/events/{type}.v1.json` |
| 보내기 | 같은 트랜잭션에 `outbox_message` 행 → 릴레이(1초) | booking·catalog·coupon·payment |
| 받기 | SQS long polling(20초), `processed_message(message_id UK)`로 한 번만 | 받는 서비스 전부. 🏠 notification은 로그만 남겨 inbox가 없다(원래 Lambda와 같은 동작) |

## 6. 오류·헤더·시간·ID·로그

| 대상 | 규칙 |
| --- | --- |
| 오류 응답 | `{ code, message, traceId, details[] }` — `details`는 **항상 배열**(없으면 `[]`), 원소 `{ field, value?, reason? }`. 화면 분기는 `code`로 한다 — 단 401 `UNAUTHORIZED`는 `details[].reason`으로 나눈다. `message`는 개발용 (`contracts/schemas/error.v1.json`) |
| 🏠 헤더 | `Authorization: Bearer {Keycloak Access Token}`, `X-User-Id`(= `sub`), `X-User-Role`(항상 `USER`), `X-User-Grade`(`NORMAL`·`VIP` — 토큰 `groups`에 `VIP`가 있으면 VIP. 외부 값은 모든 라우트에서 지우고 인증된 요청에만 붙인다), `X-Trace-Id`, `Idempotency-Key`, `X-Payment-Mock-Key`(모의 결제 허용 키 — k6·분석 Job. 🏠 `APP_PAYMENT_MOCK_OPEN=true`면 화면의 체크아웃 CARD는 키 없이 허용). 포트원 웹훅 헤더는 쓰지 않음. 외부에서 들어온 `X-User-*`·`X-Trace-Id`는 Gateway가 지우거나 덮어쓴다 |
| traceId | 소문자 16진수 **32자리**(UUID 하이픈 제거). Gateway가 요청마다 생성, 응답 헤더에도. 요청 없는 작업(만료 스캔·릴레이)은 새로 생성 |
| 시간 | DB `DATETIME(3)` **UTC**(MySQL `time_zone=UTC`, 앱 `Clock.systemUTC()`, 상태 전이 조건에 `NOW()` 대신 앱이 구한 `:now`). API·메시지는 ISO-8601 `+09:00`. `business_date`·`date` 파라미터·화면은 Asia/Seoul. 🏠 노드 시간은 호스트 chrony(NTP)로 맞춘다 — 토큰 `exp` 검증·선점 만료가 시계에 의존 |
| 🏠 ID | PK `BIGINT AUTO_INCREMENT`(Java `Long`, OpenAPI `int64`). 사용자 ID = **Keycloak `sub`**(UUID, `CHAR(36)`, `String` — Cognito `sub`과 같은 형식이라 스키마 변경 없음). holdId·paymentId·eventId = UUID v4 `CHAR(36)` |
| 금액 | 정수(원). 1석 15,000원, `amount = seatCount × 15000`. 쿠폰을 쓰면 `final = amount − floor(amount × discountRate / 100)` |
| 로그 | stdout JSON 한 줄: `timestamp`(+09:00), `level`, `service`, `traceId`, `userId`(있으면), `message`, `error`(있으면). 카드 번호·토큰·비밀번호 금지. 오류·보안 로그에는 `errorCategory`(`HTTP_UPSTREAM`·`TIMEOUT`·`AUTH`·`FORBIDDEN`·`SECURITY`·`VALIDATION`·`CONFLICT`·`INTERNAL`) — 🏠 ops-api 리포트가 Loki에서 이 값으로 나눈다. 메시지 소비 로그는 `messageType`·`correlationId` |

### 공통 오류 코드

| HTTP | code | 어디서 |
| --- | --- | --- |
| 400 | `VALIDATION_FAILED`, `SCREENING_STARTED` | 전체 / booking |
| 401 | `UNAUTHORIZED` | gateway |
| 401 | `UNAUTHORIZED` | user — 🏠 프로필은 토큰 클레임(`email`·`name`)으로 만든다. `details[].reason`: `TOKEN_REQUIRED` 토큰 없음 · `IDENTITY_MISMATCH` 토큰의 `sub`이 `X-User-Id`와 다르거나 `email` 클레임이 없음 · `TOKEN_REJECTED`는 계약에 남기지만 온프레미스에서는 생기지 않는다. 화면은 토큰 갱신 1회 뒤에도 `IDENTITY_MISMATCH`면 재로그인으로 보내지 않고 안내로 끝낸다 |
| 401 | `UNAUTHORIZED`(reason `WEBHOOK_SIGNATURE_INVALID`) | payment 웹훅 — 🏠 포트원을 쓰지 않아 웹훅 라우트가 없다(404) |
| 403 | `FORBIDDEN` | gateway·서비스 |
| 404 | `NOT_FOUND` | 전체 |
| 409 | `SEAT_UNAVAILABLE`, `ACTIVE_HOLD_EXISTS`, `BOOKING_STATE_CONFLICT`, `PAYMENT_ALREADY_REQUESTED`, `IDEMPOTENCY_KEY_CONFLICT`, `IDEMPOTENCY_IN_PROGRESS` | booking (멱등 두 코드는 coupon 발급 `POST /coupons/events/{eventId}/claim`도 같은 뜻으로 쓴다 — 4장 `coupon:idem`) |
| 409 | `PAYMENT_CONFLICT`, `PAYMENT_NOT_APPROVED` | payment (내부) |
| 500 | `INTERNAL_ERROR` | 전체 |
| 503 | `SERVICE_UNAVAILABLE` | gateway·서비스 |
| 503 | `PAYMENT_RESULT_UNKNOWN` | booking |
| 503 | `BOOKING_UNAVAILABLE`, `IDENTITY_UNAVAILABLE` | user — 🏠 `IDENTITY_UNAVAILABLE`은 외부 신원 조회가 없어 생기지 않는다(계약 하위 호환으로 남김) |
| 409 | `AI_QUERY_IN_PROGRESS` | ai — 같은 사용자의 질문이 처리 중(동시 1건) |
| 429 | `AI_QUOTA_EXCEEDED` | ai — 사용 한도 초과. `details[].reason` `PER_MINUTE`·`PER_DAY`. gateway 요청 수 제한(도입하지 않음 — Cloudflare 규칙으로 대신, ADR-129)과 다른, ai 앱 안의 비용 보호 |
| 503 | `AI_LLM_UNAVAILABLE` | ai — 🏠 LiteLLM(→ Gemini) 타임아웃·과부하·한도·서킷 열림. `details[{field: provider, value: litellm, reason}]`, `reason` `TIMEOUT`·`OVERLOADED`·`RATE_LIMITED`(Gemini 무료 한도)·`SPEND_LIMIT`(LiteLLM 가상 키 예산)·`CIRCUIT_OPEN`·`QUOTA_STORE_UNAVAILABLE`(ai Valkey에 한도를 기록하지 못함) |
| 503 | `AI_SNAPSHOT_NOT_READY` | ai — 기동 직후 SQLite 스냅샷 첫 적재 전(`APP_AI_DATA_SOURCE=db`면 첫 백필 전) |
| 409 | `CHECKOUT_IN_PROGRESS`, `CHECKOUT_NOT_READY`, `PAYMENT_PATH_CONFLICT` | booking — 체크아웃 saga(ADR-116). 동기 결제와 체크아웃을 한 예매에 섞으면 `PAYMENT_PATH_CONFLICT` |
| 403 | `COUPON_NOT_ELIGIBLE` | coupon — VIP 아님 |
| 409 | `COUPON_EVENT_NOT_OPEN`(`reason` `UPCOMING`·`CLOSED`), `COUPON_SOLD_OUT`, `COUPON_ALREADY_CLAIMED` | coupon |
| — | `COUPON_NOT_USABLE`, `PAYMENT_DECLINED`, `STEP_TIMEOUT`, `HOLD_EXPIRED` | booking 체크아웃 응답의 `failure.code`(HTTP 오류가 아니라 200 응답 안의 값). `STEP_TIMEOUT`은 돈이 움직이기 전 단계만, 결제 결과 불명은 `HOLD_EXPIRED`(`reason` `PAYMENT_RESULT_UNKNOWN`). coupon 거절 `reason`은 `NOT_OWNER`·`NOT_ISSUED`·`EXPIRED`·`ALREADY_RELEASED`. `COUPON_NOT_USABLE`은 `state` `COUPON_REJECTED`와 함께 온다 — 예매는 그대로라 화면은 남은 선점 시간 안에 쿠폰을 다시 고르거나 쿠폰 없이 결제하게 한다. 11/24: `PAYMENT_DECLINED`가 `state` `PAYMENT_RETRYABLE`과 함께 오면(포트원 FAILED 확인, 플래그 `APP_CHECKOUT_PAYMENT_RETRY_ENABLED`) 예매·좌석이 그대로라 다시 결제할 수 있다. 다시 시작이 예매당 3회를 넘으면 `POST …/checkout`이 409 `BOOKING_STATE_CONFLICT`(`details[].reason` `RETRY_LIMIT`) |
| 413 | `PAYLOAD_TOO_LARGE` | gateway — 요청 본문 64KB 초과(ADR-124) |
| 400 | `SERVICE_NOT_STOPPABLE` | ops-api — 정지/가동 대상이 아님 |
| 409 | `ROLLOUT_IN_PROGRESS` | ops-api — booking·gateway 블루/그린 진행 중 |
| 503 | `REPORT_UNAVAILABLE` | ops-api — 🏠 Loki 조회 실패 |

새 코드는 이 표와 해당 OpenAPI 응답 `description`에 함께 추가한다. ai 코드는 `services/ai` 안에서 정의하고 `libs/`의 `CommonResponseCode`는 바꾸지 않는다(Python이라 `libs/`를 쓰지 않음). 형식은 `error.v1.json` 그대로


## 7. 메트릭

- 이름 `{service}_{대상}_{단위}`, 라벨은 `result`·`route` 등 값 종류가 적은 것만(사용자 ID·좌석 ID 금지)
- 필수 메트릭과 라벨 값은 `docs/service-runtime-contract.md` 5장
- ai(Python)도 HTTP 지표는 `http_server_requests_seconds_*{application="ai",uri,status,method}` 이름으로 낸다(기록 규칙·신호등 공용). AI 지표는 `ai_*`(5장)


## 8. 환경변수·설정·Secret

| 구분 | 규칙 | 예 |
| --- | --- | --- |
| Spring 표준 | 바인딩 이름 그대로 | `SPRING_DATASOURCE_URL`, `SPRING_DATA_REDIS_HOST` |
| 앱 고유 | `APP_` | `APP_SEAT_HOLD_TTL_SECONDS=300` |
| 다른 서비스 주소·타임아웃 | `APP_SERVICES_{NAME}_URL`, `_CONNECT_TIMEOUT`, `_READ_TIMEOUT` | `APP_SERVICES_PAYMENT_URL=http://payment:8080` |
| 🏠 인증 | **`APP_OIDC_ISSUER_URI`·`APP_OIDC_CLIENT_ID`** (gateway·ops-api 공통, 앱 설정 `app.oidc.*`). 값: `https://auth.{도메인}/realms/seatsac` · `seatsac-web`. JWKS는 클러스터 안 주소(`APP_OIDC_JWKS_URI=http://keycloak.cinema-data:8080/realms/seatsac/protocol/openid-connect/certs`)로 받는다. 옛 `APP_COGNITO_*`는 읽지 않는다 | — |
| 🏠 메시징 자격 증명 | AWS SDK 표준 이름에 더미 값: `AWS_REGION=ap-northeast-2`·`AWS_ACCESS_KEY_ID=x`·`AWS_SECRET_ACCESS_KEY=x`(ElasticMQ는 검사하지 않음). Pod Identity 없음 | — |
| 🏠 frontend | 빌드 때 `VITE_`(공개 값만): `VITE_API_BASE_URL=/api`, `VITE_OIDC_AUTHORITY=https://auth.{도메인}/realms/seatsac`, `VITE_OIDC_CLIENT_ID=seatsac-web`. 리디렉션은 `window.location.origin + /callback` | — |
| 🏠 K8s Secret | `{service}-secrets`(앱), `{service}-migrator-secrets`(Flyway Job만) — **SealedSecret**으로 gitops에 암호문만(ADR-133). 이름·키는 EKS와 같다 | `booking-secrets` |
| 🏠 ConfigMap | `{service}-config`(gitops, 엔드포인트는 `${키}`만), `cinema-infra-endpoints`(🏠 Terraform 대신 gitops `overlays/onprem/common`에 평문 — 클러스터 안 주소라 공개해도 된다. 키는 런타임 계약 3장) | `${DB_HOST_BOOKING}` |
| 프로필 | 🏠 `local`, `onprem` | `SPRING_PROFILES_ACTIVE=onprem` |
| ai(Python) | `APP_AI_*`(pydantic-settings), `cinema-infra-endpoints` 키는 이름 그대로 읽음, `APP_ENV=local\|onprem`. 🏠 LLM: `APP_AI_LLM_BASE_URL=http://litellm.cinema-data:4000`, `APP_AI_MODEL=seatsac-chat`(LiteLLM 별칭 → Gemini), 키 `APP_AI_LLM_API_KEY`(LiteLLM 가상 키, Secret `ai-secrets`) | — |
| ops-api(Python) | `OPS_*`, 엔드포인트 키는 이름 그대로 | `OPS_LOKI_URL` |
| 🏠 Gemini API 키 | **LiteLLM Secret `litellm-secrets`에만**(`GEMINI_API_KEY`). ai는 진짜 키를 모른다. 로컬은 `infra/compose/.env`(커밋 금지) | — |

> `VITE_`에 비밀 값 금지. 🏠 비밀 값은 Git에 평문으로 두지 않는다 — SealedSecret 암호문만. Sealed Secrets 컨트롤러 개인 키는 호스트 밖(비공개 백업)에만.

## 9. 🏠 K8s·플랫폼 리소스 이름

| 대상 | 규칙 | 예 |
| --- | --- | --- |
| 공통 접두사 / 환경 | `cinema` / `onprem` | — |
| 앱 namespace | `cinema-onprem` | — |
| 데이터 namespace | `cinema-data` | MySQL·Valkey 2·ElasticMQ·Keycloak·LiteLLM |
| 플랫폼 namespace | 도구 기본값 | `argocd`, `argo-rollouts`, `monitoring`, `envoy-gateway-system`, `metallb-system`, `sealed-secrets`, `cert-manager`, `cloudflared` |
| VM·노드 | `cp-1`, `worker-1`, `worker-2` | 노드 라벨 `topology.kubernetes.io/zone={노드 이름}`(topologySpread용) |
| 내부 도메인 | `*.seatsac.internal`(호스트 dnsmasq) | `registry.seatsac.internal`, `git.seatsac.internal` |
| 이미지 | `registry.seatsac.internal/cinema/{service}:{sha7}`(Zot), 태그는 git SHA 7자리, 불변 | `cinema/booking:3f9a1c2` |
| K8s 리소스 | `{service}`, Rollout 미리보기 Service `{service}-preview`, Flyway Job `{service}-flyway` | `booking-preview` |
| 공통 라벨 | `app.kubernetes.io/name={service}`, `app.kubernetes.io/part-of=cinema` | — |
| Service 포트 이름 | `http` (8080) | — |
| ArgoCD Application | `cinema-{service}`, 플랫폼은 도구 이름 | `cinema-booking`, `envoy-gateway` |
| Keycloak | realm `seatsac`, 공개 클라이언트 `seatsac-web`(코드 + PKCE), 그룹 `VIP`(쿠폰 대상)·`ADMIN`(관리자 `/ops`) | — |

EKS 시절 AWS 리소스 이름(`cinema-staging-*`, ECR, Pod Identity 역할, Lambda, S3)은 [`legacy-eks/conventions.md`](legacy-eks/conventions.md) 9장.

## 10. Git

`docs/repo-workflow.md` (레포·브랜치·커밋·PR·CI).

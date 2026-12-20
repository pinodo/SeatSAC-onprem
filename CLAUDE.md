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

# 1. 네이밍·공통 규약 (`docs/conventions.md`)

> 기준 2026-12-18 · 🏠 온프레미스 폐쇄망 전환(ADR-127~138). EKS 시절 원본은 [`docs/legacy-eks/conventions.md`](legacy-eks/conventions.md).
> 범위: 서비스 9개(gateway·catalog·booking·user·payment·coupon·ai·ops-api + 🏠 notification) + frontend.
> 표시: 🏠 = 온프레미스에서 바뀐 행. 표시가 없는 행은 EKS 시절 규칙 그대로다. 이 문서가 노션과 다르면 이 문서를 따르고, 바꿀 때는 PR로 고친다.

---

### 1. 서비스·포트·경로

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

### 2. 코드·API 이름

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

### 3. 데이터베이스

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

### 4. Valkey 키·채널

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


##### ai Valkey (`valkey-ai.cinema-data`, ai 전용 — 위 표의 Valkey와 **다른 StatefulSet**)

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


### 5. 메시징 (🏠 ElasticMQ)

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

### 6. 오류·헤더·시간·ID·로그

| 대상 | 규칙 |
| --- | --- |
| 오류 응답 | `{ code, message, traceId, details[] }` — `details`는 **항상 배열**(없으면 `[]`), 원소 `{ field, value?, reason? }`. 화면 분기는 `code`로 한다 — 단 401 `UNAUTHORIZED`는 `details[].reason`으로 나눈다. `message`는 개발용 (`contracts/schemas/error.v1.json`) |
| 🏠 헤더 | `Authorization: Bearer {Keycloak Access Token}`, `X-User-Id`(= `sub`), `X-User-Role`(항상 `USER`), `X-User-Grade`(`NORMAL`·`VIP` — 토큰 `groups`에 `VIP`가 있으면 VIP. 외부 값은 모든 라우트에서 지우고 인증된 요청에만 붙인다), `X-Trace-Id`, `Idempotency-Key`, `X-Payment-Mock-Key`(모의 결제 허용 키 — k6·분석 Job. 🏠 `APP_PAYMENT_MOCK_OPEN=true`면 화면의 체크아웃 CARD는 키 없이 허용). 포트원 웹훅 헤더는 쓰지 않음. 외부에서 들어온 `X-User-*`·`X-Trace-Id`는 Gateway가 지우거나 덮어쓴다 |
| traceId | 소문자 16진수 **32자리**(UUID 하이픈 제거). Gateway가 요청마다 생성, 응답 헤더에도. 요청 없는 작업(만료 스캔·릴레이)은 새로 생성 |
| 시간 | DB `DATETIME(3)` **UTC**(MySQL `time_zone=UTC`, 앱 `Clock.systemUTC()`, 상태 전이 조건에 `NOW()` 대신 앱이 구한 `:now`). API·메시지는 ISO-8601 `+09:00`. `business_date`·`date` 파라미터·화면은 Asia/Seoul. 🏠 노드 시간은 호스트 chrony(NTP)로 맞춘다 — 토큰 `exp` 검증·선점 만료가 시계에 의존 |
| 🏠 ID | PK `BIGINT AUTO_INCREMENT`(Java `Long`, OpenAPI `int64`). 사용자 ID = **Keycloak `sub`**(UUID, `CHAR(36)`, `String` — Cognito `sub`과 같은 형식이라 스키마 변경 없음). holdId·paymentId·eventId = UUID v4 `CHAR(36)` |
| 금액 | 정수(원). 1석 15,000원, `amount = seatCount × 15000`. 쿠폰을 쓰면 `final = amount − floor(amount × discountRate / 100)` |
| 로그 | stdout JSON 한 줄: `timestamp`(+09:00), `level`, `service`, `traceId`, `userId`(있으면), `message`, `error`(있으면). 카드 번호·토큰·비밀번호 금지. 오류·보안 로그에는 `errorCategory`(`HTTP_UPSTREAM`·`TIMEOUT`·`AUTH`·`FORBIDDEN`·`SECURITY`·`VALIDATION`·`CONFLICT`·`INTERNAL`) — 🏠 ops-api 리포트가 Loki에서 이 값으로 나눈다. 메시지 소비 로그는 `messageType`·`correlationId` |

#### 공통 오류 코드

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


### 7. 메트릭

- 이름 `{service}_{대상}_{단위}`, 라벨은 `result`·`route` 등 값 종류가 적은 것만(사용자 ID·좌석 ID 금지)
- 필수 메트릭과 라벨 값은 `docs/service-runtime-contract.md` 5장
- ai(Python)도 HTTP 지표는 `http_server_requests_seconds_*{application="ai",uri,status,method}` 이름으로 낸다(기록 규칙·신호등 공용). AI 지표는 `ai_*`(5장)


### 8. 환경변수·설정·Secret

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

### 9. 🏠 K8s·플랫폼 리소스 이름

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

### 10. Git

`docs/repo-workflow.md` (레포·브랜치·커밋·PR·CI).

---

# 2. 서비스 계약 (`docs/contracts.md`)

> 기준 2026-12-18 · 🏠 온프레미스 폐쇄망 전환. 원본은 `contracts/` 파일이고 이 문서는 목록과 확정 결정만 담는다. 파일과 이 문서가 다르면 **파일이 맞다**.
> 근거: 노션 「API 명세서 v3.0 (온프레미스)」. EKS 시절 원본은 [`legacy-eks/contracts.md`](legacy-eks/contracts.md).
> **원칙은 그대로 하위 호환(추가만)**: 온프레미스로 옮기며 지운 엔드포인트·필드는 없다. 쓰지 않는 것은 「쓰지 않음」으로 표시한다. 🏠 = 온프레미스에서 바뀐 곳.

---

### 0. 한눈에

| 서비스 | 외부 | 내부 | 온프레미스 변화 |
| --- | --- | --- | --- |
| catalog | 6 | 3 | 없음 |
| booking | 11 | 2 | 🏠 체크아웃 `CARD`를 화면에서도 허용(플래그 `APP_PAYMENT_MOCK_OPEN`) — 설명만 |
| user | 5 | 0 | 🏠 오류 `TOKEN_REJECTED`·`IDENTITY_UNAVAILABLE`은 생기지 않음(계약에는 남김) |
| payment | 1 | 4 | 🏠 포트원 웹훅 쓰지 않음(라우트 꺼짐 → 404) |
| coupon | 3 | 2 | 없음 |
| ai | 2 | 1 | 🏠 `AI_LLM_UNAVAILABLE` `details[].value` = `litellm`(예시만) |
| ops-api | 9 → **10** | 0 | 🏠 리포트 CSV 직접 내려받기 `GET /ops/reports/errors/{queryId}/csv` 추가 |
| **합계** | **38** | **12** | 메시지 19종 모양 그대로(경로만 ElasticMQ 큐) |

### 1. 파일

| 파일 | 내용 |
| --- | --- |
| `openapi/{catalog,booking,payment,user,coupon,ai,ops}.openapi.yaml` | 외부 API |
| `openapi/internal/{catalog,booking,payment,coupon,ai}.internal.openapi.yaml` | 내부 API |
| `openapi/examples/**` | 응답 예시 = 서비스 테스트 fixture (`{ summary, value }`) |
| `events/*.v1.json` | 좌석 이벤트 1 · 이벤트 4(`booking.confirmed`·`booking.canceled`·`screening.changed`·`movie.changed`) · saga 명령·결과 |
| `schemas/error.v1.json` | 공통 오류 응답 |
| `tools/check.sh` · `redocly.yaml` | 계약 CI(lint · 스키마·예시 · 하위 호환) |

담당은 1인(김종식). 원래 담당(참고)은 `legacy-eks/contracts.md` 1장.

### 2. API 목록

#### 🏠 온프레미스에서 바뀐 것 (API 명세서 v3.0)

| 항목 | 내용 |
| --- | --- |
| 기본 주소 | `https://{도메인}` → Cloudflare → 터널 → Envoy Gateway. `/api/*` → gateway, `/ops/*` → ops-api(Cloudflare Access 통과 뒤), `/*` → frontend. Keycloak `auth.{도메인}` |
| 인증 | `Authorization: Bearer {Keycloak Access Token}`(코드 + PKCE). gateway가 JWKS로 검증(`iss`·`azp`·`typ`·`exp`) → `X-User-Id`(= `sub`) · `X-User-Role`(`USER`) · `X-User-Grade`(`groups` ∋ `VIP`) |
| 관리자 | `/ops/**`만, ops-api가 토큰을 직접 검증하고 `groups`에 `ADMIN` 필요 |
| 체크아웃 `CARD` | `POST /bookings/{id}/checkout`의 `method: CARD`는 `X-Payment-Mock-Key`가 필요했다. `APP_PAYMENT_MOCK_OPEN=true`면 키 없이 허용(요청 모양 그대로). 꺼져 있으면 지금처럼 400 `VALIDATION_FAILED`(`MOCK_NOT_ALLOWED`). 흐름 `STARTED` → (`COUPON_RESERVING`) → `CHARGING` → `CONFIRMED`·`FAILED`·`PAYMENT_RETRYABLE`, `payment.portone`은 `null` |
| `POST …/checkout/confirm` · `POST …/payments` | TOSSPAY 전용이라 쓰지 않음(각각 409 `CHECKOUT_NOT_READY` · 503 포트원 비활성) |
| `POST /webhooks/portone` | 쓰지 않음(`APP_PORTONE_ENABLED=false` → 라우트 없음, 404) |
| `GET /users/me` | 프로필은 토큰 클레임(`email`·`name`)으로 만든다. 클레임이 없으면 401 `IDENTITY_MISMATCH` |
| ai `llm` 필드 | 모양 그대로. Gemini에서는 `cacheReadTokens`·`cacheWriteTokens`가 0 |
| ai 429 `AI_QUOTA_EXCEEDED` | 한도 값은 설계 값 `10/min`·`100/day` |
| `GET /ops/services` | `nodes[].zone` = VM 이름(`worker-1` 등), `nodes[].capacityType` = `null` |
| `GET /ops/reports/errors?date` · `…/{queryId}` | 응답 모양 그대로. `downloadUrl`이 S3 presigned 주소 대신 아래 CSV 주소. 날짜는 Loki 보존(7일) 안, `503 REPORT_UNAVAILABLE` = Loki 조회 실패 |
| **새 API** `GET /ops/reports/errors/{queryId}/csv` | 200 `text/csv`(열 `timestamp, service, level, errorCategory, status, path, traceId, message`). ops-api 메모리에 5분 보관, 지나면 404 → 화면이 처음부터 다시 |
| payment 내부 `verify`·`cancel` | 포트원 경로는 503 `PORTONE_DISABLED`·409 `NOT_VERIFIABLE`(MOCK)로 끝난다. CARD 결제 취소는 MOCK 취소로 그대로 |
| gateway 요청 수 제한 | 재도입하지 않는다 — Cloudflare 규칙으로 대신 |

#### 2-1. 외부 (`/api` 접두사, Gateway StripPrefix)

| 인증 | 메서드·경로 | 기능 ID | 비고 |
| --- | --- | --- | --- |
| 없음 | `GET /movies` | CAT-01 | 페이징 |
| 없음 | `GET /movies/{movieId}` | CAT-02 | TMDB 메타 |
| 없음 | `GET /theaters` | CAT-03 | `{items}` |
| 없음 | `GET /screenings?date&theaterId&movieId` | CAT-03 | `{items}`, `remainingSeatsSource` |
| 없음 | `GET /screenings/{screeningId}` | CAT-03 | |
| 없음 | `GET /auditoriums/{auditoriumId}/layout?version` | CAT-04 | 좌석 상태 없음 |
| 없음 | `GET /screenings/{screeningId}/seats` | BKG-01 | **booking**, Gateway 1순위 라우트 |
| 없음 | `GET /screenings/{screeningId}/seats/stream` | BKG-05 | SSE, **booking** |
| USER | `POST /seats/hold` | BKG-02 | `Idempotency-Key` 필수 |
| USER | `GET /bookings/{bookingId}` | — | 결제 결과 재확인 |
| USER | `DELETE /bookings/{bookingId}/hold` | BKG-03 | |
| USER | `POST /bookings/{bookingId}/payments` | BKG-10 | `Idempotency-Key` 필수. TOSSPAY 결제 준비(paymentId + 포트원 결제창 값), ADR-112 |
| USER | `POST /bookings/{bookingId}/pay` | BKG-10 | `Idempotency-Key` 필수, 거절도 200. `method` TOSSPAY(완료 확인)·CARD(모의, `X-Payment-Mock-Key`가 맞을 때만 — k6·분석 Job) |
| 없음(서명) | `POST /webhooks/portone` | PAY-05 | 포트원 웹훅. Standard Webhooks 서명, 본문 불신 → 단건 조회 재검증 — 🏠 쓰지 않음(라우트 꺼짐) |
| USER | `POST /bookings/{bookingId}/cancel` | BKG-07 | |
| USER | `POST /bookings/{bookingId}/checkout` | BKG-10 | **체크아웃 saga**(ADR-116). `Idempotency-Key` 필수, `{method: TOSSPAY\|CARD, couponIssueId?}` → 202 `{checkoutId, state, pollAfterMs}`. 플래그 `APP_CHECKOUT_SAGA_ENABLED`(기본 `false` → 404). 한 예매에 동기 결제와 섞으면 409 `PAYMENT_PATH_CONFLICT` |
| USER | `GET /bookings/{bookingId}/checkout` | BKG-10 | polling(1초, 최대 30초). `state` STARTED → COUPON_RESERVING → PAYMENT_PREPARING → READY_TO_PAY(포트원 결제창 값) → VERIFYING → CONFIRMED / COMPENSATING → FAILED / EXPIRED, / COUPON_REJECTED(쿠폰만 거절 — 예매·좌석은 그대로, 최초 선점 5분 안에 다른 쿠폰이나 쿠폰 없이 `POST …/checkout`을 새 `Idempotency-Key`로 다시). CARD는 결제 준비 없이 CHARGING. `amount {original, discount, final}`, `failure {code, reason}`. 결제 결과 불명(`CHARGING`·`VERIFYING`)은 보상하지 않고 재확인, ~~선점 만료까지 모르면 EXPIRED~~ ~~선점 만료 뒤에는 예매 상태를 따라 닫힌다(기존 만료 처리가 유예 2분 뒤 payment 결과로 정함 — 결과 불명이면 대략 7~9분)~~ 11/24(#176): **선점 5분에 예매를 바로 EXPIRED**(유예 2분·payment 조회 없음), saga도 EXPIRED + `refundNotice`(`WILL_REFUND_IF_PAID` 결제 여부 모름 · `REFUND_IN_PROGRESS` 만료 뒤 승인 확인 · null 결제 없음) — 환불은 payment가 맡는다(`payment.release-requested`). PAYMENT_RETRYABLE(포트원 FAILED 확인 — 예매·좌석 유지, 새 `Idempotency-Key`로 다시 결제, 예매당 3회, 플래그 `APP_CHECKOUT_PAYMENT_RETRY_ENABLED` 기본 `false`). 응답 `attempt`·`retryable`. 진행 중이면 `DELETE /bookings/{id}/hold`도 409 `CHECKOUT_IN_PROGRESS`(COUPON_REJECTED·PAYMENT_RETRYABLE은 끝난 상태라 해제 허용), `GET /bookings/{id}`에 `checkout {checkoutId, state}` 추가(saga 예매는 payment를 조회하지 않는다) |
| USER | `POST /bookings/{bookingId}/checkout/confirm` | BKG-10 | 결제창이 닫힌 뒤 `{paymentId}` → 202. `READY_TO_PAY`가 아니면 409 `CHECKOUT_NOT_READY` |
| USER | `GET /coupons/events/current` | CPN-01 | **coupon**, `{eventId, title, discountRate, startsAt, endsAt, totalQuantity, remainingQuantity, eligibleGrade, state, myIssue}` — NORMAL 사용자도 200(화면이 「VIP 전용」 안내) |
| USER | `POST /coupons/events/{eventId}/claim` | CPN-02 | VIP만(`X-User-Grade`), 선착순, `Idempotency-Key` 필수 → 201. 403 `COUPON_NOT_ELIGIBLE`, 409 `COUPON_SOLD_OUT`·`COUPON_ALREADY_CLAIMED`·`COUPON_EVENT_NOT_OPEN` |
| USER | `GET /coupons/me` | CPN-03 | `{items}` |
| ADMIN | `/ops/**` 10개 | OPS-20~24 | **ops-api**, gateway 라우트 아님(🏠 Cloudflare Access → Envoy Gateway HTTPRoute `/ops`). ops-api가 Keycloak 토큰의 `groups` ∋ `ADMIN` 확인. 목록은 API 명세서 v3.0 |
| USER | `GET /users/me`, `PATCH /users/me` | — | 첫 호출 때 프로필 생성. 응답에 `grade`(`X-User-Grade`, 저장 안 함) |
| USER | `GET /users/me/bookings` | USR-04 | 페이징. `APP_BOOKING_HISTORY_MODE=local`이면 `booking_history` 복제본(응답 모양 그대로) |
| USER | `GET /users/me/preferences`, `PUT /users/me/preferences` | USR-05 | |
| USER | `POST /ai/chat` | AI-01 | **ai**, 플래그 `APP_AI_ENABLED` 꺼지면 404(gateway, 유효한 토큰으로 인증됐을 때 — 토큰이 없거나 잘못되면 인증이 라우팅보다 먼저라 401). `{message 1~300자, sessionId?, continueFrom?}` → `{sessionId, answer, path, columns, rows, screeningIds, rowCount, truncated, sql, presetId, context, asOf, llm, latencyMs, rejection, choices, cache, seatHold}` — 모든 필드가 항상 있고 해당 없으면 null. `screeningIds`는 `rows`와 같은 순서의 회차 ID(행 하나가 회차 하나일 때만, 집계 결과는 null) — 화면이 좌석 선택 화면 링크를 만든다(ai는 화면 경로를 만들지 않음). `cache {entryId, stored, similarity}`는 이 답과 이어진 캐시 항목(`stored: true` = LLM이 답하고 저장함, `false` = 그 항목에서 나온 답, `similarity`는 `CACHE_SEMANTIC`일 때만 0~1) — 데모 화면이 같은 대화에서 `entryId`가 같은 두 답을 짝지어 실제로 아낀 토큰·시간을 보여 준다(`entryId`는 ai 파드가 다시 뜨면 바뀐다). 저장하지 않은 답은 null이고 질문 글자는 싣지 않는다. `path` `CACHE_EXACT`·`CACHE_SEMANTIC`·`PRESET`·`NL2SQL`·`MY_BOOKINGS`·`REJECTED`·`OUT_OF_SCOPE`·`CLARIFY`(+ 좌석 잡기 플래그 `APP_AI_SEAT_HOLD_ENABLED`(기본 켜짐)가 켜져 있을 때만 `HOLD_CONFIRM`·`HOLD_RESULT`·`HOLD_GUIDE`, `seatHold {screeningId, bookingId, seatLabels, amount, expiresAt, confirmExpiresAt, reason}` — 그 밖은 null). `sessionId`는 서버가 발급하며, 이 사용자의 세션이 아니면 새 세션으로 시작한다. **문맥 이어받기(3.4.22)**: `context {id, date, theater, movie, time, timeDirection, label, inherited}`는 그 답이 실제로 조회한 조건(실행한 SQL에서 하나로 확정된 값만, 없으면 null. `time` 'HH:MM'·`timeDirection` `after`·`before`는 「○시 이후/이전」 하나일 때만 — 시각 범위 두 개·`start_hour` 표현·심야/조조 같은 고정 범위가 있는 답은 `context`가 null). 화면은 답 아래 영화 버튼을 누를 때 그 답의 `context.id`를 `continueFrom`으로 보내고, ai는 그 날짜·극장·시각에 고른 영화를 더해 LLM 없이 실행한다(`inherited`에 이어받은 칸 — 화면은 「`label` 기준」·「조건 지우기」 표시). 모르는·만료된 `continueFrom`은 오류 없이 무시(`inherited` 빈 배열), `continueFrom` 없는 직접 친 질문은 이어받지 않는다. SQL 거부·범위 밖·되묻기도 **200**(`REJECTED`는 `rejection {reason, message, object?}`, `CLARIFY`는 `choices [{label, message}]` 버튼 0~7개 — 누르면 `message`를 같은 `sessionId`로 보낸다). 409 `AI_QUERY_IN_PROGRESS` · 429 `AI_QUOTA_EXCEEDED`(`Retry-After`, `details[{field: quota, value: 10/min·100/day, reason: PER_MINUTE·PER_DAY}]`) · 503 `AI_LLM_UNAVAILABLE`(`details[{field: provider, value: litellm, reason}]`)·`AI_SNAPSHOT_NOT_READY`·`SERVICE_UNAVAILABLE`(내 예매 공개 API 실패 `upstream: user`, 또는 ai 파드 없음). `Idempotency-Key` 없음(조회 전용. 좌석 잡기에서도 화면은 보내지 않는다 — ai가 확인 요청 때 만든 키로 `POST /seats/hold`를 부른다) |
| USER | `GET /ai/presets` | AI-04 | **ai**, 추천 질문 목록 `{items:[{presetId, title, example}]}` — 버튼을 누르면 화면이 빈칸(시각·개수는 입력창에서 고치기, 극장·영화·날짜·등급은 고르는 버튼)을 사용자가 정하게 한 뒤 질문 문장을 `POST /ai/chat`의 `message`로 보낸다. 빈칸이 없는 질문과 화면이 모르는 프리셋은 `example`을 그대로. 화면은 **챗봇 창을 열 때** 이 API를 불러(로그인·메인 진입 때 자동 호출 없음 — 런북 6-G-5) 404면 「준비 중」 안내 뒤 챗봇 버튼 숨김, 503이면 비활성 안내 |

#### 2-2. 내부 (`http://{service}:8080/internal/**`)

| 호출 | API | 타임아웃 | 실패 시 |
| --- | --- | --- | --- |
| booking → catalog | `GET /internal/screenings/{id}` | 1초 / 3초 | 선점·취소 503 |
| user → catalog | `POST /internal/screenings/summaries` (최대 100) | 1초 / 3초 | `screening: null` |
| user → catalog | `GET /internal/theaters?ids=` (최대 10) | 1초 / 3초 | 극장 검증 생략 |
| user → booking | `GET /internal/bookings?userId&status&page&size` | 1초 / 3초 | 503 `BOOKING_UNAVAILABLE` |
| catalog → booking | `GET /internal/screenings/seat-counts?ids=` (최대 100) | **300ms** 전체 | `remainingSeatsSource: TOTAL` |
| booking → payment | `POST /internal/payments` | 1초 / 3초, 타임아웃·연결 오류만 같은 paymentId로 1회 재시도 → 조회 | 503 `PAYMENT_RESULT_UNKNOWN` |
| booking → payment | `GET /internal/payments/{id}` | 1초 / 3초 | 결과 미확인 |
| booking → payment | `POST /internal/payments/{id}/verify` | **1초 / 10초**(`APP_SERVICES_PAYMENT_PG_READ_TIMEOUT` — 안에서 포트원을 부른다), 재호출 없음 | 503 `PAYMENT_RESULT_UNKNOWN` (TOSSPAY 완료 확인 — 화면의 `GET /bookings/{id}` 재조회가 verify를 다시 부른다) |
| booking → payment | `POST /internal/payments/{id}/cancel` `{reason}` | **1초 / 10초**(같은 설정 — PORTONE은 포트원 취소 + 대조) | 503 (화면 재시도) |
| ops-api → coupon | `POST /internal/coupon-events`, `GET /internal/coupon-events` | 1초 / 3초 | 관리자 화면 오류 표시 |
| ops-api → ai | `GET /internal/ai/unmet-demand/stats?from&to&limit` | 1초 / 3초 | 관리자 화면 「통계 없음」 |
| payment → 포트원 | `GET /payments/{id}` · `POST /payments/{id}/cancel` (`api.portone.io`) | 1초 / 3초, GET만 1회 재호출(최대 약 8초 < booking 10초 < gateway 15초), 서킷 `portone` | verify·cancel 503 `SERVICE_UNAVAILABLE`(PORTONE_UNAVAILABLE) — 🏠 쓰지 않음(`APP_PORTONE_ENABLED=false`) |

공통: 재시도 없음(위 1건 제외), Resilience4j 서킷(실패율 50%·10초), 호출 깊이 1(예외: booking → payment → 포트원, ADR-112 — 위 시간 예산), `X-Trace-Id`·`X-User-Id` 전달.

saga 명령·결과는 HTTP가 아니라 SQS다(위 표에 없음, 26장). 동기 내부 호출은 지우지 않는다 — 비동기 경로가 꺼져 있거나(플래그) 복제본에 없을 때의 대체 경로로 남긴다(ADR-116).

ai는 내부 API를 부르지 않는다. 공개 API(`GET /movies`·`/movies/{id}`·`/theaters`·`/screenings`, 사용자 토큰으로 `GET /users/me/bookings`)를 🏠 클러스터 안 gateway 주소(`PUBLIC_API_BASE_URL`)로 호출한다(ADR-84). 기존 계약 변경 없음.

채팅으로 좌석 잡기(ai 플래그 `APP_AI_SEAT_HOLD_ENABLED` 기본 `true` — `false`로 끈다, 3.4.19 — ADR 번호는 노션 등록 후 확정): 켜져 있을 때 ai가 공개 API를 4개 더 부른다 — `GET /screenings/{screeningId}/seats` · `GET /auditoriums/{auditoriumId}/layout`(인증 없음, 좌석 이름 → `seatId`), 그리고 **사용자가 확인 버튼을 누른 뒤에만** `POST /seats/hold`(요청의 `Authorization` 그대로 + ai가 만든 `Idempotency-Key`, 시간 초과·연결 오류 시 같은 키로 1회 재시도). ai가 쓰기 API를 부르는 유일한 경우다. 네 번째는 선점에 성공한 그 확인이 다시 왔을 때만 부르는 `GET /bookings/{bookingId}`(요청의 `Authorization` 그대로, 읽기 — 단 booking이 응답 전에 결제 결과를 반영할 수 있다, `booking.openapi.yaml`). booking·catalog 계약은 바뀌지 않는다.


🏠 추가: `GET /ops/reports/errors/{queryId}/csv` (ADMIN, OPS-22) — 위 표.

#### 2-3. 🏠 메시지 경로

| 구분 | type | EKS | 온프레미스 |
| --- | --- | --- | --- |
| 이벤트 | `booking.confirmed` | SQS `notification-events` + SNS `booking-events` → `user-booking-events` | ElasticMQ `cinema-onprem-notification-events` + `cinema-onprem-user-booking-events`에 **각각 직접 발송** — 알림 큐는 기존 `NOTIFICATION` 아웃박스 행, user 큐는 `BOOKING_EVENTS` 행(행마다 다른 `eventId`) |
| 이벤트 | `booking.canceled` | SNS → user | `cinema-onprem-user-booking-events` 직접 |
| 이벤트 | `screening.changed` · `movie.changed` | SNS `catalog-events` → `ai-catalog-events` | `cinema-onprem-ai-catalog-events` 직접 |
| 명령·결과 | coupon·payment | SQS `*-commands` · `booking-replies` | 같은 이름, 접두사만 `cinema-onprem-` |
| DLQ | 큐마다 `-dlq`, maxReceiveCount 3 | | ElasticMQ `deadLettersQueue`로 같게 |

메시지 속성(`type`·`traceId`·`correlationId`)과 본문은 raw delivery와 같아 소비자 코드는 바뀌지 않는다.

### 3. 확정 결정

| # | 항목 | 결정 | 근거 |
| --- | --- | --- | --- |
| 1 | OpenAPI 버전 | **3.1.0** (error·이벤트 스키마를 JSON Schema 그대로 `$ref`) | 2.2.7 |
| 2 | userId | 🏠 Keycloak `sub` 문자열(`format: uuid`), DB `CHAR(36)` | ADR-37, ERD 6차 |
| 3 | 프로필 email·name | ~~user가 Access Token으로 Cognito `GetUser`~~ 🏠 Keycloak 토큰 클레임(`email`·`name`) — 21번. `TOKEN_REJECTED`·`IDENTITY_UNAVAILABLE`은 계약에 남지만 생기지 않는다 | 2.2.4 v0.3, ADR-54 → ADR-130 |
| 4 | `GET /internal/theaters` | **만든다** (USR-05 극장 검증, Catalog 실패 시 검증 생략) | API 명세서 10장 #6 |
| 5 | 범위 | 위 29개 + ai 외부 2개 = 31개(관리자 API 3개는 11/14 삭제 — 구현된 적 없음 · ADR-112: 결제 준비·포트원 웹훅 외부 2개, verify 내부 1개 추가). gateway 요청 수 제한(429)은 없음 — ai의 429 `AI_QUOTA_EXCEEDED`는 ai 앱 안 비용 보호 | ADR-62·82 |
| 6 | booking.confirmed v1 payload | `screeningId`·`seatCount`·`confirmedAt` **필수** (발행자 booking 하나, 구현 전) | API 명세서 9-2, ADR-55 |
| 7 | traceId 형식 | 스키마에 `pattern: ^[0-9a-f]{32}$` (오류·좌석 이벤트·알림 공통), 오류의 traceId는 null 불가 | GW-03 10/21, ADR-55 |
| 8 | 오류 `details` | **항상 배열**(필수, 없으면 `[]`), 원소 `{field, value?, reason?}` | 2.2.4 v0.3, API 명세서 1-4 |
| 9 | 페이징 없는 목록 | `{items}` (`/theaters`, `/screenings`, 내부 summaries·theaters·seat-counts) | 2.2.4 D8, ADR-54 |
| 10 | 내부 회차 API의 좌석 ID | **삭제**. booking은 CAT-04 배치도를 (상영관, 버전) 키로 파드 캐시 | 2.2.4 v0.3 |
| 11 | 결제 | paymentId = booking 발급 UUID(포트원 paymentId로도 그대로), `PROCESSING` 상태, 거절도 200. **TOSSPAY**(포트원, 화면) = 준비 → 결제창 → 완료 확인(서버가 단건 조회로 금액 대조) · **CARD**(모의 0000·1111·9999) = 테스트·분석 전용, 호출자 제한 | API 명세서 10장 #3~5, ADR-13 → **ADR-112** |
| 12 | 예매 완료 알림 | 아웃박스 + 릴레이, `eventId` = 아웃박스 UUID(재전송 같은 값) | 10/21 확정 |
| 13 | SSE 적용 규칙 | `seq == lastSeq + 1`일 때만 적용, 빈틈이면 200ms 뒤 BKG-01 재조회 | API 명세서 v1.1 |
| 14 | 하위 호환 | 필드 추가만. 깨지는 변경은 새 엔드포인트·`.v2` 파일. 구현 전 설계 변경만 `contract-break-ok` 라벨 | ADR-32·55, 2.2.7 |
| 15 | 비동기 결제 | 기존 `/payments`·`/pay`는 그대로 두고 **새 자원 `checkout`**(202 + polling)으로 추가. 상태·결과는 `GET /bookings/{id}/checkout` 한 곳 | 노션 ADR-116 (11/23) |
| 16 | 메시지 envelope | 기존 envelope + `correlationId`(saga = `checkoutId`). 소비자는 모르는 필드를 무시, `processed_message`로 한 번만 | ADR-117 |
| 17 | VIP·관리자 | VIP = 🏠 Keycloak 그룹(`groups`) → gateway `X-User-Grade`, 관리자 = 🏠 Keycloak `ADMIN` 그룹 → ops-api 직접 검증(`/api/admin/**`은 계속 없음) | ADR-118·119 |
| 18 | 금액 | 쿠폰 할인은 booking이 결제 준비 전에 확정(`amount {original, discount, final}`), 포트원 결제창은 `final`. 11/24: payment 내부 `amount`는 15,000 배수 검사를 빼고 1~60,000(#176), 0원은 없다 — 쿠폰 할인율 상한 99% | ADR-118 |
| 19 | 🏠 하위 호환 유지 | 온프레미스로 옮기며 엔드포인트·필드를 지우지 않는다. 쓰지 않는 경로는 플래그로 끄고 계약에는 남긴다 | ADR-127 |
| 20 | 🏠 리포트 다운로드 | S3 presigned 대신 ops-api가 CSV를 직접 준다(엔드포인트 추가) | ADR-137 |
| 21 | 🏠 프로필 | email·name은 Keycloak 토큰 클레임. 외부 신원 조회 없음 | ADR-130 |
| 22 | 🏠 화면 결제 | 포트원 끔, 화면도 모의 CARD(`APP_PAYMENT_MOCK_OPEN`) | ADR-136 |

### 4. 바꾸는 방법

1. `contracts/` 파일을 먼저 고치는 PR (구현보다 먼저)
2. 로컬에서 `contracts/tools/check.sh` → CI `contract-check`(lint · 스키마·예시 · 하위 호환)
3. 깨지는 변경이면 라벨 `contract-break-ok` + PR 본문 「계약 변경」에 이유(1인이라 승인 0명이어도 이유는 남긴다)
4. 구현 뒤: `pr-check`가 springdoc `/v3/api-docs` 생성본과 계약을 `oasdiff breaking`으로 비교

---

# 3. 서비스 실행 계약 (앱 ↔ 인프라) (`docs/service-runtime-contract.md`)

> 기준 2026-12-18 · 🏠 온프레미스 폐쇄망(ADR-127~138). 서비스 코드와 인프라(Ansible·gitops·CI)가 **맞닿는 모든 약속**. 이름 규칙은 `docs/conventions.md`, API는 `contracts/`.
> EKS 시절 원본(노드 그룹·Karpenter·RDS 6·Pod Identity·NAT·Multi-AZ)은 [`legacy-eks/service-runtime-contract.md`](legacy-eks/service-runtime-contract.md).
> 🏠 범위: 데스크탑 1대(i5-3470 4스레드·16GB·SSD 240GB, Ubuntu 24.04) 위 KVM VM 3대 — `cp-1`(2vCPU·3GB, control plane 전용) · `worker-1`·`worker-2`(각 2vCPU·5GB). 호스트는 반입 서버(3GB 남김). Kubespray(kubeadm)·Calico. AZ 대신 노드 2대에 나눠 둔다.

---

### 1. 모든 서비스 공통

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

### 2. 🏠 서비스별 배포 방식·자원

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

### 3. 설정·Secret (서비스가 읽는 이름)

#### 🏠 ConfigMap `cinema-infra-endpoints` (gitops `overlays/onprem/common`, 평문)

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

#### 공통 (ConfigMap `{svc}-config`)

| 키 | 값 |
| --- | --- |
| `SPRING_PROFILES_ACTIVE` | 🏠 `onprem` |
| `SPRING_DATASOURCE_URL` | 🏠 `jdbc:mysql://${DB_HOST_{SVC}}:3306/{svc}_db?connectionTimeZone=UTC&sslMode=REQUIRED` (MySQL 자동 생성 인증서로 암호화만. 검증까지는 여유 시 cert-manager 내부 CA) |
| `SPRING_DATASOURCE_USERNAME` | `{svc}_app` |
| `SPRING_DATASOURCE_HIKARI_MAXIMUM_POOL_SIZE` | `5` (booking `10`) |
| `SPRING_FLYWAY_ENABLED` | `false` (Flyway 훅 Job) |
| `SPRING_DATA_REDIS_HOST` / `_PORT` / `_SSL_ENABLED` | `${VALKEY_HOST}` / `6379` / 🏠 `false` |
| 🏠 `AWS_REGION` · `AWS_ACCESS_KEY_ID` · `AWS_SECRET_ACCESS_KEY` | `ap-northeast-2` · `x` · `x` (ElasticMQ 더미 — 메시징 쓰는 서비스만) |

#### 서비스별 (🏠 바뀐 것만 — 나머지 키·기본값은 legacy 3장 그대로)

| 서비스 | ConfigMap | Secret `{svc}-secrets` |
| --- | --- | --- |
| gateway | 🏠 `APP_OIDC_ISSUER_URI=${OIDC_ISSUER_URI}`·`APP_OIDC_CLIENT_ID=${OIDC_CLIENT_ID}`·`APP_OIDC_JWKS_URI=${OIDC_JWKS_URI}`(검증: `iss`·`azp`·`typ=Bearer`·`exp`, 등급은 `groups`), `APP_PORTONE_WEBHOOK_ROUTE_ENABLED=false`, `APP_AI_ENABLED`, `APP_GATEWAY_MAX_BODY_SIZE=64KB` | 없음 |
| booking | `APP_CHECKOUT_SAGA_ENABLED=true`, 🏠 `APP_PAYMENT_MOCK_OPEN=true`(화면 체크아웃 CARD를 키 없이), 🏠 `APP_MESSAGING_EVENTS_QUEUE_URLS=${SQS_USER_BOOKING_EVENTS_URL}`(알림 큐는 기존 `NOTIFICATION` 아웃박스 행이 따로 보낸다), `APP_OUTBOX_RELAY_ENABLED=true` | `SPRING_DATASOURCE_PASSWORD`, `APP_PAYMENT_MOCK_KEY` |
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

### 4. 이미지·DB 마이그레이션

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

### 5. 필수 메트릭 (대시보드·자동 롤백이 이 이름에 의존)

| 메트릭 | 타입 | 라벨 값 | 서비스 | 쓰는 곳 |
| --- | --- | --- | --- | --- |
| `http_server_requests_seconds_*` (Spring 기본) | histogram | `status`, `uri`, `method` | 전체 (ai는 같은 이름으로 직접 낸다) | 5xx 비율·p95, 블루/그린 분석 |
| `booking_seat_hold_total` | counter | `result`=`success`·`conflict`·`active_hold`·`error` | booking | 신호등·동시성 데모. `success`는 PENDING 커밋(발행 전), `conflict`=409 `SEAT_UNAVAILABLE`, `active_hold`=409 `ACTIVE_HOLD_EXISTS`, `error`=5xx(Catalog 503·Valkey·RDS). **4xx 거절(검증·시작된 회차·없는 회차)은 세지 않는다** → 신호등 분모 = 네 라벨 합 |
| `booking_sse_connections` | gauge | — | booking | SSE 재연결 확인 (블루/그린 전환·노드 재기동 때 0으로 떨어졌다 다시 오르는 게 정상) |
| `booking_payment_call_total` | counter | `result`=`approved`·`declined`·`timeout`·`error` | booking | **자동 롤백**(`declined`는 실패율에서 제외). TOSSPAY(ADR-112): 준비(`prepare`)는 세지 않는다(돈이 안 움직임). 완료 확인(`verify`)은 APPROVED → `approved`, FAILED·CANCELED → `declined`, **결제창 미완료(PROCESSING)는 세지 않는다**(사용자가 늦게 닫은 것을 장애로 보지 않게), 응답 없음 → `timeout`, 4xx → `error`(409 `NOT_VERIFIABLE`은 호출자 실수라 세지 않음) |
| `booking_hold_expiry_lag_seconds` | histogram | — | booking | 만료 반영 2초 목표. 노드 0대 구간(ADR-34) 뒤 첫 스윕은 밀린 만큼(수 시간) 큰 값이 한 번 찍히는 게 정상 → 경보는 파드 기동 후 10분 제외(3.1.7) |
| `booking_notification_publish_total` | counter | `result`=`sent`·`retry`·`failed`, `destination`=`NOTIFICATION`·`PAYMENT_COMMANDS`·`BOOKING_EVENTS`(11/24 — 아웃박스 행의 보낼 곳. `BOOKING_EVENTS`는 6.2.4 SNS, `COUPON_COMMANDS`는 coupon `sqs` 어댑터 때 추가) | booking (릴레이) | 알림 경보 🏠 `booking.confirmed`는 행 2개(알림 `NOTIFICATION` + user 큐 `BOOKING_EVENTS`, 행마다 다른 `eventId`)라 확정 1건에 `sent` 2 |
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
| `payment_outbox_publish_total` · `payment_outbox_pending` | counter · gauge | `result`=`sent`·`retry`·`failed` · — | payment (결과 릴레이) | saga 결과 발송·밀림(#182 — booking `booking_notification_publish_total`·`booking_outbox_pending`과 같은 규칙) |
| `coupon_command_total` | counter | `type`, `result`=`ok`·`duplicate`·`rejected`·`error` | coupon | saga 명령 처리(거절 포함) |
| `{svc}_message_consumed_total` | counter | `type`(메시지 type), `result`=`ok`·`duplicate`·`error` | 메시지 받는 서비스 | inbox 중복·실패. 🏠 DLQ 깊이는 `elasticmq_queue_messages` |
| `coupon_claim_total` · `coupon_stock_remaining` | counter · gauge | `result`=`issued`·`sold_out`·`not_eligible`·`duplicate`·`closed` · — | coupon | 선착순 시연 |
| `coupon_outbox_publish_total` · `coupon_outbox_pending` | counter · gauge | `result`=`sent`·`retry`·`failed` · — | coupon (결과 릴레이) | saga 결과 발송·밀림(6.3.2 — payment `payment_outbox_*`와 같은 뜻) |
| `catalog_outbox_publish_total` · `catalog_outbox_pending` | counter · gauge | `result`=`sent`·`retry`·`failed` · — | catalog (변경 이벤트 릴레이) | `screening.changed`·`movie.changed` 발송·밀림(6.3.4a — coupon과 같은 뜻). 릴레이가 꺼져 있는 동안 `pending`이 쌓이는 것이 정상이고, 처음 켠 날은 회차·영화 수(약 8,400)까지 올랐다가 줄어든다 |
| `ops_action_total` | counter | `action`=`stop`·`start`·`report`, `result`=`ok`·`denied`·`error` | ops-api | 관리자 조작(감사 로그와 함께) |
| `cinema:http_requests:rate5m` | recording rule | `application` | 인프라 (gitops `observability/prometheusrule.yaml`, 3.1.7) | 신호등 계산용 서비스별 요청률(actuator 제외). **앱이 만드는 지표가 아니다** |
| `cinema:http_5xx_ratio:rate5m` · `cinema:http_p95_seconds:rate5m` | recording rule | `application` | 인프라 (3.1.7) | 최근 5분 5xx 비율 · p95(SSE `…/stream` 제외). 트래픽이 없으면 값이 없다 |
| `cinema:http_5xx_state` · `cinema:http_latency_state` · `cinema:service_state` | recording rule | `application` | 인프라 (3.1.7) | 신호등 상태 0 정상 · 1 주의 · 2 장애. 5xx 주의 ≥ 1%·장애 ≥ 5%, p95 주의 ≥ 300ms·장애 ≥ 1s, `service_state`는 둘 중 큰 값. 값이 없으면 대시보드가 회색 "트래픽 없음" |
| 🏠 `notification_message_total` | counter | `result`=`ok`·`error` | notification | 알림 소비(원래 Lambda 로그를 지표로) |
| 🏠 `elasticmq_queue_messages` | gauge | `queue`(DLQ 포함) | exporter(인프라) | DLQ 1건 이상이면 경보 — CloudWatch 대신 |
| 🏠 `litellm_*`(LiteLLM 기본) | — | — | LiteLLM | 요청·토큰·지출 — AI 대시보드 |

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

### 6. 🏠 네트워크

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

### 7. 🏠 단계별 완료 확인 (P0~P6)

| 단계 | 넘겨주는 것 | 확인 방법 |
| --- | --- | --- |
| P0 반입 준비 | `bundle-{날짜}.tar`(Kubespray 오프라인 파일·apt 미러·Helm 차트·플랫폼·앱 이미지·gitops 스냅샷) + `SHA256SUMS` | 망 밖에서 `infra/airgap/verify.sh` 통과, 앱 이미지가 AVX2 없는 호스트에서 기동 |
| P1 반입 서버 | Zot·Gitea·dnsmasq·chrony·squid·내부 CA (Ansible `host` 플레이북) | VM에서 `registry.seatsac.internal` pull, `git.seatsac.internal` clone, 시간 동기 |
| P2 클러스터 | VM 3대 + Kubespray(오프라인 변수) | 인터넷 없이 `kubectl get nodes` 3대 Ready |
| P3 플랫폼 | ArgoCD(Gitea 원본) · MetalLB · Envoy Gateway · cert-manager · Sealed Secrets · Argo Rollouts · kube-prometheus-stack · Loki · Alloy | ArgoCD Application 전부 Synced·Healthy |
| P4 데이터·인증 | MySQL·db-bootstrap Job·Valkey 2·ElasticMQ·Keycloak(realm 가져오기)·LiteLLM | Flyway Job 전부 성공, Keycloak 로그인, LiteLLM `/health/readiness` 200 |
| P5 앱·노출 | 서비스 9개 + frontend + `cloudflared` | 도메인으로 D1~D4 시나리오 통과 |
| P6 운영 | 백업·복구·VM 장애·재설치 | 런북 onprem-06 기록 |

### 8. 🏠 남은 정리

- [ ] P0 `infra/airgap/` 반입 묶음 스크립트 · `build-images` 워크플로
- [ ] P1 Ansible `host` 플레이북(Zot·Gitea·dnsmasq·chrony·squid·CA)
- [ ] P2 Ansible `vms`(libvirt) + Kubespray 오프라인 인벤토리
- [ ] P3 gitops `platform/*`
- [ ] P4 gitops `data/*` · Keycloak realm export · LiteLLM 설정
- [ ] P5 앱 코드 변경(아래) · gitops `base/*`·`overlays/onprem/*` · Cloudflare Tunnel
- [ ] P6 mysqldump CronJob · etcd 스냅샷 · 복구 리허설
- [ ] 앱 코드: gateway OIDC 클레임(`groups`·`azp`) · user 클레임 프로필 · booking/catalog 큐 직접 팬아웃 · booking `APP_PAYMENT_MOCK_OPEN` · ops-api Keycloak·Loki 리포트·CSV 엔드포인트 · ai `APP_AI_LLM_BASE_URL` · notification Deployment · frontend nginx 이미지·OIDC·모의 카드 화면

### 9. ai 서비스 (Python)

| 항목 | 앱이 할 일 | 인프라가 할 일 |
| --- | --- | --- |
| 런타임 | Python 3.12, FastAPI + uvicorn(워커 1), `uv.lock`, pytest, ruff | `pr-check` `python` |
| 포트·헬스·메트릭 | 8080, `/actuator/health/{liveness,readiness}`, `/actuator/prometheus` | Java와 같은 템플릿. startupProbe 5초 × 30회 |
| 이미지 | `python:3.12-slim`, UID 10001, 임베딩 모델을 빌드 때 `/app/models`에(실행 중 다운로드 없음 — 🏠 폐쇄망에서 필수) | 🏠 fastembed(onnxruntime)가 AVX2 없이 도는지 P0에서 확인 |
| 🏠 노드 | 전용 노드·taint 없음 | worker 어디든 |
| 로그 | 질문 원문·SQL 리터럴·결과 행·LLM 응답 본문·토큰·좌석 이름·예매 ID 금지(그대로). `questionHash`·`sqlTemplate` | Loki |

#### 9-1. 설정 (ConfigMap `ai-config` · `cinema-infra-endpoints` · Secret `ai-secrets`)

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
| `APP_AI_SEAT_HOLD_ENABLED` | `true` | **기본 켜짐, 끄려면 `APP_AI_SEAT_HOLD_ENABLED=false`(3.4.19)**. 채팅으로 좌석 잡기 — 확인 버튼을 누른 뒤에만 선점한다. ConfigMap에 넣지 않으면 앱 기본값(켜짐)으로 동작하고, 끌 때만 gitops `overlays/onprem/ai`의 `ai-config`에 `APP_AI_SEAT_HOLD_ENABLED=false` 한 줄을 넣는다. 꺼져 있으면 LLM 도구 목록·system·처리 경로가 좌석 잡기가 없던 때와 같다. 켜져 있어도 ai Valkey나 `PUBLIC_API_BASE_URL`이 없으면 꺼진 것으로 동작한다 |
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

#### 9-2. 실행 규칙

- **ai는 다른 서비스의 스키마·일반 Valkey에 연결하지 않는다.** 데이터는 공개 API(`PUBLIC_API_BASE_URL`)로 채운 메모리 SQLite, 캐시·세션·한도는 ai Valkey. 11/23(노션 ADR-120): `APP_AI_DATA_SOURCE=db`면 **자기 스키마 `ai_db`만** 쓴다(`DB_HOST_AI`, 앱 `ai_app`·NL2SQL 실행 `ai_query` 읽기 전용 계정 — 실행 상한 5초·500행 그대로, MySQL `MAX_EXECUTION_TIME`). 복제본은 SQS `ai-catalog-events` 소비 + 최초 백필(공개 API) + 10분 전체 대조. 범위 밖 질문은 `ai_db.unmet_demand`. 다른 서비스 DB·기존 Valkey는 계속 금지. 기본값은 `snapshot`(복제본 준비 뒤 gitops로 `db`). 🏠 ai는 상시 가동이지만, ai가 정지된 동안(ops-api 정지·재배포) `ai-catalog-events`는 쌓였다가 보존 기간이 지나면 사라진다(DLQ로 가지 않음). 그래서 복제본은 이벤트만 믿지 않고 **기동 때 백필 + 10분 전체 대조**로 맞춘다(ai를 켠 직후 답은 첫 백필이 끝난 뒤부터, 그 전은 503 `AI_SNAPSHOT_NOT_READY`)
- **이용 안내 검색(RAG)**(`APP_AI_RAG_ENABLED` 기본 `false`, 6.4.7 — ADR-126): 켜져 있을 때만 LLM 도구에 `search_guide`가 추가된다. LLM이 이 도구를 고르면 ai가 질문을 임베딩해 메모리의 안내 조각(data-model 6-5)에서 상위 `APP_AI_RAG_TOP_K`개를 찾고, 하한을 넘는 조각만 LLM에 돌려줘 **그 조각만 근거로** 답하게 한다 → `path: RAG`, `sources`에 쓴 조각의 `id`·`title`. LLM 호출은 2회(도구 선택 1 + 답 1, `APP_AI_LLM_MAX_CALLS_PER_QUERY` 3 안). 하한을 넘는 조각이 없으면 지금처럼 `OUT_OF_SCOPE`(`site_feature`)로 끝나고 수요 기록에 남는다. RAG 답은 캐시에 저장하지 않는다(처음에는 단순하게 — 저장은 평가 뒤 검토). 외부 호출·DB·Valkey 키는 늘지 않는다. 로그에는 `path=RAG`와 `sourceIds`(문서 id)만 더 남긴다
- **수요 → 백로그 워크플로우**(6.4.8, LangGraph — ADR-126): `services/ai/backlog/`에 둔다. `eval/`처럼 **이미지에 들어가지 않고**(Dockerfile은 `src`만 복사) 클러스터에 배포하지 않는다 — 사람이 로컬에서 실행한다. 의존성 `langgraph`는 `pyproject.toml`의 별도 그룹 `workflow`에만 넣어 서비스 이미지(`--no-dev`)에 들어가지 않는다. 입력은 관리자 통계 API(6.4.4) 응답을 저장한 JSON 파일 — 분류·요약·횟수뿐이고 질문 원문·userId가 없다(6-4 `unmet_demand` 규칙). 단계: ① 읽기 ② 비슷한 요약 묶기 ③ 횟수가 기준 미만이면 건너뜀 ④ 상위 묶음의 기능 제안서 초안(LLM, 개발 전용 키) ⑤ **사람 승인 대기**(체크포인트 파일 — 껐다 켜도 이어진다) ⑥ 승인된 것만 마크다운 파일로 저장. 노션 WBS 등록은 사람이 한다(이슈는 노션 WBS만 — ADR-48·64). 코드·PR을 만드는 단계는 없다. `ai_db`·Valkey·다른 서비스에 쓰지 않는다
- 회차 ID 넘기기(계약 `screeningIds`): 검증을 통과한 SQL을 실행할 때 행 하나가 회차 하나이면 회차 ID 열을 덧붙였다 떼어 `screeningIds`로 보낸다(프리셋·NL2SQL·캐시 적중 모두 같은 실행 경로, data-model 6-1). LLM에게 주는 프롬프트·스키마 설명과 로그 `sqlTemplate`은 덧붙이기 전 SQL 그대로다. 덧붙인 SQL만 실패하면 남은 시간 안에서 원래 SQL로 한 번 다시 실행해 답은 그대로 내고(`screeningIds: null`) WARNING 한 줄(오류 종류만)을 남긴다. ai는 화면 주소를 만들지 않는다
- SQLite 읽기 전용: `:memory:`를 URI `mode=ro`로 열면 비어 있는 읽기 전용 DB가 되어 적재할 수 없다. 그래서 **적재 → 잠금 → 교체** 순서로 한다. ① 갱신마다 **새** `:memory:` 연결을 쓰기 가능으로 열어 적재 ② 끝나면 그 연결에 `PRAGMA query_only=ON` + `set_authorizer`(SELECT·READ·FUNCTION만 허용, 나머지 DENY — `PRAGMA query_only=OFF`·`ATTACH`·쓰기 SQL도 여기서 막힌다. `query_only`만으로는 SQL로 다시 끌 수 있다) ③ 질의용 참조를 새 연결로 바꾸고 이전 연결은 진행 중 질의가 끝나면 닫는다(이중 버퍼). 질의 쪽은 쓰기 가능한 연결을 받을 수 없다. 적재 실패면 이전 스냅샷을 그대로 쓰고 `ai_snapshot_age_seconds`가 늘어난다
- 스냅샷 적재 호출(오늘 1분마다 4회, 10분마다 약 50회, **잔여석을 읽는 질문마다 날짜 수 × 극장 수**(「오늘 건대입구」 1회, 극장을 안 정하면 4회, 확인 불가가 섞이면 한 번 더))은 🏠 클러스터 안 gateway → catalog로 들어간다. 질문 시점 호출은 질문 하나에 최대 8회(날짜 2 × 극장 4 — 9-1)이고, 사용자당 동시 1건(`ai:inflight`)으로 묶이며(한도 분당 10·하루 100 — 9-1), 같은 범위 동시 질문은 한 번을 같이 쓴다. **부하 테스트(4.2.1)·블루/그린 전환 테스트(4.2.2) 중에는 ai replicas 0(ops-api 정지) · 플래그 off, 좌석 데모 중에는 ai replicas 0 · AI 질의 금지(플래그는 rc2에서 켜 둔 채)** → 테스트 환경 = 데모 환경 (런북 6-G)
- **채팅으로 좌석 잡기**(`APP_AI_SEAT_HOLD_ENABLED` **기본 켜짐**, 3.4.19 — ADR 번호는 노션 등록 후 확정. 끄려면 gitops `overlays/onprem/ai`의 `ai-config`에 `APP_AI_SEAT_HOLD_ENABLED=false` 한 줄 — ai만 롤링 재시작, gateway 블루/그린 없음): ai가 쓰기 API(`POST /seats/hold`)를 부르는 **유일한** 경우. 사용자의 확인 버튼 없이는 부르지 않는다 — 확인 요청 때 잡을 내용과 일회용 확인 ID를 `ai:pending:{userId}:{sessionId}`(2분)에 두고, 같은 사용자·같은 세션에서 그 확인 ID가 실린 확인이 오면 한 번 꺼내 쓰고 지운다(`GETDEL`). 선점에 성공하면 그 결과를 `ai:held:{userId}:{sessionId}`(선점이 남은 동안, 최대 5분)에 두어, 응답만 실패해 같은 확인 ID가 다시 오면 선점을 다시 하지 않는다 — `GET /bookings/{bookingId}`(사용자 토큰 그대로)로 그 예매를 한 번 다시 보고, 아직 PENDING이면 같은 결과를, 그 사이 취소·만료·결제 실패면 `HOLD_ENDED`, 결제 완료면 `ALREADY_PAID`, 확인하지 못하면 `UPSTREAM_UNAVAILABLE` 안내를 준다(결제 화면 링크 없음). 사용자 토큰은 저장하지 않고 확인 요청에 실려 온 `Authorization`을 그대로 넘긴다. 호출은 `PUBLIC_API_BASE_URL`(🏠 클러스터 안 gateway — 공개 API 경로만)로만. 좌석 현황·예매 결과는 LLM에 보내지 않는다. 결제는 채팅에서 하지 않는다. 좌석 데모·부하 테스트·전환 테스트 중에는 위 스냅샷 규칙대로 ai replicas 0(부하·전환 테스트는 gateway 플래그 off까지)라 ai 자체가 답하지 않으므로 기본 켜짐이어도 좌석 잡기가 나가지 않는다 — 이 플래그를 따로 끌 필요는 없다. ai를 켠 채 좌석 측정을 해야 하면 그때만 `false`로 끈다

### 10. ops-api 서비스 (Python)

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

### 11. 🏠 LiteLLM (LLM 게이트웨이, ADR-135)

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

### 12. 🏠 notification (예매 완료 알림, Lambda 대체)

| 항목 | 내용 |
| --- | --- |
| 코드 | `lambdas/notification`의 처리 함수를 그대로 쓰고, 바깥에 SQS long polling 루프(20초, 배치 10)와 `/actuator/health/*`·`/actuator/prometheus`만 더한 작은 Python 프로세스(`services/notification`) |
| 큐 | `cinema-onprem-notification-events`, DLQ `-dlq`(maxReceiveCount 3) |
| 동작 | 로그 한 줄(`eventId`·`bookingId`·`traceId`) — 원래 Lambda와 같다. inbox(`processed_message`) 없음(중복 로그 허용) |
| 자원 | 2장. NetworkPolicy egress: `cinema-data` 9324만 |

---

# 4. 데이터 모델·DB 계약 (`docs/data-model.md`)

> 기준 2026-12-18 · 🏠 온프레미스 폐쇄망. 정의 원본은 각 서비스 Flyway. 테이블 정의는 EKS 시절과 **같다**(🏠 바뀐 것은 인스턴스·계정 생성·백업 방식뿐). EKS 원본은 [`legacy-eks/data-model.md`](legacy-eks/data-model.md).

---

### 1. 공통 규칙

| 규칙 | 내용 |
| --- | --- |
| 🏠 인스턴스 | **MySQL 8.4 StatefulSet 1개**(`mysql.cinema-data`, ADR-131) 안에 스키마 6개. 스키마·계정 이름은 그대로, 계정은 자기 스키마 권한만 |
| 계정 | `{svc}_app`(DML: SELECT·INSERT·UPDATE·DELETE), `{svc}_migrator`(DDL: 해당 스키마 ALL). 🏠 비밀번호는 SealedSecret(처음 한 번 `openssl rand`로 만들어 `kubeseal`) |
| 참조 | 서비스 간은 ID 컬럼만, FK 없음. 같은 스키마 안에서만 FK |
| 이름 | snake_case, 테이블 단수형 |
| ID | `BIGINT`(Java `Long`). 예외: `user_id` = 🏠 Keycloak `sub` `CHAR(36)`, `hold_id`·`payment_id`·`message_key` = 앱 발급 UUID `CHAR(36)` |
| 시각 | `DATETIME(3)` **UTC**. 응답은 `+09:00` 변환. `business_date`만 KST 영업일 `DATE` |
| 상태 | `VARCHAR` + 앱 enum. 철자 `CANCELED`, 컬럼 `canceled_at` |
| 문자셋 | `utf8mb4` / `utf8mb4_0900_ai_ci` |

### 2. 스키마별 테이블

#### catalog_db — 시드 DDL 기준

| 테이블 | 키·제약 | 비고 |
| --- | --- | --- |
| `theater` | PK `theater_id`, UK (`source_provider`, `source_theater_id`) | 132곳, `has_layout=1` 4곳 |
| `auditorium` | PK `auditorium_id`, UK (`theater_id`, `source_auditorium_id`), FK theater | 39개 관 |
| `seat` | PK `seat_id`, UK (`auditorium_id`, `layout_version`, `seat_label`), FK auditorium | 6,767석, `seat_id = auditorium_id × 10000 + 순번`, `active` |
| `auditorium_layout` | PK (`auditorium_id`, `layout_version`) | 스크린·입구·통로 JSON, `fetched_at` |
| `layout_import` | PK `import_id` | 수집·검증 이력 |
| `movie` | PK `movie_id`, UK (`source_provider`, `source_movie_code`) | 22편. TMDB 보충 컬럼(NULL 허용): `tmdb_id`, `genres`, `overview`, `release_date`, `runtime_minutes`, `poster_path`, `director`, `cast_names`, `meta_fetched_at` |
| `screening` | PK `screening_id`, UK (`auditorium_id`, `business_date`, `play_sequence`), INDEX (`movie_id`, `business_date`) | `starts_at`·`ends_at` UTC, `layout_version` |

#### user_db

| 테이블 | 키·제약 | 비고 |
| --- | --- | --- |
| `user` | PK `user_id` CHAR(36), UK `email` | password·role 없음(🏠 Keycloak). email·name은 첫 `GET /users/me` 때 토큰 클레임에서 |
| `user_preference` | PK `user_id` | `preferred_time_slot`, `preferred_genres` JSON |
| `user_preferred_theater` | PK (`user_id`, `rank_no`), UK (`user_id`, `theater_id`) | `rank_no` 1~3 |

#### booking_db

| 테이블 | 키·제약 | 비고 |
| --- | --- | --- |
| `booking` | PK `booking_id`, UK `hold_id`, UK `current_payment_id`, INDEX (`status`, `expires_at`) | `user_id` CHAR(36), `screening_id`, `status`, `seat_count` 1~4, `amount`, `seat_labels` JSON, `expires_at`, `created_at`·`confirmed_at`·`canceled_at`. hold_id·seat_labels·amount는 선점 후 불변 |
| `booking_seat` | PK (`booking_id`, `seat_id`), **UK (`screening_id`, `seat_id`)** | 이중 확정 최종 방어선. PAYMENT_FAILED·EXPIRED·CANCELED 때 행 삭제 |
| `outbox_message` | PK `outbox_id`, UK `message_key`(= 알림 `eventId`), UK (`event_type`, `aggregate_id`), INDEX (`status`, `next_attempt_at`) | `payload` JSON, `trace_id` CHAR(32), `status` PENDING·SENDING·SENT·FAILED, `attempt_count`, `last_error`, `sent_at`. 확정과 같은 트랜잭션에서 INSERT, 릴레이가 1·2·4…최대 60초 간격 재전송, 10회 초과 FAILED + 경보 |

#### payment_db

| 테이블 | 키·제약 | 비고 |
| --- | --- | --- |
| `payment` | PK `payment_id` CHAR(36)(booking 발급), **UK `booking_id`**(`uk_payment_booking_id`, 예매당 1회, ADR-24), INDEX (`status`, `created_at`)(기동 정리) | `amount`, `method`, `card_last4`(카드 번호 저장 금지), `status` PROCESSING·APPROVED·FAILED·CANCELED, `failure_code`, `cancel_reason`, `pg_provider`(`MOCK`·`PORTONE`, ADR-112 — ADR-60의 「MOCK만」 대체), `pg_transaction_id`(PORTONE에서 돈이 잡힌 증거 = 포트원 transactionId, UK — 승인 행, 그리고 금액 불일치·늦은 결제로 FAILED인데 환불이 남은 행에도 기록. FAILED + 값 있음 + `canceled_at` null = 환불 미완료), `approved_at`·`canceled_at`. user_id 없음. MOCK: PROCESSING으로 먼저 INSERT·커밋 → 판정은 트랜잭션 밖 → `UPDATE … WHERE status='PROCESSING'`, 30초 넘게 남은 PROCESSING은 기동 시 `FAILED`(`PROCESSING_TIMEOUT`)로 정리(ADR-60). PORTONE: PROCESSING(결제창 대기) → `verify`·웹훅이 포트원 단건 조회로 APPROVED·FAILED, 7분 넘게 PROCESSING이면 포트원 조회로 닫음(PAID면 APPROVED). `failure_code`에 `PG_DECLINED`·`USER_CANCELED`·`AMOUNT_MISMATCH` 추가. DDL 변경 없음(열은 이미 있음). 11/24(7-2): `failure_code` `BOOKING_EXPIRED`, `amount`는 15,000 배수 검사를 빼고 1~60,000(쿠폰 할인), UK `uk_payment_booking_id` → `live_booking_id`(saga 재결제, ADR-24 보완) |

### 3. 서비스 간 ID 참조 (FK 없음)

| 참조하는 쪽 | 컬럼 | 원본 |
| --- | --- | --- |
| `booking.booking` | `user_id`, `screening_id` | `user.user`, `catalog.screening` |
| `booking.booking_seat` | `screening_id`, `seat_id` | `catalog.screening`, `catalog.seat` |
| `payment.payment` | `booking_id` | `booking.booking` |
| `user.user_preferred_theater` | `theater_id` | `catalog.theater` |

### 4. 상태 전이 (booking)

| 현재 | 다음 | 계기 | 좌석 | 이벤트 |
| --- | --- | --- | --- | --- |
| — | PENDING | BKG-02 선점 | HELD | HELD |
| PENDING | CONFIRMED | BKG-10 승인 + 선점 유효 (+ 아웃박스 행) | RESERVED | CONFIRMED |
| PENDING | PAYMENT_FAILED | BKG-10 거절 | AVAILABLE | RELEASED |
| PENDING | EXPIRED | 만료(keyspace · `hold-expiry` 1초 · DB 10초 스캔) | AVAILABLE | EXPIRED |
| PENDING | CANCELED | BKG-03 해제 | AVAILABLE | RELEASED |
| CONFIRMED | CANCELED | BKG-07 취소 + PAY-03 | AVAILABLE | RELEASED |

- 모든 전이는 **현재 상태를 조건으로 건** 조건부 UPDATE로 한 번만 처리한다: `UPDATE booking SET status=:next … WHERE booking_id=:id AND status=:expected`(위 표의 "현재" 열). 예: 만료·해제·결제 결과는 `:expected='PENDING'`, 확정 예매 취소(BKG-07)는 `:expected='CONFIRMED'`. 갱신 행이 0이면 이미 다른 경로가 처리한 것(재시도·중복 이벤트)으로 보고 아무것도 하지 않는다. 처리권은 `ZREM`이 아니라 UPDATE 결과 1행으로 정한다
- 이벤트 발행은 커밋 후, `ZREM hold-expiry`는 마지막


### 5. 🏠 인프라가 만드는 것

| 대상 | 내용 |
| --- | --- |
| MySQL StatefulSet | `mysql:8.4` 1 replica, PVC 20GB(local-path — 노드에 고정, worker-1). 설정 `default-time-zone=+00:00`, `character-set-server=utf8mb4`, `collation-server=utf8mb4_0900_ai_ci`, `innodb_buffer_pool_size=512M`, `max_connections=200`. TLS는 MySQL 자동 생성 인증서(암호화만) |
| 스키마·계정 | gitops `data/mysql/bootstrap-job.yaml`(db-bootstrap Job, ArgoCD PostSync 훅, **멱등** — `CREATE … IF NOT EXISTS` + `ALTER USER`): 스키마 6개 + `keycloak`, 계정 `{svc}_app`·`{svc}_migrator`·`ai_query`·`keycloak`, `@'%'`, 자기 스키마 권한만. 비밀번호는 SealedSecret `mysql-bootstrap-secrets`(root·계정별)에서 읽는다. Terraform·Ansible이 아니라 gitops Job(ADR-131) |
| Secret | `{svc}-secrets`(`SPRING_DATASOURCE_PASSWORD`), `{svc}-migrator-secrets`(`FLYWAY_USER`, `FLYWAY_PASSWORD`) — namespace `cinema-onprem`, SealedSecret. 같은 비밀번호가 `mysql-bootstrap-secrets`(`cinema-data`)에도 들어간다 — 바꿀 때 둘을 같은 PR에서 |
| Valkey(일반) | `valkey/valkey:8.2` StatefulSet 1개. `notify-keyspace-events Ex`(만료 감지), `maxmemory-policy noeviction`, 영속 끔. TLS 끔(클러스터 안 + NetworkPolicy) |
| Valkey(ai) | `valkey/valkey-bundle` 1개. `maxmemory-policy noeviction`, `reserved-memory-percent 50`(벡터 검색), 모든 키 TTL. 일반 Valkey와 메모리를 나누지 않는다 |
| 시드 적재 | P4 뒤 `lotte-seed/load/run.sh`를 온프레미스용으로(일회성 Job이 catalog Flyway를 먼저 적용하고 시드를 `catalog_migrator`로 1회 넣은 뒤 검증 — 극장 132·상영관 39·좌석 6,767·회차 8,360·영화 22). **시드 파일은 반입 묶음·Gitea에 넣지 않는다**(비공개 경로로) |
| 백업 | **mysqldump CronJob**(매일 03:00 KST, 스키마별 `--single-transaction`, gzip) → 호스트 디스크 `/srv/backup/mysql`(hostPath 아님 — 호스트 NFS 내보내기를 PV로), 7개 보관. etcd 스냅샷도 매일 같은 곳(Kubespray `etcd_backup`). 복구 리허설은 런북 onprem-06(목표 30분) |
| 만들지 않는 것 | 리포트 뷰·`stats_db`·`ai_readonly` 계정(그대로). Multi-AZ·복제(범위 밖) |

### 6. ai 서비스 데이터

#### 6-1. SQLite 스냅샷 (ai 파드 메모리, `:memory:`)

공개 API(`PUBLIC_API_BASE_URL` = 🏠 클러스터 안 gateway `/api`)의 응답만으로 채운다. 갱신마다 새 메모리 DB에 쓰고, 다 채운 뒤 읽기 전용으로 잠가(`PRAGMA query_only=ON` + authorizer) 질의용과 바꾼다 — `mode=ro`는 `:memory:`에 쓸 수 없다(`docs/service-runtime-contract.md` 9-2). **사이트에서 누구나 볼 수 있는 값만** 들어가고, 시드 원본·롯데 스냅샷·포스터는 들어오지 않는다. 디스크·이미지·레포·PVC에 남지 않고, 파드가 꺼지면 사라진다.

| 테이블 | 컬럼 | 출처(공개 API) | 갱신 |
| --- | --- | --- | --- |
| `movie` | `movie_id` PK, `title`, `title_en`, `view_grade`, `slot_minutes`, `runtime_minutes`, `release_date`, `director`, `genres`(쉼표), `synopsis` | `GET /movies?status=NOW_SHOWING`을 `page=0`부터 `totalPages - 1`까지 모두 조회한 뒤 목록의 각 영화에 `GET /movies/{id}` 호출 | 10분 |
| `theater` | `theater_id` PK, `name`, `region`, `has_layout` | `GET /theaters?hasLayout=true` | 10분 |
| `screening` | `screening_id` PK, `movie_id`, `theater_id`, `auditorium_id`, `auditorium_name`, `screen_type`, `business_date`(`YYYY-MM-DD`), `starts_at`·`ends_at`(KST `YYYY-MM-DD HH:MM`), `start_hour`(0~23), `film_format`, `total_seats`, `remaining_seats`, `remaining_seats_source`, `fetched_at` | `GET /screenings?date&theaterId` (극장 4곳 × 오늘~+6일) | **오늘 1분**, 나머지 10분 |
| `snapshot_meta` | `table_name`, `scope`, `refreshed_at` | — | 적재마다 |

- 넣지 않는 것: `posterUrl`(롯데 포스터 표시 금지), 배치도·좌석 ID, 예매·결제·사용자 데이터
- 시각은 모두 KST 문자열(질문이 KST 기준이라 LLM이 변환하지 않게). 공개 API는 시작한 회차를 제외하지만 적재 후 시간이 흐르므로, SQLite에서 회차를 반환하는 모든 질의는 현재 KST와 `starts_at`을 비교해 `starts_at > 현재 KST`인 회차만 반환한다
- 좌석 화면 넘기기(3.4.18): 결과 행 하나가 회차 하나인 질의(집계·DISTINCT·UNION 없이 `screening`을 한 번 읽고, 그 회차의 `starts_at`이 결과에 그대로 나옴)는 실행할 때만 `screening_id` 열을 끝에 덧붙였다가 떼어 응답 `screeningIds`(`rows`와 같은 순서)로 보낸다. 표(`columns`·`rows`)·응답 `sql`·캐시 템플릿에는 나오지 않는다. 그 밖의 질의는 `screeningIds: null`
- 컬럼 한국어 설명·enum 뜻·few-shot은 `services/ai/src/seatsac_ai/resources/schema.yaml`(AI-10). 이 파일이 NL2SQL 정확도의 대부분을 정한다
- 답에는 "○시 ○분 기준"(`fetched_at`)을 붙인다

#### 6-2. 개인 데이터

"내 예매"는 SQLite에 넣지 않고 요청마다 `GET {PUBLIC_API_BASE_URL}/users/me/bookings`를 **사용자의 토큰 그대로** 호출해 답한다. 캐시하지 않고, LLM에는 예매 행을 보내지 않는다(템플릿 문장으로 답). 채팅으로 좌석 잡기(플래그 `APP_AI_SEAT_HOLD_ENABLED` 기본 켜짐)도 같은 길(공개 주소 + 사용자 토큰 그대로)로 `POST /seats/hold`를 부르되 **사용자의 확인 버튼 뒤에만** 부른다.

#### 6-3. ai Valkey 키

`docs/conventions.md` 4장 표.

#### 6-4. `ai_db` (11/23, 노션 ADR-120)

`APP_AI_DATA_SOURCE=db`일 때 6-1 SQLite 대신 쓴다(기본 `snapshot`, 같은 질의 규칙 — `starts_at > 현재 KST`, 포스터·시드 원본·개인 데이터 없음).

| 테이블 | 키·제약 | 채우는 방법 |
| --- | --- | --- |
| `movie` · `theater` · `screening` | 6-1과 같은 컬럼, PK 원본 ID | 최초 백필(공개 API) → SQS `ai-catalog-events`(`screening.changed`·`movie.changed`) upsert(`version`이 큰 것만) → 10분 전체 대조 |
| `processed_message` | PK `message_id` | inbox(중복 무시) |
| `unmet_demand` | PK `id`, INDEX (`created_at`), (`category`) | `out_of_scope` 도구로 끝난 수요 1건 = 1행: `category`·`reason`·`question_hash`·`slots` JSON·`created_at`. 잡담·도구 미선택 폴백·기술적 SQL 거부(`REJECTED`)는 제외(통계 API 계약). **질문 원문·userId 없음** |

- 계정: `ai_app`(DML), `ai_migrator`(DDL), `ai_query`(NL2SQL 실행 전용, `movie`·`theater`·`screening` SELECT만, `MAX_EXECUTION_TIME` 5초)
- 6.4.1 DDL 원본은 `services/ai/db/migration/`. `movie`·`screening`에는 `version`(백필 전 0)·`deleted`·`changed_at`을 더 두고, 삭제 이벤트의 ID·마지막 버전을 보존하기 위해 공개 값은 NULL을 허용한다. FK는 없다(이벤트 순서 역전 허용). `starts_at`·`ends_at`·`fetched_at`·`changed_at`은 UTC `DATETIME(3)`, `business_date`·`start_hour`는 KST 기준이다. SQLite의 KST 문자열과 변환하는 연결 계층·삭제 행 제외는 6.4.2에서 구현한다
- `unmet_demand.reason`은 `VARCHAR(120) COLLATE utf8mb4_0900_bin`(완전 일치 집계), `question_hash`는 최대 64자(기존 로그의 HMAC 16자도 수용), `slots`는 JSON object 또는 NULL이다. `created_at`은 앱이 UTC로 넣고 질문 원문·userId 컬럼은 만들지 않는다
- 6.4.3 초기 저장은 기존 로그와 같은 파드별 HMAC-SHA256 앞 16자·정제 요약만 사용하고 `slots`는 `{}`로 둔다(자유 입력 유입 방지). DB에서는 짧은 질문·기호까지 원문 전체를 포함한 요약을 NULL 처리한다(기존 로그의 짧은 질문 예외와 구분). `created_at`은 UTC 밀리초로 내림해 자정 경계 반올림을 막는다. 저장은 250ms 이내 최선 노력·재시도 없음이며, 실패/시간 초과가 정상 채팅 답을 막지 않는다. 시간 초과 뒤 이미 실행 중인 쓰기는 늦게 커밋될 수 있다
- `ai_query`의 테이블 권한은 **ai 마이그레이션이 준다**(6.1.1): db-bootstrap은 계정만 만든다(권한 없음) — 그때는 테이블이 없고 MySQL은 없는 테이블에 SELECT만 줄 수 없다. 테이블을 만드는 마이그레이션 뒤에 `GRANT SELECT ON ai_db.movie TO 'ai_query'@'%'`(`theater`·`screening`도)를 넣는다. 그래서 `ai_migrator`만 `ai_db` 범위의 GRANT OPTION을 갖는다(다른 서비스의 migrator에는 없다). 세 테이블 밖의 권한을 주면 다음 db-bootstrap 실행이 실패한다. 5초 상한은 계정에 걸 수 없어 ai가 연결마다 세션에 건다

#### 6-5. 이용 안내 문서 (RAG, 6.4.7 — ADR-126)

`APP_AI_RAG_ENABLED=true`일 때만 쓴다(기본 `false`). DB·Valkey에 넣지 않는다 — 조각이 20개 안팎이라 파드 메모리로 충분하다(늘어나면 ai Valkey 벡터 인덱스로 옮긴다).

| 항목 | 내용 |
| --- | --- |
| 원본 | `services/ai/src/seatsac_ai/resources/guides.yaml` — 항목 하나가 조각 하나: `id`·`title`·`body`(300자 안팎) |
| 내용 | **SeatSAC 사이트 이용 안내만**: 예매 순서·좌석 선점 시간·결제·취소·관람등급 뜻·AI가 하는 일. 이 레포의 계약·문서로 확인되는 사실만 쓴다. 극장 시설·주차·매점처럼 우리 데이터에 없는 것은 쓰지 않는다(지어낸 답 방지 — 그런 질문은 계속 `OUT_OF_SCOPE`로 끝나 `unmet_demand`에 쌓인다). 롯데시네마 원문 금지 |
| 색인 | 기동 때 조각마다 임베딩(의미 캐시와 같은 모델, 384차원)을 계산해 메모리에 둔다. 고칠 때는 PR → 재배포 |
| 검색 | 질문 임베딩과 코사인 유사도 상위 `APP_AI_RAG_TOP_K`개 중 `APP_AI_RAG_MIN_SCORE` 이상만 (런타임 계약 9-1·9-2) |


### 7. MSA 고도화 추가분 (테이블 정의 그대로)

#### 7-1. 🏠 인스턴스

EKS의 서비스별 RDS 6개(ADR-115)는 **MySQL 1대 + 스키마 6개**로 합쳤다(ADR-131). 키 `DB_HOST_{SVC}`는 그대로 두어 나중에 나눌 수 있게 했다. Hikari 합은 런타임 계약 2장(≈ 80 < `max_connections` 200).

#### 7-2. 테이블 추가 (이름은 API 명세서 v1.5 27-1과 같다)

| 스키마 | 테이블 | 키·제약 | 비고 |
| --- | --- | --- | --- |
| `booking_db` | `checkout_saga` | PK `checkout_id` CHAR(36), UK `active_booking_id`, INDEX (`booking_id`, `created_at`), INDEX (`state`, `step_deadline_at`)(스윕) | `state`(STARTED·COUPON_RESERVING·PAYMENT_PREPARING·READY_TO_PAY·CHARGING·VERIFYING·CONFIRMED·COMPENSATING·FAILED·EXPIRED·COUPON_REJECTED·PAYMENT_RETRYABLE), `method`(TOSSPAY·CARD), `coupon_issue_id`(`VARCHAR(64)` — 계약의 불투명 문자열), ~~`discount_rate`~~ `discount_kind`(RATE·AMOUNT)·`discount_value`(계약 `coupon.discount {kind, value}`), `original_amount`·`discount_amount`·`final_amount`, `payment_id`, `checkout_json`(READY_TO_PAY 결제창 값), `failure_code`·`failure_reason`, `step_deadline_at`, `verify_attempt`, `last_unknown`(마지막 결과 불명 사유 — 재확인 간격 계산), `refund_notice`(WILL_REFUND_IF_PAID·REFUND_IN_PROGRESS — 만료 화면 안내), `trace_id`. ~~진행 중 체크아웃은 예매당 1건(앱이 확인)~~ → 진행 중 체크아웃은 예매당 1건 — 생성 열 `active_booking_id`(진행 중 상태일 때만 `booking_id`, 끝난 상태면 NULL)의 UK가 동시 요청까지 막는다(409 `CHECKOUT_IN_PROGRESS`). 끝난 행은 NULL이라 쿠폰 거절 뒤 같은 예매에 새 행을 만들 수 있다. PAYMENT_RETRYABLE도 끝난 상태(NULL). **saga 경로 예매의 기준은 이 표에 행이 하나라도 있는지**다(진행 중인지가 아니라) — 만료 처리·`GET /bookings/{id}`·선점 해제가 행이 있으면 payment를 조회하지 않고 saga 상태로 판단한다(끝난 saga에도 실패한 `current_payment_id`가 남아 동기 경로로 오인하지 않게) |
| `booking_db` | `booking` (기존) | 그대로 | `amount`는 선점 후 불변(원가). 할인·최종 금액은 `checkout_saga`에만, `booking.confirmed`의 `amount`(최종)·`discountAmount`로 내보냄 |
| `booking_db` | `processed_message` | PK `message_id`, INDEX (`received_at`) | 결과(reply) inbox. **7일 보존** — 매일 15:00(KST) 받은 지 7일 지난 행을 1,000건씩 지운다(payment와 같은 방식). 7일 뒤 DLQ에서 다시 보낸 결과는 saga 조건부 전이가 0행으로 끝낸다 |
| `booking_db` | `outbox_message` (기존) | 열 `aggregate_key VARCHAR(80) NOT NULL DEFAULT ''` 추가, UK (`event_type`, `aggregate_id`) → (`event_type`, `aggregate_id`, `aggregate_key`) | 명령·이벤트도 같은 표에 `event_type`으로. ~~결제 재확인은 새 행 `aggregate_id = {checkoutId}:{attempt}`~~ → `aggregate_id`는 BIGINT라 문자열을 넣을 수 없다 — `aggregate_id = bookingId` 그대로, 명령은 `aggregate_key` = `{checkoutId}:payment`(준비·청구), 결제 재확인 `{checkoutId}:verify:{attempt}`(새 `eventId`), 해제 `{checkoutId}:release:expire`(선점 만료)·`{checkoutId}:release:{결과 eventId 하이픈 없이}`(끝난 체크아웃에 온 늦은 승인마다 1행 — 36 + 9 + 32 = 77자 < 80). 기존 행·이전 버전 파드가 넣는 행은 `''`라 기존 유일 보장이 그대로다(블루/그린 중 두 버전 공존). 열 `destination VARCHAR(40) NOT NULL DEFAULT 'NOTIFICATION'`(지금 `NOTIFICATION`·`PAYMENT_COMMANDS` — `COUPON_COMMANDS`는 coupon `sqs` 어댑터, `BOOKING_EVENTS`는 6.2.4 SNS 발행 때 추가) — 릴레이가 보낼 곳을 고른다. 릴레이는 모르는 `event_type`·`destination` 행을 건너뛴다(더 새 버전에서 되돌려도 알림이 멈추지 않게). `booking.confirmed`는 행 2개(알림 큐 `aggregate_key=''` + SNS `aggregate_key='sns'`, **`eventId`는 행마다 새로** — `message_key` UK), BKG-07 취소는 SNS `booking.canceled{USER_CANCELED}` 1행(`aggregate_key='canceled'`, 동기·saga 공통) |
| `payment_db` | `processed_message` · `outbox_message` | 같은 구조. inbox INDEX (`received_at`) | 명령 inbox · 결과 발송. inbox는 **7일 보존** — 매일 15:00(KST, 노드가 켜져 있는 시간) 받은 지 7일 지난 행을 1,000건씩 지운다. 노드가 꺼진 날(주말)은 다음 실행에서. 7일 뒤 DLQ에서 다시 보낸 명령은 한 번 더 처리되지만 명령 처리가 멱등이다 |
| `payment_db` | `saga_payment` | PK `payment_id`, INDEX (`checkout_id`) | saga 명령으로 만든 결제 표시(`checkout_id`, `booking_id`). payment 스윕·포트원 웹훅이 이 결제를 APPROVED·FAILED로 닫으면 **같은 트랜잭션에 결과 이벤트**(`payment.approved`·`payment.declined`)를 outbox에 넣는다 — 체크아웃 중 booking은 payment를 조회하지 않기 때문. 동기 경로 결제는 행이 없어 지금과 같다. 열 `released_at`(booking이 `payment.release-requested`를 보낸 시각 — 이 결제는 더 이상 예매에 쓰이지 않는다. 이후 PAID로 확인되면 APPROVED 대신 FAILED(`BOOKING_EXPIRED`) + 환불 미완료 → 스윕 환불) |
| `payment_db` | `payment` (기존) | UK `uk_payment_booking_id`(`booking_id`) → 생성 열 `live_booking_id`(status가 PROCESSING·APPROVED일 때만 `booking_id`, 나머지 NULL) + UK. 몇 번째 시도인지는 booking `checkout_saga.attempt`가 기록한다(payment에는 열을 두지 않는다). 열 `check_attempt INT NOT NULL DEFAULT 0`·`next_check_at DATETIME(3) NULL`(D18, 확장 단계) — 포트원 응답이 없어 결제창 미완료 정리를 미뤘거나 환불이 아직 끝나지 않은 행을 **행마다** 1 → 2 → 4 → 8 → 15분, 그 뒤로 15분마다 다시 본다(동기·saga 공통). `next_check_at`이 NULL이면 기존 기준(생성 7분·손댄 지 60초). 15분 넘은 환불 미완료 지표 `payment_refund_unresolved_total`은 미룬 동안에도 스윕마다 센다 | ADR-24 11/24 보완 — 살아 있는 결제는 예매당 1건, 실패·취소 행은 여러 개 허용(saga 재결제). 인덱스 교체라 **배포 1회**(블루/그린 중 옛 버전도 「살아 있는 결제 2건」은 똑같이 막힌다). `failure_code` `BOOKING_EXPIRED` 추가 |
| `user_db` | `booking_history` | PK `booking_id`, INDEX (`user_id`, `confirmed_at`) | `status` CONFIRMED·CANCELED, `screening_id`, `seat_count`, `amount`·`discount_amount`(NULL 허용), `confirmed_at`·`canceled_at`. CANCELED가 이긴다(순서 역전). 6.3.4b: `user_id`·`seat_labels` JSON·`created_at`(첫 조회 채우기만 앎 — 이벤트 행은 응답에 `confirmed_at`)·`updated_at` 열 추가(응답 `MyBooking` 모양 그대로). canceled가 먼저 오면 `confirmed_at`이 빈 CANCELED 행을 먼저 만들고 목록에는 내지 않는다(늦게 온 confirmed가 상세만 채움). `EXPIRED`·`PAYMENT_FAILED` 취소는 무시 → local 모드 목록에 `PAYMENT_FAILED`·`EXPIRED`는 없다. 금액: 이벤트 `amount`는 쿠폰 뒤 최종 금액이라 덮고, 첫 채우기(booking 내부 API — 원가)는 비어 있을 때만 채운다(이벤트 없이 채우기로만 들어온 쿠폰 예매는 원가로 보인다) |
| `user_db` | `booking_history_sync` · `processed_message` | PK `user_id` · PK `message_id` | 사용자별 첫 조회 1회 sync 채움 기록 · inbox |
| `catalog_db` | `outbox_message` · ~~`screening.version` 열~~ `change_ledger`(6.3.4a) | outbox 컬럼·유일 제약은 booking과 같다(UK (`event_type`, `aggregate_id`, `aggregate_key`), `destination` 열만 없음) — `aggregate_id` = screeningId 또는 movieId, `aggregate_key` = `{version}`. 장부 PK (`aggregate_type` SCREENING·MOVIE, `aggregate_id`), `version` BIGINT·`content_hash`(공개 필드 SHA-256, 삭제면 NULL)·`deleted`·`changed_at` | `screening.changed`·`movie.changed` 발행, 복제본은 `version`이 클 때만 덮어씀. 같은 회차·영화가 바뀔 때마다 `version`이 올라 **변경 1번 = 새 행 1개**(booking 결제 재확인과 같은 `aggregate_key` 방식 — ID만 넣으면 두 번째 변경이 유일 제약에 걸리고, `aggregate_id`는 BIGINT라 `{id}:{version}` 문자열을 넣을 수 없다). catalog에는 쓰기 API가 없고 회차·영화는 시드 적재·TMDB 보충 SQL로만 바뀌어 **쓰기와 같은 트랜잭션에 outbox를 넣을 수 없다** → 변경 찾기(`APP_CATALOG_CHANGE_SCAN_INTERVAL` 1분)가 원본 공개 필드의 해시를 장부와 비교해, 차이마다 「장부 version + 1(조건부) + outbox 행」을 한 트랜잭션에 쓴다(파드 사이는 `GET_LOCK`). version을 `screening`·`movie` 열이 아니라 장부에 두는 이유: 시드 재적재는 행을 지웠다 다시 넣어 열 값이 처음으로 돌아가고, 지워진 행은 마지막 version을 남길 곳이 없다(계약: 삭제 뒤에도 version 보존·다시 생기면 더 큰 version). 트리거는 RDS(바이너리 로그)에서 `log_bin_trust_function_creators` 없이 만들 수 없어 쓰지 않는다. 스캔 사이에 여러 번 바뀌면 마지막 상태 하나로 나가고, 처음 켠 날은 회차·영화 전부가 version 1로 한 번씩 나간다 |
| `coupon_db` | `coupon_event` | PK `event_id` | `title`, `discount_rate`, `eligible_grade`(VIP), `total_quantity`, `starts_at`·`ends_at`. `issued_quantity`(6.3.2) — 발급 트랜잭션이 `issued_quantity < total_quantity`일 때만 +1(조건부 UPDATE, `coupon_issue` INSERT와 같은 트랜잭션). 총수량의 최종 방어선 — Valkey 재고 키가 틀려도 넘겨 발급하지 않는다 |
| `coupon_db` | `coupon_issue` | PK `coupon_issue_id` CHAR(36), **UK (`event_id`, `user_id`)**, INDEX (`user_id`, `state`) | `state` ISSUED·RESERVED·USED·EXPIRED, `expires_at`(= 이벤트 종료), `issued_at`·`used_at`. `claim_key`(6.3.2, 발급 요청의 `Idempotency-Key`) — `coupon:idem` 결과를 저장하지 못했어도 같은 키 재요청에 첫 201을 다시 준다(다른 키는 409 `COUPON_ALREADY_CLAIMED`) |
| `coupon_db` | `coupon_event_lock` | PK `lock_id`(1행 고정) | 이벤트 생성 직렬화(6.3.2) — 생성이 이 행을 `FOR UPDATE`로 잠근 뒤 기간 겹침을 확인·저장한다. 표가 비어 있어도 동시 생성 두 건이 둘 다 통과하지 않게 |
| `coupon_db` | `coupon_reservation` | PK `checkout_id`, INDEX (`coupon_issue_id`) | `state` RESERVED·RELEASED·USED·REJECTED. 체크아웃 1건 = 1행 — 반환이 예약보다 먼저 오면 RELEASED 행을 먼저 만들어 늦은 예약을 거절. 거절도 `REJECTED` + `reject_reason`으로 남겨 같은 checkoutId의 재시도(새 eventId)에 같은 결과를 다시 보낸다. 예약 성공 행은 `discount_rate`·`event_id`를 함께 둔다(재시도에 같은 할인율). 같은 `booking_id`의 다른 체크아웃이 쿠폰을 RESERVED로 잡고 있으면 새 예약이 넘겨받는다(이전 행 RELEASED·새 행 RESERVED, 쿠폰은 RESERVED 그대로 — 재결제 뒤 반환보다 예약이 먼저 처리돼도 거절하지 않게, `coupon.reservation-requested` 설명) |
| `coupon_db` | `processed_message` · `outbox_message` | 같은 구조 | 명령 inbox·결과 발송 |

- 6.2.4 booking 예매 이벤트(🏠 온프레미스는 SNS 대신 구독 큐마다 직접 발송, conventions 5장 — 아래 EKS 설명의 토픽 주소는 큐 주소 목록 `APP_MESSAGING_EVENTS_QUEUE_URLS`로 읽는다. 아웃박스 `destination = BOOKING_EVENTS`): **토픽 주소(`APP_MESSAGING_EVENTS_TOPIC_ARN`)가 있을 때만 행을 만든다**(토픽 전에 쌓이면 10회 재시도 끝에 FAILED — 그동안 빠진 이벤트는 user 복제본이 사용자별 첫 조회 때 동기로 채운다). `booking.confirmed`는 알림 큐 행 + SNS 행(`aggregate_key='sns'`, eventId 다름, D28), `amount`는 saga면 할인 뒤 최종 금액·`discountAmount`·`correlationId`(= checkoutId), 동기는 원가·0·null. `booking.canceled`는 BKG-07 취소 `{USER_CANCELED}`(`aggregate_key='canceled'`, D29)와 saga 보상·만료로 예매가 PAYMENT_FAILED·EXPIRED가 됐을 때 `{PAYMENT_FAILED | EXPIRED}`(`aggregate_key='canceled:{checkoutId}'` 46자, saga 전이와 같은 트랜잭션, `correlationId` = checkoutId). 예매가 PENDING으로 끝난 saga(재결제 대기 등)는 보내지 않는다
- 재고는 Valkey `coupon:stock:{eventId}`의 `DECR` 결과가 0 이상이고 DB 행 생성도 성공해야 확정. `INCR`로 되돌리는 것은 **`DECR`이 성공한 뒤**의 두 경우뿐이다 — 결과가 음수(매진 처리)이거나 DB INSERT가 실패했을 때. `DECR`이 실행되지 않았거나 실패했으면 `INCR`를 부르지 않는다(안 깎은 재고를 올리면 `total_quantity`를 넘겨 발급된다) — conventions 4장 `coupon:stock` 행과 같은 기준. DB UK `(event_id, user_id)`가 1인 1매 최종 방어선. 키가 없으면 `total_quantity − 발급 수`로 `SET NX` 재생성
- 재고 불변식은 `Valkey 재고 + 발급 수 ≤ total_quantity`(같다가 아니라 **이하**)다. `DECR`이 성공한 뒤 DB INSERT 전에 프로세스가 죽거나 `DECR` 응답을 받지 못하면(타임아웃) 그 1매는 되돌리지 않는다 — 결과를 모를 때 `INCR`를 부르면 안 깎인 재고를 올릴 수 있어서, **덜 발급되는 쪽**으로 틀리게 둔다(초과 발급 없음. 사용자가 다시 눌러도 UK `(event_id, user_id)`가 중복 발급을 막는다). 잃은 수량의 대조는 **발급이 멈춘 상태에서만** 한다: 이벤트가 끝난 뒤, 또는 운영자가 coupon을 멈춘 뒤 `total_quantity − 발급 수`로 키를 다시 쓴다. 발급이 도는 중에 키를 지우거나 다시 쓰면 그때 진행 중이던 발급 수만큼 더 나갈 수 있어서 하지 않는다(Valkey 재시작으로 키가 사라져 `SET NX`로 재생성되는 순간도 같다 — 드문 경우로 두고, 막으려면 6.3.2에서 INSERT 뒤 발급 수 확인을 넣는다). 이벤트 중 자동 복구(차감 기록을 따로 두고 스윕)는 넣지 않았다 — 1시간 이벤트에서 파드가 죽은 횟수만큼만 덜 나간다
- 이벤트 종료 스윕은 ISSUED만 EXPIRED. RESERVED는 booking의 use·release까지 그대로(1시간 넘으면 경보만)

#### 7-3. 체크아웃 상태 전이 (ADR-116, API 명세서 v1.5 21-2)

| 현재 | 다음 | 계기 | 보상 |
| --- | --- | --- | --- |
| — | STARTED | `POST /bookings/{id}/checkout`(예매 PENDING·선점 유효·마감 전·`current_payment_id` 없음 — 또는 마지막 saga가 PAYMENT_RETRYABLE, 예매당 3회까지) | — |
| STARTED | COUPON_RESERVING / PAYMENT_PREPARING (TOSSPAY) / CHARGING (CARD) | 쿠폰 있음 / 없음 → 명령 발송(같은 트랜잭션 outbox). **결제 명령을 처음 보낼 때** `attachPayment`로 paymentId를 붙인다 | — |
| COUPON_RESERVING | PAYMENT_PREPARING / CHARGING | `coupon.reserved` → 금액 확정 + `attachPayment` + 결제 명령 | — |
| COUPON_RESERVING | ~~FAILED~~ **COUPON_REJECTED**(끝) | `coupon.reservation-rejected`(`failure.code` `COUPON_NOT_USABLE`) | **없음** — 예매 PENDING·좌석 HELD·`expires_at` 그대로(선점 시간을 늘리지 않는다). 사용자는 최초 선점 5분 안에 다른 쿠폰이나 쿠폰 없이 `POST …/checkout`을 다시 보낸다(새 행). paymentId를 쿠폰 단계에서 붙이지 않는 이유: 붙어 있으면 기존 만료 처리가 결제 중으로 보고 만료를 유예만큼 미룬다 |
| PAYMENT_PREPARING | READY_TO_PAY | `payment.prepared` | — |
| ~~PAYMENT_PREPARING~~ | ~~CHARGING (CARD)~~ | ~~`payment.charge-requested` 발송~~ → CARD는 결제 준비 단계가 없다(위 두 행) | — |
| READY_TO_PAY | VERIFYING | `POST …/checkout/confirm` → `payment.verification-requested` | — |
| READY_TO_PAY·VERIFYING·CHARGING | CONFIRMED | `payment.approved` + 예매가 **PENDING일 때만** → 예매 CONFIRMED(4장, 동기 경로와 같은 `BookingPaymentResultApplier`) + `coupon.use-requested`. READY_TO_PAY가 들어간 이유: 사용자가 결제 뒤 확인 요청 없이 떠나도 포트원 웹훅·payment 스윕이 결제를 닫고 결과 이벤트를 낸다(`saga_payment`) | — |
| VERIFYING·CHARGING | COMPENSATING → FAILED | `payment.declined`(`PAYMENT_DECLINED`) — `retryable=false`이거나 플래그 `APP_CHECKOUT_PAYMENT_RETRY_ENABLED` off이거나 3회째 | `coupon.release-requested` + 좌석 해제(PAYMENT_FAILED) + `booking.canceled` |
| VERIFYING | **PAYMENT_RETRYABLE**(끝) | `payment.declined{retryable: true}`(포트원 FAILED 확인 — 돈이 안 빠짐) + 플래그 on + 3회 미만 | 좌석·예매·`expires_at` 그대로, 쿠폰만 반환(다음 시도에서 다시 예약). 다음 시도는 `current_payment_id`를 비교 후 교체(`replacePayment`)하고 새 결제를 만든다 |
| COUPON_RESERVING·PAYMENT_PREPARING | COMPENSATING → FAILED | 단계 기한 ~~30초~~ **10초**(`STEP_TIMEOUT`) — **돈이 움직이기 전 단계만**(정상 왕복 1~3초, 최악 약 6초) | 위와 같음. 쿠폰은 예약 여부를 몰라도 반환 명령을 보낸다 |
| VERIFYING·CHARGING | (그대로) | 재확인 기한 안에 결과 없음 · `payment.result-unknown` | **보상하지 않음** — 새 `eventId`로 `payment.verification-requested` 재발송. ~~간격 ⏳(5초 고정 제안), `expires_at + APP_PAYMENT_PENDING_GRACE`(2분)까지만 보낸다~~ 11/24 간격: `NOT_YET` 5초, 무응답(포트원·payment) 5 → 10 → 20 → 40초 …, ±20% 흔들림, **`expires_at`까지만** |
| ~~진행 중 어디서나~~ READY_TO_PAY·VERIFYING·CHARGING | ~~COMPENSATING → EXPIRED~~ ~~**예매 상태를 따라** CONFIRMED / FAILED / EXPIRED~~ 11/24 **EXPIRED** | ~~예매가 PENDING을 벗어남. paymentId가 붙은 예매는 기존 만료 처리(`HoldExpiryService`)가 선점 만료 + 유예 2분 뒤 payment를 조회해 닫는다 … 대략 7~9분에 닫힌다~~ **선점 5분.** 기존 만료 처리(`HoldExpiryService`)가 saga 행이 있는 예매는 유예·payment 조회 없이 바로 EXPIRED(좌석 해제). saga 스윕(1초)이 「진행 중인데 예매가 PENDING이 아닌」 saga를 EXPIRED로 닫는다(다른 트랜잭션 — 중간에 죽어도 다음 스윕이 처리) | 쿠폰 반환 + `payment.release-requested{HOLD_EXPIRED}`(결제가 붙어 있을 때) + `booking.canceled{EXPIRED}`. 환불은 payment가 맡는다(해제된 결제가 PAID로 확인되면 FAILED(`BOOKING_EXPIRED`) → 스윕 환불). `refund_notice`: 결제 여부를 모르면 `WILL_REFUND_IF_PAID`, 결과 불명이었으면 `failure.reason` `PAYMENT_RESULT_UNKNOWN` |
| EXPIRED | (그대로) | 늦은 `payment.approved`(확정 조건 `expires_at > :now`를 못 넘음) | 확정하지 않는다. `refund_notice` → `REFUND_IN_PROGRESS`, `payment.release-requested`를 **한 번 더**(명령이 유실된 경우 대비, 멱등) |

- 4장 규칙 그대로: 모든 전이는 `WHERE state=:expected` 조건부 UPDATE, 이미 처리된 결과 메시지는 inbox·0행으로 무시. 결과 소비자·스윕은 블루/그린 preview 파드에서도 돈다(이전 버전과 호환)
- `GET /bookings/{id}`는 체크아웃 진행 중이면 payment를 부르지 않는다(동기 대조 없음)

---

# 5. 결정 요약 (ADR) (`docs/decisions.md`)

> 기준 2026-12-18 · 🏠 온프레미스 폐쇄망 전환. 원본은 노션 「결정 사항」(번호 = 노션 번호). 이 문서는 **지금 유효한 결론**만 한 줄씩 둔다.
> 1장이 온프레미스 결정(ADR-127~138)이고, 2장은 그 결정이 덮은 EKS 시절 결정의 대응표, 부록 A는 EKS 시절 결정 요약 원문이다(덮인 행은 2장을 따른다).

---

### 1. 🏠 온프레미스 폐쇄망 (2026-12-18, ADR-127~138)

| ADR | 결론 | 덮는 것 |
| --- | --- | --- |
| 127 | **온프레미스 폐쇄망 전환**: 데스크탑 1대(i5-3470 4스레드·16GB·SSD 240GB, Ubuntu 24.04, KVM) 위에서 운영한다. **준폐쇄망** — 밖으로 나가는 연결은 Cloudflare Tunnel(외부 노출)과 LiteLLM → Gemini(LLM) 두 개뿐. 1인 운영, 환경 이름 `onprem`. 계약은 하위 호환(지우지 않고 플래그로 끈다) | 7·34·36·52 |
| 128 | **Kubespray(kubeadm) + KVM VM 3대 + Ansible**: `cp-1`(2vCPU·3GB) · `worker-1`·`worker-2`(각 2vCPU·5GB), CNI Calico. 호스트·VM·클러스터 설치는 Ansible(`infra/ansible`), 클러스터 위는 ArgoCD. Terraform·IAM·OIDC 역할은 쓰지 않는다(`legacy-eks/`에 보관) | 7·46·47 |
| 129 | **외부 노출 = Cloudflare Tunnel → Envoy Gateway(Gateway API) + MetalLB L2**. TLS는 Cloudflare 엣지, WAF·요청 수 제한은 Cloudflare 무료 규칙, `/ops/*`는 Cloudflare Access(허용 이메일)로 한 겹 더. Ingress NGINX는 쓰지 않는다(2026-03 유지보수 종료) | 9·31·62·124 |
| 130 | **Keycloak(OIDC)**: realm `seatsac`, 공개 클라이언트 `seatsac-web`(코드 + PKCE), 그룹 `VIP`·`ADMIN`, 토큰 클레임 `groups`·`azp`(표준). gateway·ops-api 설정 `APP_OIDC_*`. 프로필 email·name은 토큰 클레임(외부 조회 없음). 자체 가입 화면(이메일 인증 없음) | 37·54(프로필 부분)·118·119 인증 부분 |
| 131 | **MySQL 1대(StatefulSet) + 스키마 6개**, Valkey 2개(일반·ai) 단일. 복제·Multi-AZ 없음. 키 `DB_HOST_{SVC}`는 유지(값이 같음). 스키마·계정은 gitops db-bootstrap Job | 3·33·61·115·122(데이터 부분) |
| 132 | **ElasticMQ + 큐 직접 팬아웃**: SQS API 그대로(엔드포인트만), SNS 대신 보내는 서비스가 구독 큐마다 발송(아웃박스 행마다 다른 `eventId`, 알림은 기존 `NOTIFICATION` 행). 큐 접두사 `cinema-onprem-`. 알림 Lambda → `notification` Deployment | 117(SNS 부분)·30(Lambda 부분) |
| 133 | **Sealed Secrets**: gitops에 암호문만, 컨트롤러 개인 키는 호스트 밖 비공개 백업 | 10·123 |
| 134 | **반입 흐름**: GitHub(원본, Public) → 망 밖 CI(테스트·Trivy·gitleaks·이미지 빌드) → 반입 묶음(`docker save` tar·Helm 차트·Kubespray 오프라인 파일·apt 미러·gitops 스냅샷) → 호스트 Zot 레지스트리·Gitea 미러 → ArgoCD. 망 안에서는 빌드하지 않는다 | 73·74·75·46(CI 부분) |
| 135 | **LLM = LiteLLM → Gemini 무료 티어**: ai는 Anthropic SDK 그대로, `base_url`만 LiteLLM(Anthropic 형식 `/v1/messages`). 모델 별칭 `seatsac-chat`. 한도는 앱(분당 10·하루 100·동시 1)과 LiteLLM 가상 키에 **이중**으로. 무료 티어는 입력이 제품 개선에 쓰일 수 있다 — LLM에는 질문·스키마·SQL만 보낸다. AI 데모 수치는 Gemini 기준선으로 새로 잰다 | 83 |
| 136 | **결제 = 모의(CARD)만**: 포트원 끔(`APP_PORTONE_ENABLED=false`, 웹훅 라우트 없음). 화면 체크아웃도 CARD를 쓰도록 `APP_PAYMENT_MOCK_OPEN=true`(허용 키 없이). 카드 끝 0000·1111·9999 규칙 그대로 | 112 |
| 137 | **ops-api 리포트 = Loki 직접 조회**: Athena·S3·Glue·내보내기 CronJob 대신 Loki `query_range` → CSV를 ops-api가 직접 준다(`GET /ops/reports/errors/{queryId}/csv`, 외부 API 38개) | 121 |
| 138 | **Karpenter·가동 스케줄 폐기, 상시 가동**. 가용성은 worker 2대 + replicas 2 + topologySpread(노드 이름). 장애 시연 = worker VM 강제 종료(`virsh destroy`). 백업 = mysqldump·etcd 스냅샷 → 호스트 디스크 | 122·34(가동 정책) |

### 2. 🏠 덮인 EKS 결정 대응표

| EKS ADR | 내용 | 지금 |
| --- | --- | --- |
| 3·33·61·115 | RDS(1대 → 서비스별 6대) | 131 |
| 7·34·122 | EKS 노드·밤 끄기·Karpenter·NAT·Multi-AZ | 128·138 |
| 9·31·124 | CloudFront·ALB·WAF·원본 HTTPS | 129 |
| 10·123 | Terraform Secret → External Secrets | 133 |
| 37·118·119 | Cognito(그룹 `VIP`·`ADMIN`) | 130 (그룹 뜻은 그대로) |
| 46·47 | GitHub OIDC → AWS 역할, IAM + MFA | 128·134 (kubeconfig 관리자 1명 + 맥북 SSH) |
| 73·74·75 | ECR·gitops Public·레지스트리 주소 숨김 | 134 (Zot·Gitea, 내부 주소는 공개해도 됨) |
| 83 | Claude API 직접 | 135 |
| 112 | 포트원 + 토스페이 | 136 |
| 117 | SNS + SQS | 132 (SQS 구조·inbox·outbox는 그대로) |
| 121 | Loki → S3 → Athena 리포트 | 137 |
| 64·87 | 4인 일정·머지 동결(rc1·rc2·M6·발표 마감) | 1인, 승인 0명 + 필수 검사(repo-workflow 3장) |

그대로 유효한 결정(예): 4·5·11·19·22·44(좌석·선점·만료), 8·35·58·78(블루/그린·자동 롤백), 23·32·38·54·55(계약·동기 통신), 56(공통 모듈), 63(토큰 메모리 저장), 82·84·85(ai 구조), 113(Loki — 저장만 파일시스템), 116(saga), 120(`ai_db`), 126(RAG·백로그 워크플로우).

---

## 부록 A. EKS 시절 결정 요약 (2026-10-22 ~ 11-29, 원문)

### A1. 범위·일정·사람

| ADR | 결론 | 비고 |
| --- | --- | --- |
| 1 · 50 | ~~서비스 5개, AI 제외(10/22)~~ → **82로 대체**: 서비스 6개(ai 추가) | 26 → 83으로 대체 |
| ⚠️AI 82 | AI 재도입: **Python(FastAPI) `services/ai`, 사용자 챗봇만**(로그인 필수, `/api/ai/**`). 질문 처리 정확 일치 캐시 → 의미 캐시 → 프리셋 → NL2SQL, "내 예매"는 공개 API. 담당 **김서현**. 데모는 1차 11/16(무중단·좌석) + **2차 11/17(AI)** | 1·50 대체, 52·53 보완. 관리자 NL2SQL·추천(AI-08) 제외 |
| ⚠️AI 83 | LLM은 **Claude API(Anthropic 직접) `claude-sonnet-5-5`**, 도구 호출로 프리셋/SQL 선택, 프롬프트 캐싱. 키: staging `ai-secrets`(Terraform sensitive), 로컬 개발 전용 키 `.env`(커밋 금지). Anthropic 월 지출 한도 $90(11/13 $20에서 상향 — 11/20 발표까지만 쓴다), 사용자당 동시 1·분당 10·하루 100(staging은 11/18 발표 전 테스트용으로 분당 600·하루 300 — gitops #29, 키 폐기까지. 동시 1·월 지출 한도는 그대로) | 26 대체. Bedrock 안 씀(Pod Identity 불필요) |
| 52 | (⚠️AI 82 보완: 11/17 AI 2차 데모 추가) 데모는 **무중단 배포 · 실시간 좌석** 2개로 확정. 실시간 좌석 데모에 동시성 테스트(같은 좌석 100명 → 성공 1명) 포함 | 선점 전략 비교는 여유 시 |
| 45 | 선점 전략 비교(db-lock/redis): 지금은 3.2.2에 `SeatHoldStrategy` 인터페이스만, db-lock은 잠글 행·만료 처리 **설계 초안만**(남궁일). 구현·측정은 최후 순위(4.2 때 여유 시) | 새 노드 불필요 |
| 53 | 김서현은 일정에서 제외. 필요하면 개발·인프라/DevOps의 WBS 하나씩 맡긴다 → ⚠️AI **82로 보완: AI는 김서현 고정 담당**(11/2) | 4.1.2 김서현·한채연, OPS-07 코드 김종식 |
| 25 | Payment 백엔드는 남궁일, 결제 화면은 한채연 | |
| 2 | 롯데시네마 좌석 배치·하루 편성만 로컬에서 1회 수집 → 비공개 `lotte-seed` 시드 | 실시간 연동·예매 호출 없음 |
| 15 · 16 | ⏳ 스크린 위치(GetSeats `ScreenSeatInfo` 사용 가정) · 수집 방식(로컬 1회 가정) — 한채연 확인 예정 | |

### A2. 데이터·실시간

| ADR | 결론 | 비고 |
| --- | --- | --- |
| 3 · 33 · 61 | RDS **MySQL 8.4** 1대(**Single-AZ**, `db.t4g.small`, TLS 강제, 마스터 비밀번호는 RDS 관리 Secrets Manager) + 서비스별 스키마·계정 | Multi-AZ·AZ 장애 실험은 시간 남을 때. 🆕 **→ 115·122로 대체**(서비스별 인스턴스·Multi-AZ) |
| 33 · 59 | ElastiCache **Valkey 8.2 `cache.t4g.micro`**, `noeviction`, `notify-keyspace-events Ex`, 메모리 80%·Evictions 경보 | 부하 테스트에서 70% 넘으면 t4g.small |
| 57 | DB 마이그레이션은 ArgoCD **Flyway 훅 Job**(`{svc}_migrator`, Sync 단계 wave -1 — ConfigMap 다음·앱 전, 실패 시 sync 중단), 앱은 Flyway 끔. 스키마·계정·Secret은 Terraform(`envs/staging-k8s`)이 클러스터 안 Job으로 생성(3.1.12) | 처음 "PreSync"였으나 첫 배포 때 ConfigMap보다 먼저 돌아 Sync wave -1로 변경(10/23) |
| 60 | 리포트 뷰 만들지 않음(catalog V2 머지 안 함, ⚠️AI 재도입 후에도 유지 — 84) · payment `PROCESSING` 30초 초과는 기동 시 `FAILED(PROCESSING_TIMEOUT)`(MOCK 행만) · ~~`pg_provider`는 `MOCK`만~~ → 112로 대체(`PORTONE` 추가) | |
| 4 | 좌석 이벤트: Valkey Pub/Sub `seat-events:{회차}` → SSE, 놓치면 BKG-01 스냅샷 | 유실 허용 |
| 5 | 선점: Valkey `SET NX EX {선점 TTL}`(`APP_SEAT_HOLD_TTL_SECONDS`, 기본 300초, 30~600)(Lua로 여러 좌석 원자적) + 그 시점 RDS PENDING 예매 | |
| 11 | 한 번에 최대 4석 | |
| 19 | 멱등: `Idempotency-Key` + Valkey `idem:{userId}:{키}` 24시간 + 유일 제약(`booking_seat`, `current_payment_id`) | |
| 22 | 내부 브로커 없음: Pub/Sub + keyspace 알림 + sorted set | 만료 반영 2초 초과 시 재검토. 🆕 좌석 실시간은 그대로, 서비스 간 비동기는 **117(SNS/SQS)** 로 보완 |
| 44 | 만료: keyspace(Ex) + `hold-expiry` 1초 스캔 + RDS 10초 스캔, 조건부 UPDATE로 한 번만 | 노션 본문 "ADR-21" = 이 항목 |
| ⚠️AI 84 | AI 데이터: **ai 파드 메모리 SQLite 스냅샷**, CloudFront 공개 API로만 적재(오늘 1분·나머지 10분). RDS·기존 Valkey·리포트 뷰·`ai_readonly` 없음. 실행은 읽기 전용·5초·500행, SQL 검증 sqlglot(SQLite). 포스터·시드 원본 미포함 | 기존 MSA DB를 건드리지 않음. 60 유지. 🆕 **→ 120으로 보완**(`APP_AI_DATA_SOURCE=db`면 자기 `ai_db`) |
| ⚠️AI 85 | AI 캐시: 새 ElastiCache **`cinema-staging-ai-valkey`** `t4g.micro`(벡터 검색, `noeviction` + 모든 키 TTL — 한도 키 보호, 예약 메모리 50%). 정확 일치 + **의미 캐시**(로컬 임베딩 `paraphrase-multilingual-MiniLM-L12-v2`, 슬롯 치환 뒤 임베딩, 유사도 0.92) + 세션(사용자별 키) + 사용 한도. 개인 질문은 캐시 안 함 | 59는 기존 Valkey에만 해당(그대로) |

### A3. 서비스 간 통신·계약·결제·알림

| ADR | 결론 | 비고 |
| --- | --- | --- |
| 23 · 32 | REST 동기(RestClient + Resilience4j), 연결 1초·응답 3초(catalog→booking 300ms), 서킷 50%·10초, OpenAPI 계약 + CI | p95 초과 시 gRPC. 🆕 동기 호출은 **유지**, 체크아웃은 116(saga)·117(메시징)으로 보완 |
| 38 · 54 | 계약 기준은 API 명세서 v1.1 + 2.2.4 v0.3 정리: 비페이징 목록 `{items}`, 오류 `details` 항상 배열, Cognito 조회 실패 503 `IDENTITY_UNAVAILABLE`, 내부 회차 API `seatIds` 삭제, `GET /internal/theaters` 신설 | `docs/contracts.md` |
| 55 | 계약 강화(구현 전 일괄): `booking.confirmed` 필드 3개 필수, traceId `^[0-9a-f]{32}$`, 오류 traceId null 불가. 첫 계약 PR만 `contract-break-ok`, 라벨은 구현 시작 엔드포인트·M3 이후 금지 | |
| 62 | Gateway 요청 수 제한 미도입(`rl:` 키·429 없음) | 🆕 ⏳ 재검토 중 — 124(WAF IP 요청 제한)로 대신할지 |
| 24 | 결제는 예매당 1회, 실패하면 PAYMENT_FAILED + 좌석 해제 | 20 폐기. 🆕 11/24 보완(노션 ADR-24): **saga 경로만** 결제 시도는 여러 번이되 살아 있는 결제(PROCESSING·APPROVED)는 예매당 1건 — payment UK `uk_payment_booking_id` → `live_booking_id`, 다음 시도는 앞 결제가 포트원 FAILED로 확인된 뒤에만, 예매당 3회, 플래그 `APP_CHECKOUT_PAYMENT_RETRY_ENABLED`(기본 off). 동기 경로는 예매당 1회 그대로 |
| 13 | 모의 결제: 거절도 200 + status, 카드 끝 0000 거절·1111 잔액 부족·9999 5초 지연 후 승인, `PROCESSING` | 롤백 지표에서 거절 제외. **112로 부분 대체** — 화면은 토스페이, 모의는 테스트·분석 전용 |
| 112 | 결제는 **포트원(PortOne) V2 + 토스페이**(간편결제, `payMethod EASY_PAY`). 화면은 토스페이만. 두 단계: `POST /bookings/{id}/payments`(준비, paymentId 발급) → 결제창 → `POST /bookings/{id}/pay {method: TOSSPAY, paymentId}`(payment가 포트원 단건 조회로 PAID·금액 검증). 웹훅 `Transaction.Paid` 병행(본문 불신). 모의(`CARD`)는 테스트·분석 전용 — 헤더 `X-Payment-Mock-Key`가 맞을 때만(화면에는 없음). paymentId는 booking 발급 UUID 그대로. 결제창 미완료 정리: payment 7분, booking 만료+2분 | 11/13. 결제 경로 매트릭스 `docs/payment-paths.md`. 13 부분 대체·60 대체. 계약 PR #115는 `contract-break-ok`(55의 「M3 이후 금지」 예외 — 응답 enum 값 추가뿐이고 소비자인 화면·booking이 같은 기간에 함께 바뀐다). 일정은 #121(64 개정)로 동결 없음 |
| 30 · 51 | 예매 완료 알림: booking만 SQS 발행(아웃박스 + 릴레이) → Lambda(로그), DLQ 3회. **OPS-08 일별 집계는 제외** | |
| ⚠️AI (번호 미정 — 노션 등록 후 확정) | **채팅으로 좌석 잡기**(3.4.19): ai가 **사용자 확인 뒤에만** 공개 API `POST /seats/hold`를 대신 부른다 — ai가 부르는 쓰기 API는 이것 하나(결제·취소·예매 변경은 계속 금지). 조건: ① 확인 버튼 + 일회용 확인 ID(대기 행동 `ai:pending:{userId}:{sessionId}` 2분, 한 번만 — 타이핑한 「좌석 잡기」는 확인이 아님) ② 플래그 `APP_AI_SEAT_HOLD_ENABLED` **기본 켜짐**(머지·배포 = 사용자에게 열림). 끄는 방법: gitops `overlays/staging/ai`의 `ai-config`에 `APP_AI_SEAT_HOLD_ENABLED=false` 한 줄(ai만 롤링 재시작) — 끄면 Claude 도구·system·처리 경로가 좌석 잡기가 없던 때와 같다. 켜져 있어도 ai Valkey·`PUBLIC_API_BASE_URL`이 없으면 꺼진 것으로 동작 ③ `PUBLIC_API_BASE_URL`(CloudFront → gateway)로만 — 클러스터 안 주소·내부 API·RDS·기존 Valkey 금지 ④ 확인 요청에 실려 온 사용자 `Authorization` 그대로(저장·로그 금지, ai 자체 권한으로 예매하지 않음) ⑤ 결제는 화면에서(ai는 `bookingId`·`screeningId`만 주고 화면이 링크를 만든다) ⑥ 좌석은 사용자 메시지 원문에 적힌 것만(추천·자동 선택 없음, 최대 4석) ⑦ 좌석 현황·예매 결과는 Claude에 보내지 않고 캐시·세션 문맥·로그에도 좌석 이름·예매 ID를 남기지 않는다(결과 코드만) ⑧ 확인 요청 때 만든 `Idempotency-Key` 하나로만, 시간 초과·연결 오류면 같은 키로 1회 재시도 | **⏳ 팀 합의 필요**(기본 켜짐이라 합의 뒤에 머지한다). 82(사용자 챗봇 = 조회)·84(ai는 공개 API를 읽는다) 보완. booking·catalog·gateway 변경 없음. 하나라도 못 지키면 `false`로 끈다 — 끄면 즉시 기존 동작(코드 제거 없이). 확인 1번에 booking 쓰기 1~2회 + 확인 요청 1건당 공개 API 읽기 2회, 좌석 데모·부하 테스트 중에는 기존 규칙대로 `ng-ai` 0대라 좌석 잡기도 나가지 않는다(런타임 계약 9-2). `.coderabbit.yaml` Authorization 규칙·런타임 계약 6·9장 함께 수정 |

### A4. 인프라·배포

| ADR | 결론 | 비고 |
| --- | --- | --- |
| 7 · 34 | (⚠️AI 86 보완: `ng-ai` 추가) EKS On-Demand **t3.xlarge 2대**(ng-a 1 · ng-c 1 — 11/14 t3.large에서 변경: 4.2.1 선점 p95가 파드 CPU에 묶여, 부족하면 한 단계씩 올림. `ng-ai`는 t3.large 그대로, 변수 분리). 환경은 **staging 하나**. 평일 밤·주말 노드 0대(월~금 08:23 켜기·23:07 끄기 KST, 3.1.14 — 실행은 EventBridge Scheduler, GitHub Actions는 백업·수동), 데모 주간 11/16~20 24시간. 비용 경보 Budgets 월·일 | 노션 ADR-7 제목 "3대"는 이전 값. 🆕 **→ 122로 보완**(Karpenter·AZ 분산) |
| 8 · 35 · 58 | Kustomize + ArgoCD. booking·gateway만 블루/그린(5xx 1%·결제 timeout/error 5% 롤백, scaleDown 60초), 나머지 롤링. 프로브·자원·HPA·메트릭·Secret·NetworkPolicy는 `docs/service-runtime-contract.md` | 동시 블루/그린 금지 |
| 9 · 31 | CloudFront + S3(OAC), 기본 도메인 HTTPS, `/api/*` → ALB, CORS 없음. 사용자 도메인은 **선택으로 추가**(3.1.23 — 기본 도메인은 그대로, Route 53 등록은 Terraform 밖, `var.custom_domain`, apex만. CloudFront → ALB 구간은 기본 HTTP — HTTPS 원본은 **발표 뒤 선택 적용**: `var.api_origin_https` `off`(기본) → `prepare`(원본 이름 `origin.<도메인>`·ap-northeast-2 ACM 인증서·ALB SG 443) → gitops Ingress 443 리스너 → `on`(CloudFront 원본 `https-only`), 런북 7-8) | 31의 httpOnly 쿠키는 37·63으로 대체. 🆕 124에서 `api_origin_https` **`on`** |
| 78 | (⚠️AI 86 보완: gateway 5xx 쿼리에 `uri!~"/ai.*"`) 블루/그린 분석 트래픽: 분석 중 AnalysisTemplate Job(k6, 조회만)이 `{svc}-preview`로 직접 요청, `/actuator` 제외 요청 ≥ 20건/분을 같이 판정(트래픽 0 = 실패). 실패하면 abort(전환 없음) → gitops 태그 revert PR. 실패 버전 시연은 gitops 설정 PR로 의존 서비스 주소를 깨뜨리는 방식 | ⏳ 남궁일 확인(결제 경로 트래픽·시연 방식) |
| 10 | 관측은 Prometheus·Grafana, 비밀 값은 Terraform이 만드는 K8s Secret | ~~External Secrets는 확장~~ 🆕 **→ 123으로 대체**(ESO). Loki는 113으로 보완, 121로 확장 |
| ⚠️AI 86 | AI 격리: 전용 노드그룹 **`ng-ai`**(t3.large 1대, 라벨·taint `cinema/workload=ai`, 평소 desired 0, 스케줄 대상 제외) · 별도 Application **`cinema-ai`**(`argocd_apps.tf`, 다른 Application 수정 없음) · gateway 플래그 `APP_AI_ENABLED`(꺼지면 `/api/ai/**` 404) · 분석 쿼리 `/ai` 제외 · `base/ai/networkpolicy.yaml`만 신규(gateway·monitoring → ai) · ai는 클러스터 안 gateway를 부르지 않고 CloudFront 공개 주소 사용 | 7·34·58·69·78 보완 |
| 36 · 39 | AWS 아키텍처 = 위 결정들의 합. 노션 ADR-36(10/18 v3)은 이전 스냅샷 | |
| 46 | GitHub Actions → AWS OIDC. 역할 `cinema-gha-ecr-push`·`cinema-gha-tf-plan`·`cinema-gha-frontend-deploy`·`cinema-gha-cluster-schedule`(3.1.14). CI는 apply 안 함 | `infra/terraform/global` |
| 47 | 팀 접근: IAM 역할 + MFA(Identity Center 미사용). `cinema-admin` = 김종식 + **백업 남궁일**, `cinema-developer` = 전원. 프로필 `seatsac-user`·`cinema-dev`·`cinema-admin` | 회의록3 |
| 74 | ⚠️ `SeatSAC-gitops` **Public**(GitHub 무료 플랜은 Private 레포에 ruleset을 적용하지 않음). 계정 ID·엔드포인트는 gitops에 두지 않는다: 엔드포인트 = Terraform ConfigMap `cinema-infra-endpoints` + `${키}`, ECR 레지스트리 = Terraform이 만드는 서비스 ArgoCD Application의 `kustomize.images`, gitops에는 태그만. ArgoCD는 HTTPS로 읽음(자격 증명 없음) | 10/25. 대안: Private + ruleset 없이 운영(직접 push 위험), 유료 플랜 |
| 113 (가번호) | 로그 저장소 **Loki**(SingleBinary 1개, 청크·인덱스 S3 `cinema-staging-loki-{계정ID}` — EBS CSI가 없어 PVC 대신 S3, Pod Identity `cinema-staging-loki-pod`, 보존 7일·수명 주기 14일) + 수집 **Alloy**(파드 1개가 Kubernetes API로 `cinema-staging` 파드 로그만 읽음 — DaemonSet·hostPath 없음, Role 범위, gateway `clientIp`는 저장 전 `***`). 라벨은 `namespace`·`app`·`container`·`pod`만(traceId·userId는 `\| json`). 조회는 NetworkPolicy로 Grafana·Alloy만. 로컬 디스크가 emptyDir라 파드 교체 때 삭제 대기 청크는 S3 수명 주기(14일)가 지운다. 버킷 이름은 계정 ID가 들어가 Terraform ConfigMap `monitoring/loki-storage` → Loki `-config.expand-env`. Grafana 데이터소스 uid `loki`. 알림 Lambda 로그는 CloudWatch 그대로. **발표 전(11/18~19) 적용** — 시연·측정·녹화가 없는 시간에, 머지 마감(11/20 07:00) 전. 새 파드 2개는 requests 합 250m·640Mi로 작고 서비스 경로 밖이다. 이미 잰 p95·HPA는 Loki 없는 환경 기준으로 그대로 둔다(런북 6-J) | 10 보완. 노션 등록 후 번호 확정 |

### A5. 인증·화면·코드·프로세스

| ADR | 결론 | 비고 |
| --- | --- | --- |
| 37 | Cognito 사용자 풀(Hosted UI, 코드 + PKCE), Gateway가 Access Token을 JWKS로 검증 → `X-User-Id`(= sub)·`X-User-Role` | 11/14 관리자 역할 제거: `X-User-Role`은 항상 `USER`, `/api/admin/**`·관리자 API·화면 없음(Cognito `ADMIN` 그룹은 쓰지 않음). ADR 번호는 노션 등록 후. 🆕 **→ 118·119로 보완**: Cognito 그룹 `VIP`(gateway `X-User-Grade`)·`ADMIN`(ops-api `/ops`만, gateway `/api/admin/**`는 계속 없음) |
| 63 | 화면 토큰 저장은 **메모리**(`InMemoryWebStorage`), localStorage 금지. 새로고침은 Cognito 세션으로 재발급 | |
| 56 | 공통 코드: 같은 레포 공유 모듈(`libs/common-*` + `build-logic`), 패키지 `com.seatsac.{service}`·`com.seatsac.common.{core,web,test}`. `libs/` 변경 승인 2명 | 최종 결정 21번 "복사" 대체 |
| 48 · 64 | 레포 `SeatSAC`·`SeatSAC-gitops`, 브랜치 `{type}/{기능ID 또는 WBS ID}-{설명}`, ~~데모 주간 11/16~20 머지 금지~~(11/14 삭제 — QA·피드백 반영, 시연·측정 중에는 머지하지 않음. 발표 당일 마감 booking·gateway 11/20 05:00·그 밖 07:00), 태그 rc1 11/6·rc2 11/13·v1.0.0 11/20(마감 뒤), Lambda Python, 이슈는 노션 WBS만 (⚠️AI `services/ai` 다시 생김 — 82) | `docs/repo-workflow.md` |
| ⚠️AI 87 | AI 일정·머지: **rc1(11/6)** gateway 라우트(플래그 off)·분석 쿼리 제외 머지, ai 인프라·골격은 플래그 off로 staging 배포 가능 · **M6(11/9~13)** `services/ai/**`·`contracts/openapi/ai*`·gitops `base/ai`·`overlays/staging/ai`만 머지 허용(gateway·booking·`libs/`·Terraform 금지), **테스트 준비 예외(11/10 일정 변경)** `tests/k6/**`·`docs/**`·gitops `base/*/networkpolicy.yaml` 테스트 Job 허용 규칙 추가는 M6에도 머지(조건: PR 본문에 「M6 예외(테스트 준비)」와 이유, 스크럼 공유, 테스트 실행 중이 아닐 때), **AI 화면 예외(11/12)** 3.3.7 챗봇 화면(전체 허용 `frontend/src/entities/ai-chat/**`·`frontend/src/features/ai-chat/**`(새 슬라이스)·`frontend/mock/**`·`frontend/README.md`(개발용 목·문서, 빌드에 들어가지 않음) + 기존 파일 **추가만**: `frontend/src/widgets/page-layout/ui/PageLayout.tsx` Dock 배치·`frontend/src/shared/ui/icon/Icon.tsx` 아이콘 경로·`frontend/src/shared/api/http.ts` `Retry-After` 읽기(기존 오류 처리 그대로, 테스트 포함)·`frontend/src/app/routes/router.tsx` 주석)도 M6에 머지 — frontend는 S3 + CloudFront 배포라 클러스터·블루/그린과 무관하고 화면은 챗봇 창을 열 때만 `/api/ai/**`를 부른다(런북 6-G-5). 조건은 테스트 준비 예외와 같음(PR 본문 「M6 예외(AI 화면)」), 그 밖의 `frontend/**`는 금지 그대로, 테스트는 `ng-ai` 0·플래그 off, ai 검증은 로컬 Compose + 개발 키 · **rc2(11/13)** M6 테스트 뒤 플래그 켜기(ai 코드 동결·데모 주간 머지 금지는 11/14 삭제, 64와 같이) | 64 보완 |
| 49 | 공통 문서 6종 채택, 합본 `Claude.md`를 레포 루트에 (노션과 다르면 레포 우선, 수정은 PR) | 65는 49로 통합(폐기) |

### A6. MSA 고도화 (11/23, 노션 ADR-114~125)

| ADR | 결론 | 비고 |
| --- | --- | --- |
| 114 | 범위: 기간 11/23~27(4명 — 11/23~25 구현, 11/26 통합 테스트·비교 측정, 11/27 통합 시연·리허설), 목표 = 서비스별 DB·비동기 saga·장애 격리·관리자 운영. 하루 비용 상한 $50, 못 끝내면 새 계정으로 이어서(125). 순서는 노션 「MSA 고도화 (WBS)」 「순서」 열 | 52 보완 |
| 115 | **서비스별 RDS 인스턴스** `cinema-staging-{svc}-db` 6개(booking small·나머지 micro, ai 외 Multi-AZ), `DB_HOST_{SVC}`, 인스턴스별 db-bootstrap | 3·33·61 대체 |
| 116 | 체크아웃 **오케스트레이션 saga**(booking이 오케스트레이터): 새 리소스 `/bookings/{id}/checkout`(202 + 폴링), 쿠폰 예약 → 결제 준비 → 확인 → 확정, 실패는 역순 보상, ~~단계 기한 30초~~ 🆕 단계 기한 10초(돈이 움직이기 전 단계만 — 결제 확인은 보상 없이 재확인, 선점 만료 뒤에는 예매 상태를 따름 → 🆕 11/24 선점 5분에 바로 만료·환불은 payment(`payment.release-requested`)), 쿠폰 거절은 보상 없이 `COUPON_REJECTED`(예매·좌석 유지, 다시 시작 가능), 🆕 결제창 취소 뒤 재결제 `PAYMENT_RETRYABLE`(ADR-24 보완). 기존 `/payments`·`/pay`는 유지, 플래그 `APP_CHECKOUT_SAGA_ENABLED`(기본 off)·~~화면 `VITE_CHECKOUT_MODE`~~ 🆕 화면은 체크아웃만 쓰고 동기 경로는 k6 비교 측정·테스트 전용(화면 선택 스위치 없음, 11/24) | 동기 경로와 비교 시연 |
| 117 | 메시징 **SNS(이벤트) + SQS(명령·결과)**, 큐마다 DLQ 3회, 아웃박스 + inbox(`processed_message`), `correlationId` = checkoutId. 파드가 SQS 직접 소비, Lambda는 외부 작업만 | 22·23 보완, 30 유지 |
| 118 | **coupon 서비스**(Java, `coupon_db`): VIP 선착순 쿠폰, 재고 Valkey DECR + DB 유일 제약, VIP는 Cognito 그룹 → gateway `X-User-Grade` | 37 보완 |
| 119 | **ops-api**(Python, `/ops/*` CloudFront → ALB, gateway 우회): Cognito `ADMIN` 그룹만, 상태·정지/가동(replicas 0 ↔ 원래 값, ArgoCD `ignoreDifferences`)·리포트. 감사 로그 | 37 보완. GitOps 예외(replicas만) |
| 120 | ai는 자기 **`ai_db`** 복제본(catalog 이벤트 + 백필 + 10분 대조)과 `unmet_demand`, `APP_AI_DATA_SOURCE=snapshot\|db`, ops-api용 내부 통계 API | 84 보완 |
| 121 | 리포트: 로그 `errorCategory` → Loki → S3 `cinema-staging-reports-*`(~~1시간~~ 🆕 10분 CronJob — 진행 중인 시간까지, 11/27) → Glue → Athena → CSV(presigned 5분) | 113 확장 |
| 122 | 가용성: NAT AZ별 2개, Multi-AZ RDS·Valkey 복제본, 핵심 서비스 replicas 2 + topologySpread, **Karpenter**(t3 계열 On-Demand) | 7·34 보완 |
| 123 | **External Secrets**: Secrets Manager `cinema/staging/{svc}` → ExternalSecret(sync wave -3), Pod Identity `cinema-staging-external-secrets-pod`(conventions 9장 이름 규칙 `cinema-staging-{대상}-pod`) | 10 대체 |
| 124 | ⏳ 보안: WAF(관리형 규칙 + IP 요청 제한), gateway 본문 64KB(413 `PAYLOAD_TOO_LARGE`), `SECURITY` 로그, 원본 HTTPS `on` | 검토 중. 62 재검토 |
| 125 | 새 AWS 계정 이전: 기존 계정 리소스를 그대로 두고 Terraform을 새 계정에 다시 apply(bootstrap → global → staging → staging-k8s), 도메인은 Route 53 등록 이전 + 새 호스팅 영역, ECR 이미지는 CI 재빌드 | 이전할 때만 |
| 126 | ai 추가 고도화 두 가지. **이용 안내 RAG**: 사이트 이용 안내 문서만, 파드 메모리 색인, 플래그 `APP_AI_RAG_ENABLED`(기본 off), 응답 `path: RAG`·`sources`. **수요 → 백로그 워크플로우**(LangGraph): 통계 API 응답 → 묶기 → 기준 미달은 건너뜀 → 제안서 초안 → 사람 승인 → 파일. 로컬 실행, 클러스터 배포 없음, 코드·PR 생성 없음 | 120 보완(노션 ADR-120에 표시). WBS 6.4.7·6.4.8(6.4.1~6.4.4·6.4.6은 그대로) |

---

# 6. 레포·브랜치·PR·CI (`docs/repo-workflow.md`)

> 기준 2026-12-18 · 🏠 온프레미스 폐쇄망 전환(ADR-127~138). 1인 운영(김종식). EKS 시절 규칙(4인 승인·일정 동결·ECR·Terraform CI)은 [`legacy-eks/repo-workflow.md`](legacy-eks/repo-workflow.md).
> 🏠 **main 머지 ≠ 바로 배포**다. 망 밖에서 이미지를 만들고, 반입 묶음을 망 안으로 옮긴 뒤 ArgoCD가 Gitea 미러를 sync해야 배포된다(ADR-134).

---

### 1. 레포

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

### 2. 브랜치·커밋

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

### 3. PR

| 항목 | 규칙 |
| --- | --- |
| 🏠 승인 | **0명**(1인) + 필수 검사 통과(ruleset) |
| 필수 검사 | `java`·`gitleaks`·`image`·`frontend`·`python`(pr-check), `lint (OpenAPI · JSON Schema · 예시)`·`하위 호환 (base 대비)`(contract-check) — 바뀐 것이 없으면 건너뜀 = 성공(그대로) |
| 크기 | 400줄 이하 권장(문서 이동·생성 코드 제외) |
| 템플릿 | 변경 요약 · 단계/기능 ID · 테스트 방법 · 계약 변경 여부 · DB 마이그레이션 단계 · 🏠 배포 영향(설정·SealedSecret·gitops·**반입 묶음에 새 이미지·차트가 필요한지**) |
| 계약 깨는 변경 | 라벨 `contract-break-ok` + PR 본문에 이유 |

문서: `docs/` 6개를 고치면 `python3 docs/tools/build_claude_md.py`로 `CLAUDE.md`를 다시 만들어 같은 PR에 넣는다.

리뷰 체크리스트(혼자서도 PR 본문에 확인): DB는 확장 → 전환 → 정리 · 계약은 추가만 · 소비자는 모르는 필드 무시 · booking 만료·릴레이는 preview 파드도 돈다 · 설정 이름이 런타임 계약 3장과 같은지 · 🏠 새 이미지가 AVX2 없이 도는지.

### 4. 🏠 CI/CD 워크플로 (모두 망 밖 GitHub Actions)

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

### 5. 지켜야 할 것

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

---

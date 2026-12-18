# onprem-04 데이터·인증·LLM (P4)

| 대상 | 할 일 | 확인 |
| --- | --- | --- |
| MySQL | StatefulSet + db-bootstrap Job(스키마 6 + keycloak, 계정) | `SHOW DATABASES`, 계정별 접속 |
| Valkey 2 | 일반·ai(bundle) | `PING`, ai는 `FT._LIST` |
| ElasticMQ | 큐·DLQ 설정(`cinema-onprem-*`) | `aws --endpoint-url … sqs list-queues` |
| Keycloak | realm `seatsac` 가져오기(클라이언트 `seatsac-web`, 그룹 `VIP`·`ADMIN`, 매퍼 `groups`·`email`·`name`) | 로그인, 토큰에 `groups`·`azp` |
| LiteLLM | `litellm-config`(별칭 `seatsac-chat`), `litellm-secrets`, `HTTPS_PROXY` | `/health/readiness` 200, `/v1/messages` 한 번 호출(squid 로그에 Gemini만) |
| 시드 | `lotte-seed` 비공개 경로로 옮겨 1회 적재 | 극장 132·상영관 39·좌석 6,767·회차 8,360·영화 22 |

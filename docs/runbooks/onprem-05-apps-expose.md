# onprem-05 앱·외부 노출 (P5)

1. 앱 코드 변경 머지(런타임 계약 8장 목록) → `build-images` → 반입 → sync
2. Flyway Job 전부 성공 → 서비스 readiness 200
3. Cloudflare: 도메인 → 터널 생성(토큰은 SealedSecret `cloudflared-token`) → `cloudflared` Deployment가 Envoy Gateway IP로. 규칙: `/api/*` 캐시 우회·압축 끔(SSE), `/ops/*` Access(허용 이메일), WAF 무료 규칙·요청 수 제한
4. 확인: `https://{도메인}/api/movies` 200, 로그인 → 좌석 선점 → 체크아웃(CARD) → 확정, SSE `curl -N`으로 15초 heartbeat, `/ops` Access 뒤 200
5. 데모 런북(demo-*) 명령을 온프레미스로 고친다

# onprem-06 운영 연습 (P6, 데모 D5)

| 연습 | 방법 | 기준 |
| --- | --- | --- |
| MySQL 백업·복구 | CronJob 덤프 → 새 StatefulSet에 복원 → 행 수 대조 | 30분 이내 |
| etcd 스냅샷 복구 | Kubespray `recover-control-plane` 또는 `etcdctl snapshot restore` | 클러스터 상태 복원 |
| worker 장애 | `virsh destroy worker-2` 중 k6 조회 부하 | 서비스 유지(replicas 2 · topologySpread), 다시 켜면 복귀 |
| 재설치 | 빈 VM에서 반입 묶음만으로 P2~P5 | 외부 연결 없이 완료(squid 로그) |
| 인증서 | 내부 CA·Kubernetes 인증서 만료일 확인, Kubespray 갱신 | 만료 30일 전 경보 |
| 업그레이드 | Kubespray 마이너 업그레이드 1회(새 묶음) | 무중단(블루/그린 서비스) |
| 디스크 | 사용 80% 경보, Zot 정리(최근 10개), Loki 7일 | — |

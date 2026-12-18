# onprem-01 반입 서버 (P1, 호스트)

> 호스트(Ubuntu 24.04)를 망 경계 서버로 만든다. Ansible `infra/ansible/host.yml`(P1에서 작성).

| 구성 | 역할 | 확인 |
| --- | --- | --- |
| libvirt isolated 네트워크 `seatsac` `192.168.100.0/24`(NAT 없음) | VM 망 | `virsh net-dumpxml seatsac`에 `<forward>` 없음 |
| dnsmasq | `*.seatsac.internal` 이름 풀이 | VM에서 `dig registry.seatsac.internal` |
| chrony | NTP 서버(VM 시간) | VM `chronyc sources` |
| Zot | 컨테이너 레지스트리 `registry.seatsac.internal` | `crane catalog` |
| Gitea | git 미러 `git.seatsac.internal` | `git ls-remote` |
| squid | egress 허용 목록(`generativelanguage.googleapis.com`만), 접근 로그 | 허용 밖 주소 403 + 로그 |
| 내부 CA | `seatsac-internal-ca`(Zot·Gitea·Keycloak 관리 화면 TLS, VM에 신뢰 등록) | `curl https://registry.seatsac.internal/v2/` |
| NFS 내보내기 | `/srv/backup`(백업 PV) | 클러스터에서 마운트 |

순서: 묶음 복사 → `infra/airgap/load.sh`(Zot 적재·Gitea 미러) → 확인 표.
메모리: 호스트 몫 3GB 안(Zot·Gitea·squid는 작다). 디스크 사용 80% 경보(cron + 로그).

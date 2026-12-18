# onprem-02 VM·Kubernetes (P2)

> Ansible `infra/ansible/vms.yml`(libvirt VM 3대) → Kubespray(오프라인 인벤토리 `infra/ansible/inventory/onprem`).

| VM | vCPU | 메모리 | 디스크 | 역할 |
| --- | --- | --- | --- | --- |
| cp-1 | 2 | 3GB | 30GB | control plane + etcd (taint 유지) |
| worker-1 | 2 | 5GB | 50GB | 앱·데이터 (MySQL PVC 고정) |
| worker-2 | 2 | 5GB | 40GB | 앱 |

1. 클라우드 이미지(Ubuntu 24.04) + cloud-init(SSH 키·고정 IP·내부 CA·apt 미러)
2. Kubespray 변수: `files_repo`·`registry_host=registry.seatsac.internal`, containerd 미러(docker.io·quay.io·ghcr.io·registry.k8s.io → Zot), `kube_network_plugin: calico`, `etcd_backup` 켬
3. `ansible-playbook -i inventory/onprem cluster.yml`
4. 노드 라벨 `topology.kubernetes.io/zone={노드 이름}`(Ansible 후처리)
5. 확인: 인터넷 없이 `kubectl get nodes` 3대 Ready, `kubectl run` 테스트 파드가 Zot에서 pull

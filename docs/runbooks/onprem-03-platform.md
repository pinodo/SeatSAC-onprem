# onprem-03 플랫폼 (P3)

> ArgoCD를 Helm으로 한 번 설치(`seatsac-onprem-gitops/bootstrap`)한 뒤 나머지는 App of Apps.

순서(sync wave): sealed-secrets → cert-manager(내부 CA ClusterIssuer) → metallb(`192.168.100.240-250`) → envoy-gateway(Gateway 하나) → argo-rollouts → kube-prometheus-stack → loki(파일시스템 PVC, 7일) → alloy.
확인: ArgoCD Application 전부 Synced·Healthy, Envoy Gateway가 MetalLB IP를 받음, Grafana 접속(port-forward).
Sealed Secrets 개인 키는 설치 직후 백업해 호스트 밖(비공개)에 둔다 — 잃으면 모든 SealedSecret을 다시 만들어야 한다.

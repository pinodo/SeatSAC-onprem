# 비용 절감·새 계정 첫 apply용 덮어쓰기 (SeatSAC-impl). staging.tfvars 뒤에 이어 붙인다:
#   terraform plan -var-file=staging.tfvars -var-file=staging-lite.tfvars
# 뒤에 오는 -var-file이 같은 변수를 덮어쓴다(맵은 통째로 교체되므로 service_databases를 전부 적었다).
# 예상: 24시간 가동 기준 하루 비용이 원본 구성보다 크게 줄어든다(실제 금액은 Cost Explorer로 확인).

# 밤·주말 자동 끄기를 살린다 — 원본 기본값(2026-11-16)은 지난 날짜라 끄기 일정이 아예 만들어지지 않는다(노드 24시간 가동)
cluster_schedule_demo_start = "2099-01-01"

# 새 계정 첫 apply (런북 rebuild-new-account 2장)
custom_domain         = ""
api_origin_https      = "off"
cognito_group_members = {}
cognito_domain_prefix = "cinema-staging-impl" # 접두사는 리전 전체에서 유일. 옛 풀이 살아 있으면 충돌 → 이 값 사용(+ Variable VITE_COGNITO_DOMAIN)

# 네트워크·캐시
nat_gateway_per_az = false # NAT 1개 (AZ a)
valkey_replicas    = 0
ai_valkey_replicas = 0

# 노드: 기본 노드그룹 1대(desired 1·min 0), ng-ai는 평소 0대 (cluster-scale.sh up|down ng-ai)
node_instance_type    = "t3.large" # 파드가 Pending이면 t3.xlarge로
ai_node_instance_type = "t3.large"

# RDS 6개 전부 Single-AZ
service_databases = {
  booking = { instance_class = "db.t4g.small", multi_az = false, connection_alarm = 130 } # 연결 수 때문에 small 유지
  payment = { instance_class = "db.t4g.micro", multi_az = false, connection_alarm = 45 }
  user    = { instance_class = "db.t4g.micro", multi_az = false, connection_alarm = 45 }
  catalog = { instance_class = "db.t4g.micro", multi_az = false, connection_alarm = 45 }
  coupon  = { instance_class = "db.t4g.micro", multi_az = false, connection_alarm = 45 }
  ai      = { instance_class = "db.t4g.micro", multi_az = false, connection_alarm = 45 }
}

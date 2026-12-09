# 비밀 없음 → 커밋한다. IAM 사용자 이름만 적고 이메일·비밀번호·키는 적지 않는다.
owner = "kimjongsik"

admin_users     = ["CHANGE_ME_IAM_USER"]   # TODO 새 계정 IAM 사용자 이름(정확히 일치)
developer_users = ["CHANGE_ME_IAM_USER"]   # TODO 위와 같다

attach_assume_policy_to_users = false

github_owner    = "pinodo"
github_owner_id = ""   # 개인 계정은 OIDC sub가 repo:owner/repo 형식 → 비워 둔다(github_oidc.tf가 자동 선택)
github_repo     = "SeatSAC-impl" # 대소문자 그대로
github_repo_id  = ""

# 3.1.11: envs/staging apply 뒤 `terraform output cloudfront_distribution_id` 값을 넣고 global apply (무효화 권한을 이 배포로 좁힘)
frontend_distribution_ids = [] # 새 계정: staging 1차 apply 뒤 출력 cloudfront_distribution_id로 채우고 global 재apply (런북 rebuild-new-account 3-6)

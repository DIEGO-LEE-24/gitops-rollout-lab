# [Claude Code 구현 · 12-06 · 사용자 검토 전] P1: 앱 네임스페이스(main.tf)에 붙는 자원 할당량과 RBAC도 Terraform이 가진다.
# Deployment · Service는 여전히 Argo CD 몫이다(AppProject promote의 허용 목록은 Deployment · Service뿐).
# 드리프트 시험(scripts/p1_terraform.sh): kubectl로 pods 한도를 바꾼다 → plan -detailed-exitcode 2 → apply → plan 0.
# 값은 Kubernetes가 바꿔 쓰지 않는 표준 표기로 둔다(1000m이 아니라 1 · 비교할 때 거짓 차이가 나지 않게).

resource "kubernetes_resource_quota_v1" "app" {
  metadata {
    name      = "lab-app-quota"
    namespace = kubernetes_namespace_v1.app.metadata[0].name
    labels = {
      owner = "terraform"
    }
  }
  spec {
    hard = {
      "pods"            = "6"
      "requests.cpu"    = "500m"
      "requests.memory" = "256Mi"
      "limits.cpu"      = "1"
      "limits.memory"   = "512Mi"
    }
  }
}

# verify 앱의 신원. 앱은 Kubernetes API를 부르지 않으므로 Deployment에서 토큰을 마운트하지 않는다(automountServiceAccountToken: false).
resource "kubernetes_service_account_v1" "verify" {
  metadata {
    name      = "verify"
    namespace = kubernetes_namespace_v1.app.metadata[0].name
    labels = {
      owner = "terraform"
    }
  }
  automount_service_account_token = false
}

# 같은 네임스페이스의 파드 · 서비스 읽기만. 쓰기 · Secret · 다른 네임스페이스는 없다(p1_terraform.sh가 auth can-i로 확인).
resource "kubernetes_role_v1" "verify_read" {
  metadata {
    name      = "verify-read"
    namespace = kubernetes_namespace_v1.app.metadata[0].name
    labels = {
      owner = "terraform"
    }
  }
  rule {
    api_groups = [""]
    resources  = ["pods", "services"]
    verbs      = ["get", "list", "watch"]
  }
}

resource "kubernetes_role_binding_v1" "verify_read" {
  metadata {
    name      = "verify-read"
    namespace = kubernetes_namespace_v1.app.metadata[0].name
    labels = {
      owner = "terraform"
    }
  }
  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "Role"
    name      = kubernetes_role_v1.verify_read.metadata[0].name
  }
  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account_v1.verify.metadata[0].name
    namespace = kubernetes_namespace_v1.app.metadata[0].name
  }
}

output "app_quota" {
  value = kubernetes_resource_quota_v1.app.metadata[0].name
}

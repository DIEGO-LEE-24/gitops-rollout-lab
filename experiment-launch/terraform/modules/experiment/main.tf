# 실험 하나의 격리 단위: 네임스페이스 + 자원 할당량(CPU · 메모리 · GPU) + 기본 자원값 + 실행용 서비스 계정 · 권한.
# Job · Deployment는 여기서 만들지 않는다(Argo CD 몫 · AppProject experiments의 허용 목록).
# 값은 Kubernetes가 바꿔 쓰지 않는 표준 표기로 둔다(plan을 다시 돌렸을 때 거짓 차이가 나지 않게).

locals {
  namespace = "exp-${var.name}"
  labels = {
    owner            = "terraform"
    "lab/experiment" = var.name
    "lab/type"       = var.type
  }
}

resource "kubernetes_namespace_v1" "this" {
  metadata {
    name   = local.namespace
    labels = local.labels
  }
}

resource "kubernetes_resource_quota_v1" "this" {
  metadata {
    name      = "experiment-quota"
    namespace = kubernetes_namespace_v1.this.metadata[0].name
    labels    = local.labels
  }
  spec {
    hard = {
      "pods"                    = tostring(var.pods)
      "requests.cpu"            = var.cpu
      "requests.memory"         = var.memory
      "limits.cpu"              = var.cpu
      "limits.memory"           = var.memory
      "requests.nvidia.com/gpu" = tostring(var.gpu)
    }
  }
}

# 자원값을 적지 않은 컨테이너에 붙는 기본값과 컨테이너 하나의 상한. 할당량이 있는 네임스페이스는 요청값이 없으면 파드를 거부하므로 기본값이 필요하다.
# default · default_request · max를 모두 적는다(빠뜨리면 Kubernetes가 채워 넣어 plan에 차이가 생김).
resource "kubernetes_limit_range_v1" "this" {
  metadata {
    name      = "experiment-defaults"
    namespace = kubernetes_namespace_v1.this.metadata[0].name
    labels    = local.labels
  }
  spec {
    limit {
      type            = "Container"
      default         = { cpu = "100m", memory = "32Mi" }
      default_request = { cpu = "10m", memory = "16Mi" }
      max             = { cpu = var.cpu, memory = var.memory }
    }
  }
}

# 실험 워크로드의 신원. 워크로드는 Kubernetes API를 부르지 않으므로 토큰을 마운트하지 않는다.
resource "kubernetes_service_account_v1" "runner" {
  metadata {
    name      = "runner"
    namespace = kubernetes_namespace_v1.this.metadata[0].name
    labels    = local.labels
  }
  automount_service_account_token = false
}

# 같은 네임스페이스의 파드 · 로그 · Job 읽기만(쓰기 · Secret · 다른 네임스페이스 없음).
resource "kubernetes_role_v1" "runner" {
  metadata {
    name      = "experiment-read"
    namespace = kubernetes_namespace_v1.this.metadata[0].name
    labels    = local.labels
  }
  rule {
    api_groups = [""]
    resources  = ["pods", "pods/log"]
    verbs      = ["get", "list", "watch"]
  }
  rule {
    api_groups = ["batch"]
    resources  = ["jobs"]
    verbs      = ["get", "list", "watch"]
  }
}

resource "kubernetes_role_binding_v1" "runner" {
  metadata {
    name      = "experiment-read"
    namespace = kubernetes_namespace_v1.this.metadata[0].name
    labels    = local.labels
  }
  role_ref {
    api_group = "rbac.authorization.k8s.io"
    kind      = "Role"
    name      = kubernetes_role_v1.runner.metadata[0].name
  }
  subject {
    kind      = "ServiceAccount"
    name      = kubernetes_service_account_v1.runner.metadata[0].name
    namespace = kubernetes_namespace_v1.this.metadata[0].name
  }
}

# Kueue LocalQueue(선택) — 어느 팀 ClusterQueue의 GPU 할당량을 쓸지는 실험 명세의 queue 값으로 정한다.
# Job은 라벨 kueue.x-k8s.io/queue-name: gpu로 이 큐에 들어간다. CRD(kueue.x-k8s.io/v1beta2)가 설치된 뒤에만 쓴다(queue가 빈 실험은 0개).
resource "kubernetes_manifest" "local_queue" {
  count = var.queue == "" ? 0 : 1
  manifest = {
    apiVersion = "kueue.x-k8s.io/v1beta2"
    kind       = "LocalQueue"
    metadata = {
      name      = "gpu"
      namespace = local.namespace
      labels    = local.labels
    }
    spec = {
      clusterQueue = var.queue
    }
  }
  depends_on = [kubernetes_namespace_v1.this]
}

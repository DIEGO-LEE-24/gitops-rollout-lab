# 실험 목록 = experiments/<이름>/experiment.yaml 파일들. Argo CD ApplicationSet도 같은 파일을 읽는다.
# CI에서는 클러스터 안 git 서버(experiments.git)의 작업 사본을 -var experiments_dir=… 로 넘겨,
# Argo CD가 볼 커밋과 Terraform이 읽는 목록이 같은 내용이 되게 한다. 비우면 이 저장소의 ../experiments(초기 목록).
# 실험 하나당 네임스페이스 · ResourceQuota · LimitRange · ServiceAccount · Role · RoleBinding(모듈 experiment).
# experiment.yaml에 queue: <ClusterQueue 이름>이 있으면 Kueue LocalQueue gpu도 만든다(Kueue 시나리오 · p6_kueue.sh).

variable "experiments_dir" {
  description = "experiments/ 폴더 경로(비우면 이 저장소의 초기 목록)"
  type        = string
  default     = ""
}

locals {
  experiments_dir = var.experiments_dir != "" ? var.experiments_dir : "${path.module}/../experiments"
  experiments = {
    for f in fileset(local.experiments_dir, "*/experiment.yaml") :
    dirname(f) => yamldecode(file("${local.experiments_dir}/${f}"))
  }
}

module "experiment" {
  source   = "./modules/experiment"
  for_each = local.experiments

  name   = each.key
  type   = each.value.type
  gpu    = try(each.value.gpu, 0)
  cpu    = tostring(each.value.cpu)
  memory = tostring(each.value.memory)
  pods   = try(each.value.pods, 4)
  queue  = try(each.value.queue, "")
}

output "experiment_count" {
  value = length(local.experiments)
}

output "namespaces" {
  value = sort([for m in module.experiment : m.namespace])
}

output "gpu_quota" {
  description = "네임스페이스별 requests.nvidia.com/gpu 할당량"
  value       = { for k, m in module.experiment : m.namespace => m.gpu_quota }
}

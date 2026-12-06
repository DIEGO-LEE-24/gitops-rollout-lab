variable "name" {
  description = "실험 이름(폴더 이름) — 네임스페이스는 exp-<이름>"
  type        = string
  validation {
    condition     = can(regex("^[a-z0-9]([-a-z0-9]{0,40}[a-z0-9])?$", var.name))
    error_message = "실험 이름은 소문자 · 숫자 · 하이픈(DNS 라벨) 42자 이내여야 한다."
  }
}

variable "type" {
  description = "training(Job) 또는 agent(Deployment)"
  type        = string
  validation {
    condition     = contains(["training", "agent"], var.type)
    error_message = "type은 training 또는 agent."
  }
}

variable "gpu" {
  description = "requests.nvidia.com/gpu 할당량(0이면 이 네임스페이스에서 GPU 요청은 전부 거부)"
  type        = number
  default     = 0
  validation {
    condition     = var.gpu >= 0 && floor(var.gpu) == var.gpu
    error_message = "gpu는 0 이상의 정수."
  }
}

variable "cpu" {
  description = "requests.cpu · limits.cpu 합계 할당량이자 컨테이너 하나의 최대값(Kubernetes 표준 표기 — 1000m이 아니라 1)"
  type        = string
}

variable "memory" {
  description = "requests.memory · limits.memory 합계 할당량이자 컨테이너 하나의 최대값"
  type        = string
}

variable "pods" {
  description = "파드 수 할당량"
  type        = number
  default     = 4
}

variable "queue" {
  description = "Kueue ClusterQueue 이름(비우면 LocalQueue를 만들지 않음). 이 네임스페이스의 LocalQueue gpu가 이 ClusterQueue로 연결된다"
  type        = string
  default     = ""
}

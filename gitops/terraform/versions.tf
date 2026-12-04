# [Claude 준비] Terraform · provider 고정과 접속 설정. 자원 정의는 main.tf(사용자 작성).
terraform {
  required_version = ">= 1.9.0"
  required_providers {
    kubernetes = {
      source  = "hashicorp/kubernetes"
      version = "~> 3.6"
    }
  }
}

variable "kubeconfig" {
  type    = string
  default = "~/.kube/config"
}

variable "kube_context" {
  description = "kind가 만든 컨텍스트 이름(kind-<클러스터 이름>)"
  type        = string
  default     = "kind-rollout-lab"
}

provider "kubernetes" {
  config_path    = pathexpand(var.kubeconfig)
  config_context = var.kube_context
}

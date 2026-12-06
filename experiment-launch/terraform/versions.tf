# Terraform · provider 고정과 접속 설정. 실험 목록 읽기와 모듈 호출은 main.tf.
# provider 판은 gitops/terraform과 같다(잠금 파일도 같은 내용).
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
  default     = "kind-p6-launch"
}

provider "kubernetes" {
  config_path    = pathexpand(var.kubeconfig)
  config_context = var.kube_context
}

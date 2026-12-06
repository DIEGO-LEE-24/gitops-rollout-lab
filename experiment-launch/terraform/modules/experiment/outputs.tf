output "namespace" {
  value = kubernetes_namespace_v1.this.metadata[0].name
}

output "gpu_quota" {
  value = kubernetes_resource_quota_v1.this.spec[0].hard["requests.nvidia.com/gpu"]
}

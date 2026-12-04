# [Claude Code 구현 · 사용자 검토 예정 · 12-04] Terraform이 소유하는 자원은 네임스페이스 하나뿐이다.
# Deployment · Service는 여기서 만들지 않는다(Argo CD 몫 · tools/grade.py가 확인).
# 확인(직접실행_안내.md B2): apply 뒤 같은 코드로 plan을 다시 돌려 「No changes」(종료코드 0)가 나와야 한다.

resource "kubernetes_namespace_v1" "app" {
  metadata {
    name = "lab-app"
    labels = {
      owner = "terraform"
    }
  }
}

output "app_namespace" {
  value = kubernetes_namespace_v1.app.metadata[0].name
}

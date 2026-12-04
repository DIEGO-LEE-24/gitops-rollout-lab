# [사용자 작성] Terraform이 소유하는 자원은 네임스페이스 하나뿐이다.
#
# TODO(사용자):
#   - 이름 lab-app인 네임스페이스 자원 1개 (provider 3.x 문서에서 자원 이름을 직접 확인)
#   - 라벨 owner = "terraform" (Argo CD 쪽 자원과 소유자를 구분해 보이게)
#   - output으로 만든 네임스페이스 이름
#
# 하지 말 것: Deployment · Service를 여기서 만들지 않는다(그건 Argo CD 몫 · tools/grade.py가 확인).
#
# 확인(직접실행_안내.md B2): apply 뒤 같은 코드로 plan을 다시 돌려 「No changes」(종료코드 0)가 나와야 한다.

// [사용자 작성] 최신 배포가 끝났는지 판정한다 — 이 실습의 핵심.
//
// 판정 결과는 셋 중 하나다: Ready · Progressing · Failed (deployment.go).
// Reason에는 왜 그렇게 판정했는지 숫자를 넣은 한 줄을 쓴다(예: "새 판 1/3 갱신").
//
// judge_test.go의 입력 12개가 기대값이다. 특히 이 함정들을 통과해야 한다:
//   - 숫자는 다 맞아 보이는데 컨트롤러가 아직 새 spec을 보지 못한 경우
//   - 사용 가능한 파드 수는 충분하지만 그중 일부가 이전 세대(옛 ReplicaSet) 파드인 경우
//   - 진행 기한을 넘겼다는 조건(ProgressDeadlineExceeded)이 붙은 경우와,
//     그 조건이 옛 세대의 것이라 아직 믿으면 안 되는 경우
//   - spec.replicas가 없거나(nil → 기본 1) 0인 경우
//
// 참고(원문을 직접 읽고 판단): Kubernetes 문서 「Deployments」의 Deployment status 절,
// kubectl rollout status의 판정 기준.
package main

func Judge(d *Deployment) Verdict {
	_ = d
	// TODO(사용자): 여기를 작성한다. 아래 줄은 지운다.
	return Verdict{}
}

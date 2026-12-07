// 최신 배포가 끝났는지 판정한다 — 이 실습의 핵심.
//
// 기본 기준은 kubectl rollout status와 같고(아래 1 · 2 · 3~5), spec.replicas가 없으면 Kubernetes 기본값 1로 본다.
// 2-1(미완료 일시 정지 → 실패) · 4-1(목표보다 많은 파드 → 진행 중) · 6(생성 거부 메시지 표시)은 이 판정기만의 정책이다.
// 순서가 판정의 일부다:
//  1. 컨트롤러가 최신 spec(generation)을 아직 못 봤으면, status의 숫자와 조건은 옛 세대 것이므로
//     다른 무엇보다 먼저 「진행 중」으로 본다(옛 세대의 기한 초과 조건도 이때는 믿지 않는다).
//  2. 최신 세대에서 Progressing 조건이 ProgressDeadlineExceeded면 「실패」.
//     2-1. 일시 정지(spec.paused)인데 롤아웃이 아직 안 끝났으면 「실패」. 정지 중에는 새 롤아웃이 시작되지 않고
//     진행 기한도 검사하지 않으므로, 「진행 중」으로 두면 rollout resume 전까지 영원히 기다린다.
//     끝난 뒤 정지만 한 배포는 아래 3~5를 그대로 거쳐 「준비됨」이 될 수 있다.
//  3. 새 판(updatedReplicas)이 원하는 수보다 적으면 「진행 중」 — 사용 가능 수가 충분해도 옛 판일 수 있다.
//  4. 전체 파드가 새 판보다 많으면 옛 판 파드가 남은 것 — 「진행 중」.
//     4-1. 전체 파드가 원하는 수보다 많으면 줄이는 중 — 「진행 중」(예: 목표 0인데 새 판 파드 1개가 남음).
//     kubectl rollout status는 이 경우를 끝난 것으로 보지만, 이 판정기는 남은 파드가 사라질 때까지 기다린다.
//  5. 새 판 중 사용 가능하지 않은 것이 있으면 「진행 중」.
//  6. 3~5의 「진행 중」 이유에, 최신 세대에서 파드 생성이 거부된 상태(ReplicaFailure=True · FailedCreate)면
//     Kubernetes가 조건에 적어 둔 거부 메시지를 덧붙인다(할당량 초과 · PodSecurity 등 원인은 메시지 그대로).
//     상태는 바꾸지 않는다 — 할당량을 올리면 같은 세대에서 끝날 수 있고, 계속 막히면 2의 진행 기한 초과로 실패가 된다.
//     1(옛 세대)에는 붙이지 않는다: 그때의 조건은 옛 spec 것이다.
package main

import "fmt"

func Judge(d *Deployment) Verdict {
	want := int32(1)
	if d.Spec.Replicas != nil {
		want = *d.Spec.Replicas
	}
	s := d.Status

	if s.ObservedGeneration < d.Metadata.Generation {
		return Verdict{Progressing, fmt.Sprintf("컨트롤러가 새 spec을 아직 반영하지 않음(observedGeneration %d < generation %d)",
			s.ObservedGeneration, d.Metadata.Generation)}
	}
	if c := findCondition(s.Conditions, "Progressing"); c != nil && c.Reason == "ProgressDeadlineExceeded" {
		return Verdict{Failed, fmt.Sprintf("진행 기한 초과(ProgressDeadlineExceeded) · 새 판 %d/%d · %s",
			s.UpdatedReplicas, want, c.Message)}
	}
	if d.Spec.Paused && !rolloutDone(s, want) {
		return Verdict{Failed, fmt.Sprintf("일시 정지됨(spec.paused) · 새 판 %d/%d · 전체 %d · 사용 가능 %d — kubectl rollout resume 전에는 끝나지 않음",
			s.UpdatedReplicas, want, s.Replicas, s.AvailableReplicas)}
	}
	cf := createFailureNote(s.Conditions)
	if s.UpdatedReplicas < want {
		return Verdict{Progressing, fmt.Sprintf("새 판 %d/%d 갱신", s.UpdatedReplicas, want) + cf}
	}
	if s.Replicas > s.UpdatedReplicas {
		return Verdict{Progressing, fmt.Sprintf("옛 판 파드 %d개 종료 대기(전체 %d · 새 판 %d)",
			s.Replicas-s.UpdatedReplicas, s.Replicas, s.UpdatedReplicas) + cf}
	}
	if s.Replicas > want {
		return Verdict{Progressing, fmt.Sprintf("원하는 %d개보다 파드가 많음(전체 %d) — 줄이는 중", want, s.Replicas) + cf}
	}
	if s.AvailableReplicas < s.UpdatedReplicas {
		return Verdict{Progressing, fmt.Sprintf("새 판 %d개 중 사용 가능 %d개", s.UpdatedReplicas, s.AvailableReplicas) + cf}
	}
	return Verdict{Ready, fmt.Sprintf("새 판 %d/%d 모두 사용 가능(세대 %d)", s.AvailableReplicas, want, s.ObservedGeneration)}
}

// rolloutDone은 아래 3~5(4-1 포함) 검사를 모두 통과하는 상태인지 본다(일시 정지 판정용).
func rolloutDone(s DeploymentStatus, want int32) bool {
	return s.UpdatedReplicas >= want && s.Replicas <= s.UpdatedReplicas && s.Replicas <= want && s.AvailableReplicas >= s.UpdatedReplicas
}

// createFailureNote는 파드 생성 거부가 지금 걸려 있으면(ReplicaFailure=True · FailedCreate) 이유 뒤에 붙일 글을,
// 아니면 빈 글을 돌려준다. 원인을 메시지 낱말로 고르지 않는다 — 할당량이든 다른 거부든 Kubernetes 메시지 그대로.
func createFailureNote(cs []Condition) string {
	c := findCondition(cs, "ReplicaFailure")
	if c == nil || c.Status != "True" || c.Reason != "FailedCreate" {
		return ""
	}
	return " · 파드 생성 거부(FailedCreate): " + c.Message
}

func findCondition(cs []Condition, typ string) *Condition {
	for i := range cs {
		if cs[i].Type == typ {
			return &cs[i]
		}
	}
	return nil
}

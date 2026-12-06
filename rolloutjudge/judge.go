// [Claude Code 구현 · 사용자 검토 예정 · 12-04 diego-01 지시로 사용자 몫을 Claude가 작성 · 12-06 일시 정지 판정(2-1)도 Claude Code 구현]
// 최신 배포가 끝났는지 판정한다 — 이 실습의 핵심.
//
// 기준은 kubectl rollout status와 같고, spec.replicas가 없으면 Kubernetes 기본값 1로 본다.
// 순서가 판정의 일부다:
//  1. 컨트롤러가 최신 spec(generation)을 아직 못 봤으면, status의 숫자와 조건은 옛 세대 것이므로
//     다른 무엇보다 먼저 「진행 중」으로 본다(옛 세대의 기한 초과 조건도 이때는 믿지 않는다).
//  2. 최신 세대에서 Progressing 조건이 ProgressDeadlineExceeded면 「실패」.
//     2-1. 일시 정지(spec.paused)인데 롤아웃이 아직 안 끝났으면 「실패」. 정지 중에는 새 롤아웃이 시작되지 않고
//     진행 기한도 검사하지 않으므로, 「진행 중」으로 두면 rollout resume 전까지 영원히 기다린다.
//     끝난 뒤 정지만 한 배포는 아래 3~5를 그대로 거쳐 「준비됨」이 될 수 있다.
//  3. 새 판(updatedReplicas)이 원하는 수보다 적으면 「진행 중」 — 사용 가능 수가 충분해도 옛 판일 수 있다.
//  4. 전체 파드가 새 판보다 많으면 옛 판 파드가 남은 것 — 「진행 중」.
//  5. 새 판 중 사용 가능하지 않은 것이 있으면 「진행 중」.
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
	if s.UpdatedReplicas < want {
		return Verdict{Progressing, fmt.Sprintf("새 판 %d/%d 갱신", s.UpdatedReplicas, want)}
	}
	if s.Replicas > s.UpdatedReplicas {
		return Verdict{Progressing, fmt.Sprintf("옛 판 파드 %d개 종료 대기(전체 %d · 새 판 %d)",
			s.Replicas-s.UpdatedReplicas, s.Replicas, s.UpdatedReplicas)}
	}
	if s.AvailableReplicas < s.UpdatedReplicas {
		return Verdict{Progressing, fmt.Sprintf("새 판 %d개 중 사용 가능 %d개", s.UpdatedReplicas, s.AvailableReplicas)}
	}
	return Verdict{Ready, fmt.Sprintf("새 판 %d/%d 모두 사용 가능(세대 %d)", s.AvailableReplicas, want, s.ObservedGeneration)}
}

// rolloutDone은 아래 3~5 검사를 모두 통과하는 상태인지 본다(일시 정지 판정용).
func rolloutDone(s DeploymentStatus, want int32) bool {
	return s.UpdatedReplicas >= want && s.Replicas <= s.UpdatedReplicas && s.AvailableReplicas >= s.UpdatedReplicas
}

func findCondition(cs []Condition, typ string) *Condition {
	for i := range cs {
		if cs[i].Type == typ {
			return &cs[i]
		}
	}
	return nil
}

// 파드 생성 거부(ReplicaFailure=True · FailedCreate) 표시 시험 — 2026-12-07 추가.
// 판정(상태 · 종료코드)은 바꾸지 않고, 진행 중 이유에 Kubernetes가 적어 둔 거부 메시지가 보이는지를 본다.
// 상태만 보는 TestJudge 표로는 이 결함이 안 잡혀서(이유가 비어 있지 않으면 통과) 따로 둔다.
package main

import (
	"strings"
	"testing"
)

func TestJudgeCreateFailure(t *testing.T) {
	cases := []struct {
		file     string
		want     State
		contains []string // 이유에 들어 있어야 할 글
		absent   []string // 이유에 없어야 할 글
		why      string
	}{
		{"real_replica_failure_quota.json", Progressing,
			[]string{"새 판 2/3", "FailedCreate", "exceeded quota: lab-quota"}, nil,
			"실제 k3s 출력: 할당량 pods=2라 세 번째 파드 생성 거부 — 진행 중은 그대로, 이유에 거부 메시지"},
		{"real_after_quota_raised.json", Ready,
			nil, []string{"FailedCreate", "exceeded quota"},
			"실제 k3s 출력: 할당량을 3으로 올린 뒤 같은 세대에서 3/3 — 옛 거부 사유가 남으면 안 됨"},
		{"16_failedcreate_podsecurity.json", Progressing,
			[]string{"새 판 0/2", "FailedCreate", "violates PodSecurity"}, []string{"quota"},
			"손으로 만든 입력: 할당량이 아닌 생성 거부(PodSecurity)도 같은 방식으로 표시"},
	}
	for _, c := range cases {
		c := c
		t.Run(c.file, func(t *testing.T) {
			got := Judge(loadFixture(t, c.file))
			if got.State != c.want {
				t.Errorf("상태 = %q, 기대 %q — %s", got.State, c.want, c.why)
			}
			for _, s := range c.contains {
				if !strings.Contains(got.Reason, s) {
					t.Errorf("이유에 %q 없음 — %s (돌려준 이유: %q)", s, c.why, got.Reason)
				}
			}
			for _, s := range c.absent {
				if strings.Contains(got.Reason, s) {
					t.Errorf("이유에 %q 있으면 안 됨 — %s (돌려준 이유: %q)", s, c.why, got.Reason)
				}
			}
		})
	}
}

// 같은 실제 입력을 조금 바꿔, 거부 메시지를 붙이면 안 되는 경우를 본다.
func TestJudgeCreateFailureNotShown(t *testing.T) {
	t.Run("옛 세대 status", func(t *testing.T) {
		d := loadFixture(t, "real_replica_failure_quota.json")
		d.Metadata.Generation = 2 // 컨트롤러가 새 spec을 아직 못 봄 → 조건은 옛 세대 것
		got := Judge(d)
		if got.State != Progressing || strings.Contains(got.Reason, "FailedCreate") {
			t.Errorf("옛 세대 조건을 새 spec에 붙임: %q %q", got.State, got.Reason)
		}
	})
	for _, st := range []string{"False", "Unknown"} {
		st := st
		t.Run("ReplicaFailure="+st, func(t *testing.T) {
			d := loadFixture(t, "real_replica_failure_quota.json")
			for i := range d.Status.Conditions {
				if d.Status.Conditions[i].Type == "ReplicaFailure" {
					d.Status.Conditions[i].Status = st
				}
			}
			got := Judge(d)
			if got.State != Progressing || strings.Contains(got.Reason, "FailedCreate") {
				t.Errorf("Status %s인데 거부로 표시: %q %q", st, got.State, got.Reason)
			}
		})
	}
	t.Run("기한 초과가 먼저", func(t *testing.T) {
		d := loadFixture(t, "real_replica_failure_quota.json")
		for i := range d.Status.Conditions {
			if d.Status.Conditions[i].Type == "Progressing" {
				d.Status.Conditions[i].Status = "False"
				d.Status.Conditions[i].Reason = "ProgressDeadlineExceeded"
			}
		}
		if got := Judge(d); got.State != Failed {
			t.Errorf("기한 초과인데 %q", got.State)
		}
	})
}

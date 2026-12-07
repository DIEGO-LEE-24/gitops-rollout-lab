// Judge 판정 시험 — 지금 입력 16개.
//
//	최초 구현(12-04) 때는 01~13의 13개(구현 전 시험 32개 중 27개 빨강 · 기록/채점_20261204_225032.md).
//	14 · 15는 12-06 일시 정지 경계, 17은 12-07 「목표 0인데 파드가 남음」 경계로 추가.
//
// 이 표는 상태와 「이유가 비어 있지 않은가」만 본다. 이유의 내용(생성 거부 메시지)은 createfailure_test.go가 본다.
// 입력은 kubectl 출력 모양을 본떠 손으로 만든 JSON이다(testdata/README.md).
package main

import "testing"

func TestJudge(t *testing.T) {
	cases := []struct {
		file string
		want State
		why  string
	}{
		{"01_ready.json", Ready, "컨트롤러가 최신 세대를 봤고 3개 모두 새 판 · 사용 가능"},
		{"02_spec_not_observed.json", Progressing, "숫자는 다 맞지만 observedGeneration 2 < generation 3 — 새 spec이 아직 반영 전"},
		{"03_old_pods_remaining.json", Progressing, "새 판 3/3이지만 전체 4 — 옛 판 파드 1개가 아직 남음"},
		{"04_new_rs_partial.json", Progressing, "사용 가능 3 = 원하는 3이지만 새 판은 1개뿐(나머지는 옛 판)"},
		{"05_updated_not_available.json", Progressing, "새 판 3개 중 사용 가능 2개"},
		{"06_deadline_exceeded.json", Failed, "Progressing=False · ProgressDeadlineExceeded(최신 세대에서)"},
		{"07_deadline_stale_generation.json", Progressing, "기한 초과 조건은 옛 세대 것 — 고친 spec(세대 3)을 컨트롤러가 아직 안 봄"},
		{"08_scaled_to_zero.json", Ready, "원하는 복제본 0 · 남은 파드 0 (kubectl은 0인 칸을 출력에서 뺌)"},
		{"09_replicas_omitted.json", Ready, "spec.replicas 없음 → 기본 1 · 1/1 준비"},
		{"10_replicas_omitted_not_ready.json", Progressing, "spec.replicas 없음 → 기본 1인데 새 판 0개"},
		{"11_selfheal_restoring.json", Progressing, "Argo CD가 복제 수를 1로 되돌렸지만 파드가 아직 준비 전"},
		{"12_selfheal_restored.json", Ready, "되돌린 1개가 준비 완료"},
		{"13_just_created_no_status.json", Progressing, "막 만들어져 status가 아직 없음(observedGeneration 0 < 1)"},
		{"14_paused_new_spec.json", Failed, "일시 정지 중 이미지 변경 — 재개 전에는 새 롤아웃도 진행 기한 검사도 없어 PROGRESSING이면 영원히 기다림"},
		{"15_paused_complete.json", Ready, "롤아웃이 끝난 뒤 정지만 함 — 새 판 3/3 모두 사용 가능"},
		{"17_scaled_to_zero_pod_remaining.json", Progressing, "목표 0으로 줄였는데 새 판 파드 1개가 아직 남음 — 전체 1 > 목표 0"},
	}
	for _, c := range cases {
		c := c
		t.Run(c.file, func(t *testing.T) {
			got := Judge(loadFixture(t, c.file))
			if got.State != c.want {
				t.Errorf("상태 = %q, 기대 %q — %s (돌려준 이유: %q)", got.State, c.want, c.why, got.Reason)
			}
			if got.Reason == "" {
				t.Errorf("Reason이 비어 있음 — 판정 이유를 숫자와 함께 한 줄로 적을 것")
			}
		})
	}
}

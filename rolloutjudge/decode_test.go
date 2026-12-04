// [Claude 준비] Decode 시험 — 올바른 입력 1개 + 잘못된 입력 7개. 사용자가 decode.go를 쓰기 전에는 전부 빨강.
package main

import (
	"bytes"
	"errors"
	"strings"
	"testing"
)

func TestDecodeValid(t *testing.T) {
	d, err := Decode(bytes.NewReader(fixtureBytes(t, "01_ready.json")))
	if err != nil {
		t.Fatalf("올바른 Deployment인데 오류: %v", err)
	}
	if d == nil {
		t.Fatal("오류 없이 nil을 돌려줌")
	}
	if d.Kind != "Deployment" || d.Metadata.Name != "web" || d.Metadata.Namespace != "lab-app" {
		t.Errorf("머리 칸이 틀림: kind=%q name=%q ns=%q", d.Kind, d.Metadata.Name, d.Metadata.Namespace)
	}
	if d.Spec.Replicas == nil || *d.Spec.Replicas != 3 {
		t.Errorf("spec.replicas를 3으로 읽지 못함")
	}
	if d.Metadata.Generation != 2 || d.Status.ObservedGeneration != 2 || d.Status.UpdatedReplicas != 3 {
		t.Errorf("세대 · 상태 칸이 틀림: gen=%d obs=%d updated=%d", d.Metadata.Generation, d.Status.ObservedGeneration, d.Status.UpdatedReplicas)
	}
}

func TestDecodeErrors(t *testing.T) {
	cases := []struct {
		name string
		in   string
		want error
	}{
		{"빈 입력", "", ErrEmptyInput},
		{"공백뿐", "  \n\t \r\n", ErrEmptyInput},
		{"JSON이 아닌 kubectl 출력", "deployment.apps/web created\n", ErrInvalidJSON},
		{"중간에 잘린 JSON", `{"apiVersion":"apps/v1","kind":"Deploy`, ErrInvalidJSON},
		{"이름 없이 받은 목록", string(fixtureBytes(t, "bad_list.json")), ErrNotSingle},
		{"Service", string(fixtureBytes(t, "bad_service.json")), ErrNotDeployment},
		{"kind 없는 빈 객체", "{}", ErrNotDeployment},
	}
	for _, c := range cases {
		c := c
		t.Run(c.name, func(t *testing.T) {
			d, err := Decode(strings.NewReader(c.in))
			if !errors.Is(err, c.want) {
				t.Errorf("오류 = %v, 기대 %v", err, c.want)
			}
			if err != nil && d != nil {
				t.Errorf("오류와 함께 Deployment도 돌려줌 — 오류일 때는 nil")
			}
		})
	}
}

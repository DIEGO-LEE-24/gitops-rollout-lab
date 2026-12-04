// [Claude Code 구현 · 사용자 검토 예정 · 12-04 diego-01 지시로 사용자 몫을 Claude가 작성]
// 입력을 읽어 Deployment 하나로 바꾼다.
//
// 지켜야 할 것(decode_test.go가 확인):
//   - 비었거나 공백뿐인 입력 → ErrEmptyInput
//   - JSON이 아니거나 중간에 잘린 입력 → ErrInvalidJSON
//   - kind가 "List"인 입력 → ErrNotSingle
//   - kind가 "Deployment"가 아닌 입력 → ErrNotDeployment
//   - 올바른 Deployment → (*Deployment, nil)
//
// (UTF-16 · BOM 처리는 main.go가 Decode를 부르기 전에 이미 한다.)
package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
)

func Decode(r io.Reader) (*Deployment, error) {
	data, err := io.ReadAll(r)
	if err != nil {
		return nil, fmt.Errorf("입력 읽기 실패: %w", err)
	}
	if len(bytes.TrimSpace(data)) == 0 {
		return nil, ErrEmptyInput
	}

	// kind를 먼저 본다 — 목록이나 다른 종류를 Deployment 칸에 억지로 넣어 0으로 채운 채 판정하지 않기 위해.
	var head struct {
		Kind string `json:"kind"`
	}
	if err := json.Unmarshal(data, &head); err != nil {
		return nil, fmt.Errorf("%w: %v", ErrInvalidJSON, err)
	}
	switch head.Kind {
	case "Deployment":
	case "List", "DeploymentList":
		return nil, ErrNotSingle
	default:
		return nil, fmt.Errorf("%w: kind=%q", ErrNotDeployment, head.Kind)
	}

	var d Deployment
	if err := json.Unmarshal(data, &d); err != nil {
		return nil, fmt.Errorf("%w: %v", ErrInvalidJSON, err)
	}
	return &d, nil
}

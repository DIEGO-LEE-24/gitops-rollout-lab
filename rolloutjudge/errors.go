// [Claude 준비] Decode가 돌려줄 오류 종류. 시험은 errors.Is로 이 값을 확인한다.
// Decode에서 fmt.Errorf("...: %w", ErrInvalidJSON)처럼 감싸서 돌려줘도 된다.
package main

import "errors"

var (
	// 입력이 비었거나 공백뿐이다.
	ErrEmptyInput = errors.New("입력이 비어 있음")
	// JSON으로 읽을 수 없다(깨졌거나 잘림).
	ErrInvalidJSON = errors.New("JSON이 아님")
	// `kubectl get deployments -o json`처럼 이름 없이 받은 목록(kind: List)이다.
	ErrNotSingle = errors.New("Deployment 하나가 아니라 목록임 — 이름을 붙여 kubectl get deployment NAME -o json")
	// kind가 Deployment가 아니다(Service · Pod 등).
	ErrNotDeployment = errors.New("Deployment가 아님")
)

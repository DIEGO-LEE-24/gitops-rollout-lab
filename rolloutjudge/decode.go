// [사용자 작성] 입력을 읽어 Deployment 하나로 바꾼다.
//
// 지켜야 할 것(decode_test.go가 확인):
//   - 비었거나 공백뿐인 입력 → ErrEmptyInput
//   - JSON이 아니거나 중간에 잘린 입력 → ErrInvalidJSON
//   - kind가 "List"인 입력 → ErrNotSingle
//   - kind가 "Deployment"가 아닌 입력 → ErrNotDeployment
//   - 올바른 Deployment → (*Deployment, nil)
//
// 오류는 errors.go의 값을 그대로 돌려주거나 fmt.Errorf("…: %w", ErrXxx)로 감싼다.
// (UTF-16 · BOM 처리는 main.go가 Decode를 부르기 전에 이미 한다.)
package main

import (
	"errors"
	"io"
)

func Decode(r io.Reader) (*Deployment, error) {
	_ = r
	// TODO(사용자): 여기를 작성한다. 아래 줄은 지운다.
	return nil, errors.New("TODO: Decode 미작성")
}

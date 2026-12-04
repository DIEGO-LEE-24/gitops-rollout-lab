// [Claude 준비] 시험 도우미. 판정 시험은 Decode를 거치지 않고 encoding/json으로 직접 읽는다
// (Decode를 아직 안 써도 Judge 시험은 Judge만의 결과로 빨강 · 초록이 갈린다).
package main

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func fixtureBytes(t *testing.T, name string) []byte {
	t.Helper()
	b, err := os.ReadFile(filepath.Join("testdata", name))
	if err != nil {
		t.Fatalf("시험 자료를 읽을 수 없음: %v", err)
	}
	return b
}

func loadFixture(t *testing.T, name string) *Deployment {
	t.Helper()
	var d Deployment
	if err := json.Unmarshal(fixtureBytes(t, name), &d); err != nil {
		t.Fatalf("시험 자료 JSON 오류(%s): %v", name, err)
	}
	return &d
}

func runCLI(args []string, stdin string) (code int, stdout, stderr string) {
	var out, errb bytes.Buffer
	code = run(args, strings.NewReader(stdin), &out, &errb)
	return code, out.String(), errb.String()
}

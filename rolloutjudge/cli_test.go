// [Claude 준비] CLI 시험.
//   - 처음부터 초록(Claude 몫인 main.go만 확인): 사용법 · 남는 인자 · 없는 파일 · UTF-16 · -h
//   - 사용자 몫이 끝나야 초록: 판정별 종료코드 · 잘못된 입력 안내 · BOM 붙은 입력
package main

import (
	"strings"
	"testing"
)

// ---- 처음부터 초록 ----

func TestCLIUnknownFlag(t *testing.T) {
	if code, _, _ := runCLI([]string{"-x"}, ""); code != ExitUsage {
		t.Errorf("모르는 옵션 → %d, 기대 %d", code, ExitUsage)
	}
}

func TestCLIExtraArgs(t *testing.T) {
	if code, _, _ := runCLI([]string{"web"}, ""); code != ExitUsage {
		t.Errorf("남는 인자 → %d, 기대 %d", code, ExitUsage)
	}
}

func TestCLIHelp(t *testing.T) {
	code, _, errOut := runCLI([]string{"-h"}, "")
	if code != ExitReady || !strings.Contains(errOut, "종료코드") {
		t.Errorf("-h → %d · 안내에 종료코드 설명이 있어야 함", code)
	}
}

func TestCLIMissingFile(t *testing.T) {
	if code, _, _ := runCLI([]string{"-f", "testdata/없는_파일.json"}, ""); code != ExitNoInput {
		t.Errorf("없는 파일 → %d, 기대 %d", code, ExitNoInput)
	}
}

func TestCLIUTF16(t *testing.T) {
	code, _, errOut := runCLI(nil, "\xff\xfe{\x00}\x00")
	if code != ExitDataErr || !strings.Contains(errOut, "UTF-16") {
		t.Errorf("UTF-16 입력 → %d · %q, 기대 %d와 UTF-16 안내", code, errOut, ExitDataErr)
	}
}

// ---- 사용자 몫(Decode · Judge)이 끝나야 초록 ----

func TestCLIExitCodes(t *testing.T) {
	cases := []struct {
		name   string
		args   []string
		stdin  string
		code   int
		prefix string
	}{
		{"파일 · 준비 완료", []string{"-f", "testdata/01_ready.json"}, "", ExitReady, "READY lab-app/web: "},
		{"파일 · 진행 중", []string{"-f", "testdata/04_new_rs_partial.json"}, "", ExitProgressing, "PROGRESSING lab-app/web: "},
		{"파일 · 실패", []string{"-f", "testdata/06_deadline_exceeded.json"}, "", ExitFailed, "FAILED lab-app/web: "},
		{"표준입력 · 복구 완료", nil, string(fixtureBytes(t, "12_selfheal_restored.json")), ExitReady, "READY lab-app/web: "},
	}
	for _, c := range cases {
		c := c
		t.Run(c.name, func(t *testing.T) {
			code, out, errOut := runCLI(c.args, c.stdin)
			if code != c.code {
				t.Errorf("종료코드 %d, 기대 %d (stderr: %q)", code, c.code, errOut)
			}
			if !strings.HasPrefix(out, c.prefix) || len(strings.TrimSpace(out)) <= len(strings.TrimSpace(c.prefix)) {
				t.Errorf("출력 %q — %q로 시작하고 뒤에 이유가 있어야 함", out, c.prefix)
			}
		})
	}
}

func TestCLIBadInputMessage(t *testing.T) {
	code, _, errOut := runCLI(nil, "error: the server doesn't have a resource type \"deploymnet\"\n")
	if code != ExitDataErr || !strings.Contains(errOut, ErrInvalidJSON.Error()) {
		t.Errorf("JSON이 아닌 입력 → %d · %q, 기대 %d와 %q 안내", code, errOut, ExitDataErr, ErrInvalidJSON.Error())
	}
}

func TestCLIUTF8BOM(t *testing.T) {
	in := "\xef\xbb\xbf" + string(fixtureBytes(t, "01_ready.json"))
	if code, _, errOut := runCLI(nil, in); code != ExitReady {
		t.Errorf("BOM 붙은 올바른 입력 → %d, 기대 %d (stderr: %q)", code, ExitReady, errOut)
	}
}

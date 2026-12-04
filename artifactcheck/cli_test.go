// [Claude Code 구현 · 사용자 검토 예정 · 12-04 diego-01 요청(GPT 상담 3순위)]
// CLI 시험: 종료코드 0 · 2 · 3 · 64 · 65(RUN_ID) · 66, MISMATCH가 MISSING보다 우선, EXTRA는 종료코드에 영향 없음, 출력 형식.
// 매니페스트 내용 검사(65)는 manifest_test.go.
package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

var (
	metrics = `{"run":"run-1","acc":0.91}` + "\n"
	model   = "weights v1\n"
	big     = strings.Repeat("0123456789abcdef", 8192) // 128 KiB — io.Copy 버퍼(32 KiB)보다 커서 여러 번 나눠 읽힌다
)

func TestExitOK(t *testing.T) {
	files := map[string]string{"metrics.json": metrics, "model.txt": model, "sub/big.bin": big}
	// 매니페스트 순서를 일부러 섞어 출력이 경로순인지 본다.
	m := line(model, "model.txt") + line(big, "sub/big.bin") + line(metrics, "metrics.json")
	f := newFixture(t, files, m)

	code, out, errOut := runCLI(f.args()...)
	if code != ExitOK {
		t.Fatalf("종료코드 %d, 기대 %d (stderr: %q)", code, ExitOK, errOut)
	}
	want := "OK metrics.json\nOK model.txt\nOK sub/big.bin\n" +
		"run run-1: 3 files · ok 3 · missing 0 · mismatch 0 · extra 0\n"
	if out != want {
		t.Errorf("stdout\n%s\n기대\n%s", out, want)
	}
	if errOut != "" {
		t.Errorf("stderr가 비어 있어야 함: %q", errOut)
	}
}

func TestExitMissing(t *testing.T) {
	cases := []struct {
		name    string
		missing string
	}{
		{"파일 없음", "model.txt"},
		{"하위 디렉터리째 없음", "ckpt/last.pt"},
		{"상위 경로가 파일", "metrics.json/inner.txt"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			m := line(metrics, "metrics.json") + line("whatever\n", c.missing)
			f := newFixture(t, map[string]string{"metrics.json": metrics}, m)

			code, out, errOut := runCLI(f.args()...)
			if code != ExitMissing {
				t.Fatalf("종료코드 %d, 기대 %d (stderr: %q)", code, ExitMissing, errOut)
			}
			if !strings.Contains(out, "MISSING "+c.missing+"\n") {
				t.Errorf("stdout에 %q 줄이 없음:\n%s", "MISSING "+c.missing, out)
			}
			if !strings.HasSuffix(out, "run run-1: 2 files · ok 1 · missing 1 · mismatch 0 · extra 0\n") {
				t.Errorf("요약 줄이 다름:\n%s", out)
			}
		})
	}
}

func TestExitMismatch(t *testing.T) {
	m := line(metrics, "metrics.json") + line(model, "model.txt")
	f := newFixture(t, map[string]string{"metrics.json": metrics, "model.txt": "weights v2 (덮어씀)\n"}, m)

	code, out, errOut := runCLI(f.args()...)
	if code != ExitMismatch {
		t.Fatalf("종료코드 %d, 기대 %d (stderr: %q)", code, ExitMismatch, errOut)
	}
	want := "OK metrics.json\n" +
		"MISMATCH model.txt expected " + sum(model)[:12] + " got " + sum("weights v2 (덮어씀)\n")[:12] + "\n" +
		"run run-1: 2 files · ok 1 · missing 0 · mismatch 1 · extra 0\n"
	if out != want {
		t.Errorf("stdout\n%s\n기대\n%s", out, want)
	}
}

func TestMismatchWinsOverMissing(t *testing.T) {
	m := line(metrics, "metrics.json") + line(model, "model.txt") + line("x\n", "gone.txt")
	f := newFixture(t, map[string]string{"metrics.json": metrics, "model.txt": "corrupted\n"}, m)

	code, out, _ := runCLI(f.args()...)
	if code != ExitMismatch {
		t.Fatalf("MISSING과 MISMATCH가 함께 → %d, 기대 %d", code, ExitMismatch)
	}
	for _, s := range []string{"MISSING gone.txt\n", "MISMATCH model.txt ", "ok 1 · missing 1 · mismatch 1 · extra 0\n"} {
		if !strings.Contains(out, s) {
			t.Errorf("stdout에 %q 없음:\n%s", s, out)
		}
	}
}

func TestExtraDoesNotChangeExitCode(t *testing.T) {
	extras := map[string]string{"notes.txt": "memo\n", "logs/debug.txt": "trace\n"}
	cases := []struct {
		name     string
		files    map[string]string
		manifest string
		code     int
	}{
		{"OK + EXTRA → 0", map[string]string{"model.txt": model}, line(model, "model.txt"), ExitOK},
		{"MISSING + EXTRA → 2", map[string]string{}, line(model, "model.txt"), ExitMissing},
		{"MISMATCH + EXTRA → 3", map[string]string{"model.txt": "other\n"}, line(model, "model.txt"), ExitMismatch},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			files := map[string]string{}
			for k, v := range c.files {
				files[k] = v
			}
			for k, v := range extras {
				files[k] = v
			}
			f := newFixture(t, files, c.manifest)

			code, out, errOut := runCLI(f.args()...)
			if code != c.code {
				t.Fatalf("종료코드 %d, 기대 %d (stderr: %q)", code, c.code, errOut)
			}
			// EXTRA는 매니페스트 줄 뒤에 경로순으로, 하위 디렉터리는 '/'로.
			if !strings.Contains(out, "EXTRA logs/debug.txt\nEXTRA notes.txt\nrun run-1: 1 files ") {
				t.Errorf("EXTRA 줄이 없거나 순서가 다름:\n%s", out)
			}
			if !strings.HasSuffix(out, " · extra 2\n") {
				t.Errorf("요약에 extra 2가 없음:\n%s", out)
			}
		})
	}
}

func TestUsage(t *testing.T) {
	f := newFixture(t, map[string]string{"model.txt": model}, line(model, "model.txt"))
	cases := []struct {
		name string
		args []string
	}{
		{"인자 없음", nil},
		{"-root 없음", []string{"-run", testRun, "-expect", f.manifest}},
		{"-run 없음", []string{"-root", f.root, "-expect", f.manifest}},
		{"-expect 없음", []string{"-root", f.root, "-run", testRun}},
		{"-root 빈 값", []string{"-root", "", "-run", testRun, "-expect", f.manifest}},
		{"모르는 옵션", append(f.args(), "-x")},
		{"남는 인자", append(f.args(), "extra")},
		{"옵션 값 없음", []string{"-root", f.root, "-expect", f.manifest, "-run"}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			code, out, errOut := runCLI(c.args...)
			if code != ExitUsage {
				t.Errorf("종료코드 %d, 기대 %d (stderr: %q)", code, ExitUsage, errOut)
			}
			if out != "" || !strings.Contains(errOut, "사용법") {
				t.Errorf("stdout은 비고 stderr에 사용법이 있어야 함: stdout %q · stderr %q", out, errOut)
			}
		})
	}
}

func TestHelp(t *testing.T) {
	code, _, errOut := runCLI("-h")
	if code != ExitOK || !strings.Contains(errOut, "종료코드") {
		t.Errorf("-h → %d · 안내에 종료코드 설명이 있어야 함: %q", code, errOut)
	}
}

func TestBadRunID(t *testing.T) {
	f := newFixture(t, map[string]string{"model.txt": model}, line(model, "model.txt"))
	for _, id := range []string{".", "..", "../run-1", "a/b", `a\b`, "run 1", "run*", "실행1", "run-1\n"} {
		t.Run(id, func(t *testing.T) {
			code, out, errOut := runCLI("-root", f.root, "-run", id, "-expect", f.manifest)
			if code != ExitDataErr {
				t.Errorf("RUN_ID %q → %d, 기대 %d", id, code, ExitDataErr)
			}
			if out != "" || !oneLine(errOut) || !strings.Contains(errOut, "RUN_ID") {
				t.Errorf("stdout은 비고 stderr는 RUN_ID 안내 한 줄: stdout %q · stderr %q", out, errOut)
			}
		})
	}
}

func TestNoInput(t *testing.T) {
	f := newFixture(t, map[string]string{"model.txt": model}, line(model, "model.txt"))
	notDir := filepath.Join(f.root, "run-file")
	if err := os.WriteFile(notDir, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	cases := []struct {
		name string
		args []string
		msg  string
	}{
		{"매니페스트 없음", []string{"-root", f.root, "-run", testRun, "-expect", f.manifest + ".없음"}, "매니페스트"},
		{"매니페스트가 디렉터리", []string{"-root", f.root, "-run", testRun, "-expect", f.root}, "매니페스트"},
		{"실행 디렉터리 없음", []string{"-root", f.root, "-run", "run-999", "-expect", f.manifest}, "실행 디렉터리"},
		{"루트 없음", []string{"-root", filepath.Join(f.root, "없는루트"), "-run", testRun, "-expect", f.manifest}, "실행 디렉터리"},
		{"실행 경로가 파일", []string{"-root", f.root, "-run", "run-file", "-expect", f.manifest}, "실행 디렉터리"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			code, out, errOut := runCLI(c.args...)
			if code != ExitNoInput {
				t.Errorf("종료코드 %d, 기대 %d (stderr: %q)", code, ExitNoInput, errOut)
			}
			if out != "" || !oneLine(errOut) || !strings.Contains(errOut, c.msg) {
				t.Errorf("stdout은 비고 stderr는 %q 안내 한 줄: stdout %q · stderr %q", c.msg, out, errOut)
			}
		})
	}
}

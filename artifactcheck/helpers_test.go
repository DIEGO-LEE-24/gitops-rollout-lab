// [Claude Code 구현 · 사용자 검토 예정 · 12-04 diego-01 요청(GPT 상담 3순위)]
// 시험 도우미. 실행 파일을 띄우지 않고 run()을 바로 부른다. 결과 트리는 t.TempDir() 아래에 만든다.
package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/binary"
	"encoding/hex"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"unicode/utf16"
)

const testRun = "run-1"

func runCLI(args ...string) (code int, stdout, stderr string) {
	var out, errb bytes.Buffer
	code = run(args, &out, &errb)
	return code, out.String(), errb.String()
}

func sum(content string) string {
	h := sha256.Sum256([]byte(content))
	return hex.EncodeToString(h[:])
}

// line은 sha256sum 기본 형식(공백 두 칸) 한 줄을 만든다.
func line(content, p string) string {
	return sum(content) + "  " + p + "\n"
}

// writeFiles는 dir 아래에 '/' 경로 → 내용으로 파일을 만든다.
func writeFiles(t *testing.T, dir string, files map[string]string) {
	t.Helper()
	for p, c := range files {
		full := filepath.Join(dir, filepath.FromSlash(p))
		if err := os.MkdirAll(filepath.Dir(full), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(full, []byte(c), 0o644); err != nil {
			t.Fatal(err)
		}
	}
}

type fixture struct {
	root     string // DIR
	runDir   string // DIR/RUN_ID
	manifest string // 매니페스트 파일 경로
}

func (f fixture) args() []string {
	return []string{"-root", f.root, "-run", testRun, "-expect", f.manifest}
}

// newFixture는 DIR/run-1/ 아래에 files를 만들고, 매니페스트 원본 바이트(manifest)를 DIR 밖 파일로 쓴다.
func newFixture(t *testing.T, files map[string]string, manifest string) fixture {
	t.Helper()
	base := t.TempDir()
	f := fixture{
		root:     filepath.Join(base, "results"),
		runDir:   filepath.Join(base, "results", testRun),
		manifest: filepath.Join(base, "expected.sha256"),
	}
	if err := os.MkdirAll(f.runDir, 0o755); err != nil {
		t.Fatal(err)
	}
	writeFiles(t, f.runDir, files)
	if err := os.WriteFile(f.manifest, []byte(manifest), 0o644); err != nil {
		t.Fatal(err)
	}
	return f
}

// utf16LE는 PowerShell 5.1의 `>`처럼 BOM 붙은 UTF-16LE 바이트를 만든다.
func utf16LE(s string) string {
	var b bytes.Buffer
	b.Write([]byte{0xFF, 0xFE})
	for _, u := range utf16.Encode([]rune(s)) {
		_ = binary.Write(&b, binary.LittleEndian, u)
	}
	return b.String()
}

// oneLine은 stderr가 비어 있지 않은 한 줄인지 본다.
func oneLine(s string) bool {
	return strings.Count(s, "\n") == 1 && strings.HasSuffix(s, "\n") && len(strings.TrimSpace(s)) > 0
}

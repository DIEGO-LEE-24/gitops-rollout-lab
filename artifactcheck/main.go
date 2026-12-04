// [Claude Code 구현 · 사용자 검토 예정 · 12-04 diego-01 요청(GPT 상담 3순위)]
// artifactcheck — 실행 ID(RUN_ID)별 결과 파일을 `sha256sum` 형식 매니페스트와 대조하는 CLI.
//
// 결과 파일은 DIR/RUN_ID/<경로>에 있고, 매니페스트 한 줄은 `<64자 16진수>  <경로>`이다.
// 이 파일은 옵션 · 종료코드 · 출력만 맡는다. 매니페스트 읽기는 manifest.go, 해시 대조는 check.go.
//
// 종료코드: 0 모두 OK · 2 MISSING만 있음 · 3 MISMATCH 있음(MISSING보다 우선) · 64 사용법 오류 ·
// 65 자료 오류 · 66 매니페스트나 실행 디렉터리 없음 · 70 내부 오류. EXTRA(매니페스트에 없는 파일)는 종료코드에 영향 없음.
package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
)

const (
	ExitOK       = 0
	ExitMissing  = 2
	ExitMismatch = 3
	ExitUsage    = 64
	ExitDataErr  = 65
	ExitNoInput  = 66
	ExitSoftware = 70
)

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}

func run(args []string, stdout, stderr io.Writer) int {
	fs := flag.NewFlagSet("artifactcheck", flag.ContinueOnError)
	fs.SetOutput(stderr)
	root := fs.String("root", "", "결과 루트 디렉터리(DIR)")
	runID := fs.String("run", "", "실행 ID(RUN_ID) — 결과 파일은 DIR/RUN_ID/ 아래")
	expect := fs.String("expect", "", "sha256sum 형식 매니페스트 파일")
	fs.Usage = func() {
		fmt.Fprintln(stderr, "사용법: artifactcheck -root DIR -run RUN_ID -expect FILE")
		fmt.Fprintln(stderr, "        DIR/RUN_ID/<경로>의 결과 파일을 FILE(한 줄에 `<64자 16진수>  <경로>`)과 대조")
		fmt.Fprintln(stderr, "종료코드: 0 모두 OK · 2 MISSING · 3 MISMATCH(MISSING보다 우선) · 64 사용법 · 65 자료 오류 · 66 매니페스트 · 실행 디렉터리 없음 · 70 내부 오류")
	}
	if err := fs.Parse(args); err != nil {
		if errors.Is(err, flag.ErrHelp) {
			return ExitOK
		}
		return ExitUsage
	}
	if fs.NArg() != 0 {
		fmt.Fprintf(stderr, "남는 인자: %v\n", fs.Args())
		fs.Usage()
		return ExitUsage
	}
	var absent []string
	for _, f := range []struct {
		name, val string
	}{{"-root", *root}, {"-run", *runID}, {"-expect", *expect}} {
		if f.val == "" {
			absent = append(absent, f.name)
		}
	}
	if len(absent) > 0 {
		fmt.Fprintf(stderr, "필수 옵션 없음: %s\n", strings.Join(absent, " "))
		fs.Usage()
		return ExitUsage
	}

	if err := validateRunID(*runID); err != nil {
		fmt.Fprintln(stderr, err)
		return ExitDataErr
	}

	raw, err := readManifest(*expect)
	if err != nil {
		fmt.Fprintln(stderr, err)
		return ExitNoInput
	}
	entries, err := parseManifest(raw)
	if err != nil {
		fmt.Fprintf(stderr, "%s: %v\n", *expect, err)
		return ExitDataErr
	}

	runDir := filepath.Join(*root, *runID)
	if st, err := os.Stat(runDir); err != nil {
		fmt.Fprintf(stderr, "실행 디렉터리를 열 수 없음: %v\n", err)
		return ExitNoInput
	} else if !st.IsDir() {
		fmt.Fprintf(stderr, "실행 디렉터리가 아님(파일임): %s\n", runDir)
		return ExitNoInput
	}

	rep, err := check(runDir, entries)
	if err != nil {
		if errors.Is(err, errNotRegular) {
			fmt.Fprintf(stderr, "%s: %v\n", *expect, err)
			return ExitDataErr
		}
		fmt.Fprintf(stderr, "내부 오류: %v\n", err)
		return ExitSoftware
	}
	printReport(stdout, *runID, rep)
	return rep.exitCode()
}

// readManifest는 매니페스트 파일을 통째로 읽는다(매니페스트는 작다 — 결과 파일은 check.go에서 흘려 읽는다).
// 오류는 모두 「파일 없음 · 읽을 수 없음」(66)으로 본다.
func readManifest(name string) ([]byte, error) {
	f, err := os.Open(name)
	if err != nil {
		return nil, fmt.Errorf("매니페스트를 열 수 없음: %v", err)
	}
	defer f.Close()
	if st, err := f.Stat(); err == nil && st.IsDir() {
		return nil, fmt.Errorf("매니페스트가 디렉터리임: %s", name)
	}
	b, err := io.ReadAll(f)
	if err != nil {
		return nil, fmt.Errorf("매니페스트 읽기 실패: %v", err)
	}
	return b, nil
}

func printReport(w io.Writer, runID string, r Report) {
	for _, res := range r.Results {
		if res.Status == StatusMismatch {
			fmt.Fprintf(w, "%s %s expected %s got %s\n", res.Status, res.Path, res.Want[:12], res.Got[:12])
			continue
		}
		fmt.Fprintf(w, "%s %s\n", res.Status, res.Path)
	}
	for _, p := range r.Extra {
		fmt.Fprintf(w, "EXTRA %s\n", p)
	}
	ok, missing, mismatch := r.counts()
	fmt.Fprintf(w, "run %s: %d files · ok %d · missing %d · mismatch %d · extra %d\n",
		runID, len(r.Results), ok, missing, mismatch, len(r.Extra))
}

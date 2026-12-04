// [Claude 준비] rolloutjudge — `kubectl get deployment NAME -o json` 출력을 받아
// 최신 배포가 끝났는지 판정하고 종료코드로 알려 주는 CLI.
//
// 이 파일은 입출력 · 인코딩 · 종료코드만 맡는다. 판정은 judge.go(Judge), 읽기는 decode.go(Decode) — 둘 다 사용자 작성.
//
// 종료코드: 0 READY · 2 PROGRESSING · 3 FAILED · 64 사용법 오류 · 65 입력 자료 오류 · 66 파일을 열 수 없음 · 70 판정 함수 오류
package main

import (
	"bytes"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"unicode/utf8"
)

const (
	ExitReady       = 0
	ExitProgressing = 2
	ExitFailed      = 3
	ExitUsage       = 64
	ExitDataErr     = 65
	ExitNoInput     = 66
	ExitSoftware    = 70
)

func main() {
	os.Exit(run(os.Args[1:], os.Stdin, os.Stdout, os.Stderr))
}

func run(args []string, stdin io.Reader, stdout, stderr io.Writer) int {
	fs := flag.NewFlagSet("rolloutjudge", flag.ContinueOnError)
	fs.SetOutput(stderr)
	file := fs.String("f", "-", "읽을 JSON 파일(- 이면 표준입력)")
	fs.Usage = func() {
		fmt.Fprintln(stderr, "사용법: kubectl get deployment NAME -n NS -o json | rolloutjudge")
		fmt.Fprintln(stderr, "        rolloutjudge -f saved.json")
		fmt.Fprintln(stderr, "종료코드: 0 READY · 2 PROGRESSING · 3 FAILED · 64 사용법 · 65 입력 오류 · 66 파일 없음 · 70 판정 함수 오류")
	}
	if err := fs.Parse(args); err != nil {
		if errors.Is(err, flag.ErrHelp) {
			return ExitReady
		}
		return ExitUsage
	}
	if fs.NArg() != 0 {
		fmt.Fprintf(stderr, "남는 인자: %v\n", fs.Args())
		fs.Usage()
		return ExitUsage
	}

	var src io.Reader = stdin
	name := "표준입력"
	if *file != "-" {
		f, err := os.Open(*file)
		if err != nil {
			fmt.Fprintf(stderr, "파일을 열 수 없음: %v\n", err)
			return ExitNoInput
		}
		defer f.Close()
		src = f
		name = *file
	} else if f, ok := stdin.(*os.File); ok {
		// 파이프 없이 실행하면 키보드 입력을 기다리며 멈추므로 사용법을 보여 주고 끝낸다.
		if st, err := f.Stat(); err == nil && st.Mode()&os.ModeCharDevice != 0 {
			fs.Usage()
			return ExitUsage
		}
	}

	raw, err := io.ReadAll(src)
	if err != nil {
		fmt.Fprintf(stderr, "%s 읽기 실패: %v\n", name, err)
		return ExitNoInput
	}
	clean, err := normalizeEncoding(raw)
	if err != nil {
		fmt.Fprintf(stderr, "%s: %v\n", name, err)
		return ExitDataErr
	}

	d, err := Decode(bytes.NewReader(clean))
	if err != nil {
		fmt.Fprintf(stderr, "%s: 입력 오류: %v\n", name, err)
		return ExitDataErr
	}
	if d == nil {
		fmt.Fprintln(stderr, "Decode가 오류 없이 nil을 돌려줌 — 판정할 수 없음")
		return ExitSoftware
	}

	v := Judge(d)
	code, ok := exitCodeFor(v.State)
	if !ok {
		fmt.Fprintf(stderr, "Judge가 알 수 없는 상태를 돌려줌: %q (READY · PROGRESSING · FAILED 중 하나여야 함)\n", v.State)
		return ExitSoftware
	}
	fmt.Fprintf(stdout, "%s %s/%s: %s\n", v.State, d.Metadata.Namespace, d.Metadata.Name, v.Reason)
	return code
}

func exitCodeFor(s State) (int, bool) {
	switch s {
	case Ready:
		return ExitReady, true
	case Progressing:
		return ExitProgressing, true
	case Failed:
		return ExitFailed, true
	}
	return 0, false
}

var errUTF16 = errors.New("UTF-16으로 저장된 입력임 — Windows PowerShell 5.1의 `>`가 이렇게 저장한다. " +
	"Git Bash에서 다시 저장하거나 PowerShell에서는 `kubectl ... -o json | Out-File -Encoding ascii 파일.json`으로 저장")

// normalizeEncoding은 UTF-8 BOM을 떼고, UTF-16(BOM 있음)과 UTF-8이 아닌 입력은 안내 오류로 돌려준다.
func normalizeEncoding(b []byte) ([]byte, error) {
	if bytes.HasPrefix(b, []byte{0xFF, 0xFE}) || bytes.HasPrefix(b, []byte{0xFE, 0xFF}) {
		return nil, errUTF16
	}
	b = bytes.TrimPrefix(b, []byte{0xEF, 0xBB, 0xBF})
	if !utf8.Valid(b) {
		return nil, errors.New("UTF-8이 아닌 입력")
	}
	return b, nil
}

// [Claude Code 구현 · 사용자 검토 예정 · 12-04 diego-01 요청(GPT 상담 3순위)]
// 매니페스트 시험: 받아들일 것(CRLF · UTF-8 BOM · ` *` · 공백 한 칸 · 주석 · '\' 구분자)과
// 막을 것(경로 탈출 · 절대 경로 · 중복 · 잘못된 해시 · 빈 매니페스트 · UTF-16 → 65).
package main

import (
	"strings"
	"testing"
)

const (
	aTxt = "alpha\n"
	bTxt = "beta\n"
)

func TestManifestAccepted(t *testing.T) {
	files := map[string]string{"a.txt": aTxt, "sub/b.txt": bTxt}
	ha, hb := sum(aTxt), sum(bTxt)
	cases := []struct {
		name     string
		manifest string
	}{
		{"CRLF + UTF-8 BOM", "\xef\xbb\xbf" + ha + "  a.txt\r\n" + hb + "  sub/b.txt\r\n"},
		{"* 바이너리 표시", ha + " *a.txt\n" + hb + " *sub/b.txt\n"},
		{"공백 한 칸", ha + " a.txt\n" + hb + " sub/b.txt\n"},
		{"주석 · 빈 줄", "# run-1 결과\n\n" + ha + "  a.txt\n   \n# 끝\n" + hb + "  sub/b.txt\n\n"},
		{"역슬래시 구분자", ha + "  a.txt\n" + hb + `  sub\b.txt` + "\n"},
		{"./ 접두", ha + "  ./a.txt\n" + hb + "  ./sub/b.txt\n"},
		{"대문자 해시", strings.ToUpper(ha) + "  a.txt\n" + strings.ToUpper(hb) + "  sub/b.txt\n"},
		{"마지막 줄바꿈 없음", ha + "  a.txt\n" + hb + "  sub/b.txt"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			f := newFixture(t, files, c.manifest)
			code, out, errOut := runCLI(f.args()...)
			if code != ExitOK {
				t.Fatalf("종료코드 %d, 기대 %d (stderr: %q)", code, ExitOK, errOut)
			}
			want := "OK a.txt\nOK sub/b.txt\nrun run-1: 2 files · ok 2 · missing 0 · mismatch 0 · extra 0\n"
			if out != want {
				t.Errorf("stdout\n%s\n기대\n%s", out, want)
			}
		})
	}
}

func TestManifestRejected(t *testing.T) {
	files := map[string]string{"a.txt": aTxt, "sub/b.txt": bTxt}
	ha := sum(aTxt)
	cases := []struct {
		name     string
		manifest string
		msg      string // stderr에 들어 있어야 할 말
	}{
		{"경로 탈출 ../", ha + "  ../secret.txt\n", ".."},
		{"경로 탈출 중간 ..", ha + "  sub/../../secret.txt\n", ".."},
		{"경로 탈출 역슬래시", ha + `  sub\..\..\secret.txt` + "\n", ".."},
		{"절대 경로 /", ha + "  /etc/passwd\n", "절대 경로"},
		{"절대 경로 \\", ha + `  \Windows\win.ini` + "\n", "절대 경로"},
		{"절대 경로 UNC", ha + `  \\server\share\a.txt` + "\n", "절대 경로"},
		{"절대 경로 드라이브", ha + `  C:\a.txt` + "\n", "절대 경로"},
		{"드라이브 기준 상대", ha + "  C:a.txt\n", "절대 경로"},
		{"경로 중복", ha + "  a.txt\n" + ha + "  a.txt\n", "중복"},
		{"구분자만 다른 중복", ha + "  sub/b.txt\n" + ha + `  sub\b.txt` + "\n", "중복"},
		{"./ 만 다른 중복", ha + "  a.txt\n" + ha + "  ./a.txt\n", "중복"},
		{"16진수 아닌 해시", strings.Repeat("g", 64) + "  a.txt\n", "16진수"},
		{"해시 63자", ha[:63] + "  a.txt\n", "해시 길이 63자"},
		{"해시 65자", ha + "0  a.txt\n", "해시 길이 65자"},
		{"해시 뒤 공백 없음", ha + "\n", "형식 오류"},
		{"경로 없음", ha + " \n", "경로가 비어"},
		{"경로 앞 공백(세 칸)", ha + "   a.txt\n", "공백"},
		{"경로가 . 뿐", ha + "  .\n", "파일 경로가 아님"},
		{"경로에 탭", ha + "  a\tb.txt\n", "제어 문자"},
		{"빈 파일", "", "항목이 없음"},
		{"주석과 빈 줄뿐", "# 비었음\n\n   \r\n", "항목이 없음"},
		{"UTF-16LE(PowerShell 5.1 >)", utf16LE(ha + "  a.txt\r\n"), "PowerShell 5.1"},
		{"UTF-16BE", "\xfe\xff\x00a", "PowerShell 5.1"},
		{"BOM 없는 UTF-16", "a\x00b\x00", "UTF-16"},
		{"UTF-8 아님", ha + "  \xc0\xaf.txt\n", "UTF-8"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			f := newFixture(t, files, c.manifest)
			code, out, errOut := runCLI(f.args()...)
			if code != ExitDataErr {
				t.Fatalf("종료코드 %d, 기대 %d (stdout %q · stderr %q)", code, ExitDataErr, out, errOut)
			}
			if out != "" {
				t.Errorf("자료 오류면 stdout은 비어야 함: %q", out)
			}
			if !oneLine(errOut) || !strings.Contains(errOut, c.msg) {
				t.Errorf("stderr는 %q가 든 한 줄이어야 함: %q", c.msg, errOut)
			}
		})
	}
}

// 매니페스트 줄이 디렉터리를 가리키면 매니페스트가 틀린 것(65)이지 MISSING이 아니다.
func TestManifestEntryIsDirectory(t *testing.T) {
	for _, p := range []string{"sub", "sub/"} {
		t.Run(p, func(t *testing.T) {
			f := newFixture(t, map[string]string{"sub/b.txt": bTxt}, sum(bTxt)+"  "+p+"\n")
			code, out, errOut := runCLI(f.args()...)
			if code != ExitDataErr || out != "" || !oneLine(errOut) || !strings.Contains(errOut, "일반 파일이 아님") {
				t.Errorf("디렉터리 항목 %q → %d · stdout %q · stderr %q, 기대 %d와 안내 한 줄", p, code, out, errOut, ExitDataErr)
			}
		})
	}
}

func TestParseManifestNormalizes(t *testing.T) {
	ha := sum(aTxt)
	raw := "\xef\xbb\xbf# 주석\r\n" + strings.ToUpper(ha) + ` *.\sub\b.txt` + "\r\n" + ha + "  sub//c.txt\r\n"
	got, err := parseManifest([]byte(raw))
	if err != nil {
		t.Fatalf("오류: %v", err)
	}
	want := []Entry{{Hash: ha, Path: "sub/b.txt", Line: 2}, {Hash: ha, Path: "sub/c.txt", Line: 3}}
	if len(got) != len(want) {
		t.Fatalf("항목 %d개, 기대 %d개: %+v", len(got), len(want), got)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Errorf("%d번째 항목 %+v, 기대 %+v", i, got[i], want[i])
		}
	}
}

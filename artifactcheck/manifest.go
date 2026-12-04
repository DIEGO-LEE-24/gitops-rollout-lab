// [Claude Code 구현 · 사용자 검토 예정 · 12-04 diego-01 요청(GPT 상담 3순위)]
// 매니페스트(`sha256sum` 출력 형식) 읽기 · RUN_ID 검사 · 인코딩 정리.
// 여기서 돌려주는 오류는 모두 자료 오류(65)이고 한 줄짜리다.
package main

import (
	"bytes"
	"errors"
	"fmt"
	"path"
	"regexp"
	"strings"
	"unicode/utf8"
)

// Entry는 매니페스트 한 항목.
type Entry struct {
	Hash string // 소문자 16진수 64자
	Path string // '/'로 나눈 정리된 상대 경로(DIR/RUN_ID 기준)
	Line int    // 매니페스트 줄 번호(1부터)
}

var runIDPattern = regexp.MustCompile(`^[A-Za-z0-9._-]+$`)

// validateRunID는 RUN_ID가 디렉터리 이름 하나로만 쓰이게 막는다(구분자 · 공백 · . · .. 불가).
func validateRunID(id string) error {
	if !runIDPattern.MatchString(id) || id == "." || id == ".." {
		return fmt.Errorf("RUN_ID가 올바르지 않음: %q — 영문 · 숫자 · . _ - 만 쓸 수 있고 . 과 .. 은 안 됨", id)
	}
	return nil
}

var (
	errUTF16 = errors.New("UTF-16으로 저장된 매니페스트임 — Windows PowerShell 5.1의 `>`가 이렇게 저장한다. " +
		"Git Bash에서 `sha256sum ... > 파일`로 다시 만들거나 PowerShell에서는 `... | Out-File -Encoding utf8 파일`로 저장")
	errNUL = errors.New("NUL 바이트가 있음 — BOM 없는 UTF-16일 수 있음(Windows PowerShell 5.1 등). UTF-8로 다시 저장")
)

// normalizeEncoding은 UTF-8 BOM을 떼고, UTF-16(BOM 있음 · NUL 바이트)과 UTF-8이 아닌 입력은 안내 오류로 돌려준다.
func normalizeEncoding(b []byte) ([]byte, error) {
	if bytes.HasPrefix(b, []byte{0xFF, 0xFE}) || bytes.HasPrefix(b, []byte{0xFE, 0xFF}) {
		return nil, errUTF16
	}
	b = bytes.TrimPrefix(b, []byte{0xEF, 0xBB, 0xBF})
	if bytes.IndexByte(b, 0) >= 0 {
		return nil, errNUL
	}
	if !utf8.Valid(b) {
		return nil, errors.New("UTF-8이 아닌 매니페스트")
	}
	return b, nil
}

// parseManifest는 매니페스트 원본 바이트를 항목 목록으로 바꾼다.
// 빈 줄 · '#'로 시작하는 줄은 건너뛰고, CRLF를 받아들인다. 항목이 하나도 없으면 오류.
func parseManifest(raw []byte) ([]Entry, error) {
	b, err := normalizeEncoding(raw)
	if err != nil {
		return nil, err
	}
	var entries []Entry
	seen := make(map[string]int)
	for i, line := range strings.Split(string(b), "\n") {
		n := i + 1
		line = strings.TrimSuffix(line, "\r")
		if strings.TrimSpace(line) == "" || strings.HasPrefix(line, "#") {
			continue
		}
		e, err := parseLine(line)
		if err != nil {
			return nil, fmt.Errorf("%d번째 줄: %w", n, err)
		}
		if first, dup := seen[e.Path]; dup {
			return nil, fmt.Errorf("%d번째 줄: 경로 중복 %q (%d번째 줄과 같은 파일)", n, e.Path, first)
		}
		seen[e.Path] = n
		e.Line = n
		entries = append(entries, e)
	}
	if len(entries) == 0 {
		return nil, errors.New("항목이 없음(빈 줄과 # 주석뿐)")
	}
	return entries, nil
}

// parseLine은 `<해시>  <경로>`(공백 두 칸) · `<해시> *<경로>`(바이너리 표시) · `<해시> <경로>`(공백 한 칸)를 읽는다.
func parseLine(line string) (Entry, error) {
	sp := strings.IndexByte(line, ' ')
	if sp < 0 {
		return Entry{}, errors.New("형식 오류: `<64자 16진수>  <경로>` 꼴이 아님(해시 뒤 공백 없음)")
	}
	h := line[:sp]
	if len(h) != 64 {
		return Entry{}, fmt.Errorf("해시 길이 %d자(SHA-256은 16진수 64자)", utf8.RuneCountInString(h))
	}
	if !isHex(h) {
		return Entry{}, errors.New("해시에 16진수가 아닌 글자가 있음")
	}
	rest := line[sp+1:]
	if strings.HasPrefix(rest, "*") || strings.HasPrefix(rest, " ") {
		rest = rest[1:]
	}
	p, err := cleanPath(rest)
	if err != nil {
		return Entry{}, err
	}
	return Entry{Hash: strings.ToLower(h), Path: p}, nil
}

func isHex(s string) bool {
	for i := 0; i < len(s); i++ {
		c := s[i]
		if !('0' <= c && c <= '9' || 'a' <= c && c <= 'f' || 'A' <= c && c <= 'F') {
			return false
		}
	}
	return true
}

// cleanPath는 '\'를 '/'로 바꾸고 정리한다. 절대 경로 · 드라이브 문자 · '..' 마디는 막는다
// (실행 디렉터리 밖 파일을 읽지 않게). 운영체제와 상관없이 같은 규칙을 쓴다.
func cleanPath(p string) (string, error) {
	if p == "" {
		return "", errors.New("경로가 비어 있음")
	}
	if strings.TrimSpace(p) != p {
		return "", fmt.Errorf("경로 앞뒤에 공백이 있음: %q", p)
	}
	for _, r := range p {
		if r < 0x20 || r == 0x7f {
			return "", fmt.Errorf("경로에 제어 문자가 있음: %q", p)
		}
	}
	s := strings.ReplaceAll(p, `\`, "/")
	if strings.HasPrefix(s, "/") || hasDriveLetter(s) {
		return "", fmt.Errorf("절대 경로는 안 됨: %q (DIR/RUN_ID 기준 상대 경로여야 함)", p)
	}
	for _, seg := range strings.Split(s, "/") {
		if seg == ".." {
			return "", fmt.Errorf("경로에 .. 마디가 있음: %q (실행 디렉터리 밖을 가리킬 수 있음)", p)
		}
	}
	c := path.Clean(s)
	if c == "." {
		return "", fmt.Errorf("파일 경로가 아님: %q", p)
	}
	return c, nil
}

// hasDriveLetter는 `C:` · `C:\x` · `C:x`(드라이브 기준 상대 경로)를 잡는다.
func hasDriveLetter(s string) bool {
	return len(s) >= 2 && s[1] == ':' && ('a' <= s[0] && s[0] <= 'z' || 'A' <= s[0] && s[0] <= 'Z')
}

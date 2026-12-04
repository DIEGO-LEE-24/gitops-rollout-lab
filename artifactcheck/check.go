// [Claude Code 구현 · 사용자 검토 예정 · 12-04 diego-01 요청(GPT 상담 3순위)]
// 해시 대조: 매니페스트 항목마다 DIR/RUN_ID/<경로>를 흘려 읽어(io.Copy → sha256) OK · MISSING · MISMATCH를 매기고,
// 실행 디렉터리를 훑어 매니페스트에 없는 파일(EXTRA)을 찾는다.
package main

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"sort"
	"syscall"
)

const (
	StatusOK       = "OK"
	StatusMissing  = "MISSING"
	StatusMismatch = "MISMATCH"
)

// Result는 매니페스트 항목 하나의 대조 결과.
type Result struct {
	Path   string
	Status string
	Want   string // 매니페스트의 해시
	Got    string // 실제 해시(MISSING이면 빈 값)
}

// Report는 실행 하나의 대조 결과. Results · Extra 모두 경로순.
type Report struct {
	Results []Result
	Extra   []string // 실행 디렉터리에 있지만 매니페스트에 없는 파일 — 종료코드에 영향 없음
}

func (r Report) counts() (ok, missing, mismatch int) {
	for _, res := range r.Results {
		switch res.Status {
		case StatusOK:
			ok++
		case StatusMissing:
			missing++
		case StatusMismatch:
			mismatch++
		}
	}
	return ok, missing, mismatch
}

// exitCode: 손상(MISMATCH)이 빠짐(MISSING)보다 우선. EXTRA는 보지 않는다.
func (r Report) exitCode() int {
	_, missing, mismatch := r.counts()
	switch {
	case mismatch > 0:
		return ExitMismatch
	case missing > 0:
		return ExitMissing
	}
	return ExitOK
}

var (
	errMissing    = errors.New("파일 없음")
	errNotRegular = errors.New("일반 파일이 아님(디렉터리 · 장치 등) — 매니페스트에는 파일만 적는다")
)

func check(runDir string, entries []Entry) (Report, error) {
	var rep Report
	listed := make(map[string]bool, len(entries))
	for _, e := range entries {
		listed[e.Path] = true
		got, err := hashFile(filepath.Join(runDir, filepath.FromSlash(e.Path)))
		switch {
		case errors.Is(err, errMissing):
			rep.Results = append(rep.Results, Result{Path: e.Path, Status: StatusMissing, Want: e.Hash})
		case err != nil:
			return Report{}, fmt.Errorf("%d번째 줄 %s: %w", e.Line, e.Path, err)
		case got == e.Hash:
			rep.Results = append(rep.Results, Result{Path: e.Path, Status: StatusOK, Want: e.Hash, Got: got})
		default:
			rep.Results = append(rep.Results, Result{Path: e.Path, Status: StatusMismatch, Want: e.Hash, Got: got})
		}
	}
	sort.Slice(rep.Results, func(i, j int) bool { return rep.Results[i].Path < rep.Results[j].Path })

	extra, err := findExtra(runDir, listed)
	if err != nil {
		return Report{}, err
	}
	rep.Extra = extra
	return rep, nil
}

// hashFile은 파일을 메모리에 다 올리지 않고 흘려 읽어 SHA-256(소문자 16진수)을 돌려준다.
// 파일이 없거나 상위 경로가 파일이면 errMissing, 일반 파일이 아니면 errNotRegular.
func hashFile(name string) (string, error) {
	st, err := os.Stat(name)
	if err != nil {
		if errors.Is(err, fs.ErrNotExist) || errors.Is(err, syscall.ENOTDIR) {
			return "", errMissing
		}
		return "", err
	}
	if !st.Mode().IsRegular() {
		return "", errNotRegular
	}
	f, err := os.Open(name)
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := sha256.New()
	if _, err := io.Copy(h, f); err != nil {
		return "", err
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}

// findExtra는 실행 디렉터리 아래 디렉터리가 아닌 항목 중 매니페스트에 없는 것을 '/' 경로로 돌려준다.
// 심볼릭 링크는 따라 들어가지 않는다(WalkDir 기본 동작).
func findExtra(runDir string, listed map[string]bool) ([]string, error) {
	var extra []string
	err := filepath.WalkDir(runDir, func(p string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.IsDir() {
			return nil
		}
		rel, err := filepath.Rel(runDir, p)
		if err != nil {
			return err
		}
		if rel = filepath.ToSlash(rel); !listed[rel] {
			extra = append(extra, rel)
		}
		return nil
	})
	if err != nil {
		return nil, fmt.Errorf("실행 디렉터리 훑기 실패: %w", err)
	}
	sort.Strings(extra)
	return extra, nil
}

// [Claude Code 구현 · 12-06 · 사용자 검토 전] verify 서비스 시험 — 정상판 · 불량판 응답과 클라이언트 모드 출력.
package main

import (
	"bytes"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func get(t *testing.T, h http.Handler, path string) (int, string, http.Header) {
	t.Helper()
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(http.MethodGet, path, nil))
	b, _ := io.ReadAll(rec.Body)
	return rec.Code, strings.TrimSpace(string(b)), rec.Header()
}

func TestVersionReturnsBuildVersion(t *testing.T) {
	code, body, hdr := get(t, newHandler("v1", true, "pod-a"), "/version")
	if code != 200 || body != "v1" {
		t.Fatalf("/version → %d %q, 기대 200 \"v1\"", code, body)
	}
	if hdr.Get("X-Served-By") != "pod-a" {
		t.Errorf("X-Served-By = %q, 기대 pod-a", hdr.Get("X-Served-By"))
	}
}

func TestHealthzHealthyBuild(t *testing.T) {
	if code, body, _ := get(t, newHandler("v1", true, "p"), "/healthz"); code != 200 || body != "ok" {
		t.Fatalf("정상판 /healthz → %d %q, 기대 200 ok", code, body)
	}
}

func TestHealthzBrokenBuildAlways503(t *testing.T) {
	h := newHandler("v2", false, "p")
	for i := 0; i < 3; i++ {
		if code, _, _ := get(t, h, "/healthz"); code != http.StatusServiceUnavailable {
			t.Fatalf("불량판 /healthz %d번째 → %d, 기대 503", i+1, code)
		}
	}
	// 불량판도 /version은 답한다 — 「응답이 온다」와 「준비됨」은 다르다는 것을 보이려는 것.
	if code, body, _ := get(t, h, "/version"); code != 200 || body != "v2" {
		t.Fatalf("불량판 /version → %d %q, 기대 200 v2", code, body)
	}
}

func TestPostNotAllowed(t *testing.T) {
	rec := httptest.NewRecorder()
	newHandler("v1", true, "p").ServeHTTP(rec, httptest.NewRequest(http.MethodPost, "/version", nil))
	if rec.Code != http.StatusMethodNotAllowed {
		t.Fatalf("POST /version → %d, 기대 405", rec.Code)
	}
}

func TestProbePrintsBodyAndServedBy(t *testing.T) {
	srv := httptest.NewServer(newHandler("v1", true, "pod-b"))
	defer srv.Close()
	var out bytes.Buffer
	if code := probe(srv.URL+"/version", 3, time.Second, &out); code != exitOK {
		t.Fatalf("probe 종료코드 %d, 기대 0", code)
	}
	want := strings.Repeat("v1\tpod-b\n", 3)
	if out.String() != want {
		t.Fatalf("probe 출력 %q, 기대 %q", out.String(), want)
	}
}

func TestProbeReportsNon200(t *testing.T) {
	srv := httptest.NewServer(newHandler("v2", false, "p"))
	defer srv.Close()
	var out bytes.Buffer
	if code := probe(srv.URL+"/healthz", 1, time.Second, &out); code != exitBadReply {
		t.Fatalf("503 응답 → 종료코드 %d, 기대 %d", code, exitBadReply)
	}
	if !strings.HasPrefix(out.String(), "ERR\tHTTP 503") {
		t.Fatalf("출력 %q, 기대 ERR<TAB>HTTP 503", out.String())
	}
}

func TestRunUsageErrors(t *testing.T) {
	var o, e bytes.Buffer
	if c := run([]string{"extra"}, &o, &e); c != exitUsage {
		t.Errorf("남는 인자 → %d, 기대 %d", c, exitUsage)
	}
	if c := run([]string{"-get", "http://x", "-count", "0"}, &o, &e); c != exitUsage {
		t.Errorf("-count 0 → %d, 기대 %d", c, exitUsage)
	}
	if c := run([]string{"-nope"}, &o, &e); c != exitUsage {
		t.Errorf("모르는 옵션 → %d, 기대 %d", c, exitUsage)
	}
}

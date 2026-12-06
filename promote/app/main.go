// [Claude Code 구현 · 12-06 · 사용자 검토 전] P1 검증용 HTTP 서비스 — 표준 라이브러리만 사용.
//
// 서버 모드(기본):
//   - GET /version → 빌드 때 박은 판 문자열 한 줄(예: v1). 응답 머리글 X-Served-By = 파드 이름(호스트 이름).
//   - GET /healthz → 정상판은 200 "ok", 불량판(-X main.healthz=fail로 빌드)은 항상 503 — readinessProbe가 영원히 실패한다.
//
// 판과 불량 여부는 실행 옵션이 아니라 이미지에 박는다(go build -ldflags "-X main.version=v2 -X main.healthz=fail").
// 그래서 승격 커밋은 이미지 태그 한 줄만 바꾸고, 불량은 「잘못 만든 릴리스」 그대로 들어온다.
//
// 클라이언트 모드(-get URL): 클러스터 안 확인 파드에서 kubectl exec로 부른다(scratch 이미지라 curl · 셸 없음).
// 요청마다 연결을 새로 열어(Keep-Alive 끔) Service 뒤의 여러 파드에 나뉘어 가게 하고, 한 줄에 「본문<TAB>X-Served-By」를 찍는다.
//
// 종료코드: 0 정상(클라이언트는 모든 요청 200) · 1 실패 응답 있음 · 64 사용법 오류 · 70 서버 오류
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"
)

// 빌드 때 -ldflags "-X main.version=... -X main.healthz=..."로 바꾼다.
var (
	version = "dev"
	healthz = "ok" // "fail"이면 /healthz가 항상 503(의도한 불량판)
)

const (
	exitOK       = 0
	exitBadReply = 1
	exitUsage    = 64
	exitSoftware = 70
)

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr))
}

func run(args []string, stdout, stderr io.Writer) int {
	fs := flag.NewFlagSet("verify", flag.ContinueOnError)
	fs.SetOutput(stderr)
	addr := fs.String("addr", ":8080", "서버 모드에서 들을 주소")
	get := fs.String("get", "", "클라이언트 모드: 이 주소로 GET 하고 본문을 찍는다")
	count := fs.Int("count", 1, "클라이언트 모드 요청 횟수(1~100)")
	timeout := fs.Duration("timeout", 3*time.Second, "클라이언트 모드 요청 하나의 제한 시간")
	if err := fs.Parse(args); err != nil {
		if errors.Is(err, flag.ErrHelp) {
			return exitOK
		}
		return exitUsage
	}
	if fs.NArg() != 0 {
		fmt.Fprintf(stderr, "남는 인자: %v\n", fs.Args())
		return exitUsage
	}
	if *get != "" {
		if *count < 1 || *count > 100 {
			fmt.Fprintln(stderr, "-count는 1~100")
			return exitUsage
		}
		return probe(*get, *count, *timeout, stdout)
	}
	return serve(*addr, stderr)
}

// newHandler는 서버 모드의 경로를 만든다. host는 X-Served-By에 넣을 이름.
func newHandler(ver string, healthy bool, host string) http.Handler {
	mux := http.NewServeMux()
	mux.HandleFunc("GET /version", func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/plain; charset=utf-8")
		w.Header().Set("X-Served-By", host)
		fmt.Fprintln(w, ver)
	})
	mux.HandleFunc("GET /healthz", func(w http.ResponseWriter, _ *http.Request) {
		if !healthy {
			http.Error(w, "unhealthy build", http.StatusServiceUnavailable)
			return
		}
		fmt.Fprintln(w, "ok")
	})
	return mux
}

func serve(addr string, stderr io.Writer) int {
	host, _ := os.Hostname()
	srv := &http.Server{
		Addr:              addr,
		Handler:           newHandler(version, healthz != "fail", host),
		ReadHeaderTimeout: 5 * time.Second,
	}
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGTERM, os.Interrupt)
	defer stop()
	errc := make(chan error, 1)
	go func() { errc <- srv.ListenAndServe() }()
	fmt.Fprintf(stderr, "verify %s (healthz=%s) %s 듣는 중\n", version, healthz, addr)
	select {
	case err := <-errc:
		fmt.Fprintf(stderr, "서버 오류: %v\n", err)
		return exitSoftware
	case <-ctx.Done():
	}
	sctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if err := srv.Shutdown(sctx); err != nil {
		fmt.Fprintf(stderr, "종료 오류: %v\n", err)
		return exitSoftware
	}
	return exitOK
}

// probe는 url로 n번 GET 하고 한 줄씩 「본문<TAB>X-Served-By」(실패면 「ERR<TAB>이유」)를 찍는다.
func probe(url string, n int, timeout time.Duration, stdout io.Writer) int {
	client := &http.Client{
		Timeout:   timeout,
		Transport: &http.Transport{DisableKeepAlives: true},
	}
	code := exitOK
	for i := 0; i < n; i++ {
		body, by, err := getOnce(client, url)
		if err != nil {
			fmt.Fprintf(stdout, "ERR\t%v\n", err)
			code = exitBadReply
			continue
		}
		fmt.Fprintf(stdout, "%s\t%s\n", body, by)
	}
	return code
}

func getOnce(c *http.Client, url string) (body, servedBy string, err error) {
	resp, err := c.Get(url)
	if err != nil {
		return "", "", err
	}
	defer resp.Body.Close()
	b, err := io.ReadAll(io.LimitReader(resp.Body, 4096))
	if err != nil {
		return "", "", err
	}
	if resp.StatusCode != http.StatusOK {
		return "", "", fmt.Errorf("HTTP %d", resp.StatusCode)
	}
	by := resp.Header.Get("X-Served-By")
	if by == "" {
		by = "-"
	}
	return strings.TrimSpace(string(b)), by, nil
}

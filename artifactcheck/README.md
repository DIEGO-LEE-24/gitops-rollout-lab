# artifactcheck

작성 주체: Claude Code 구현 · 사용자 검토 예정 (12-04 diego-01 요청 · GPT 상담 3순위)

## 목적

실험 실행 하나(RUN_ID)가 남긴 결과 파일(지표 · 모델 · 로그)이 기록해 둔 SHA-256과 같은지 확인한다.
「파일이 없다(MISSING)」와 「파일이 바뀌었다(MISMATCH)」를 종료코드로 나눠, 파이프라인이 재실행(빠짐)과 경보(손상)를 다르게 처리할 수 있게 한다.
표준 라이브러리만 쓰는 Go CLI(`go 1.22`).

`sha256sum -c`는 둘 다 종료코드 1이다. 아래 예제 2 · 3을 `sha256sum -c`로 돌려도 둘 다 1이 나왔다(12-04 Git Bash에서 확인).

## 사용법

```
artifactcheck -root DIR -run RUN_ID -expect FILE
```

- 결과 파일: `DIR/RUN_ID/<경로>`
- `FILE`: `sha256sum` 형식 매니페스트. 경로는 `DIR/RUN_ID` 기준 상대 경로.
- 빌드: `cd artifactcheck && go build -o artifactcheck.exe .` (실행 파일은 `.gitignore`에 있음)
- 시험: `cd artifactcheck && go vet ./... && go test -count=1 ./...`

출력(표준출력):

- 매니페스트 항목마다 한 줄, 경로순: `OK <경로>` · `MISSING <경로>` · `MISMATCH <경로> expected <앞 12자> got <앞 12자>`
- 그다음 매니페스트에 없는데 실행 디렉터리에 있는 파일: `EXTRA <경로>`(경로순). **EXTRA는 종료코드를 바꾸지 않는다.** 알려 주기만 한다.
- 마지막 줄 요약: `run <RUN_ID>: <n> files · ok <a> · missing <b> · mismatch <c> · extra <d>` (`n` = 매니페스트 항목 수)

결과 파일은 `io.Copy`로 `sha256.New()`에 흘려 넣어 해시한다(파일 전체를 메모리에 올리지 않음).

검사 순서: 옵션(64) → RUN_ID(65) → 매니페스트 열기(66) → 매니페스트 내용(65) → 실행 디렉터리(66) → 파일별 대조 → 0 · 2 · 3.
64 · 65 · 66 · 70이면 표준출력은 비고, 표준오류에 이유가 나온다(65 · 66은 한 줄).

## 종료코드

| 코드 | 뜻 | 언제 |
|---|---|---|
| 0 | 모두 OK | 매니페스트의 모든 파일이 있고 해시가 같음(EXTRA는 있어도 0) |
| 2 | 결과 빠짐 | MISSING이 하나 이상, MISMATCH는 없음 |
| 3 | 손상 | MISMATCH가 하나 이상(MISSING이 같이 있어도 3 — 손상이 우선) |
| 64 | 사용법 오류 | `-root` · `-run` · `-expect` 중 빠짐 · 빈 값, 모르는 옵션, 남는 인자 |
| 65 | 자료 오류 | RUN_ID 형식, 매니페스트 내용(아래), 매니페스트 항목이 디렉터리 · 장치를 가리킴 |
| 66 | 입력 없음 | 매니페스트 파일이 없음 · 디렉터리임, `DIR/RUN_ID`가 없음 · 파일임 |
| 70 | 내부 오류 | 그 밖의 읽기 실패(권한 등). 시험으로는 확인 안 함 |

`-h`는 사용법을 표준오류에 보여 주고 0으로 끝난다.

## 매니페스트 형식

`sha256sum` 출력 그대로 한 줄에 한 항목:

```
<16진수 64자>  <경로>      # 공백 두 칸(sha256sum -t, Linux 기본)
<16진수 64자> *<경로>      # 바이너리 표시(sha256sum -b, Git Bash 기본)
<16진수 64자> <경로>       # 공백 한 칸도 받음
```

받아들이는 것:

- CRLF 줄끝, 맨 앞 UTF-8 BOM(PowerShell 5.1 `Out-File -Encoding utf8`이 붙임)
- 빈 줄, `#`로 시작하는 줄(건너뜀)
- `/`와 `\` 구분자(`/`로 바꿔 정리), `./` 접두, `a//b`(→ `a/b`), 대문자 16진수

65로 막는 것(표준오류에 `<매니페스트 경로>: N번째 줄: 이유` 한 줄. 인코딩 · 빈 매니페스트는 줄 번호 없이):

- 형식이 틀린 줄(해시 뒤 공백 없음 · 경로 없음 · 경로 앞뒤 공백 · 제어 문자)
- 16진수가 아니거나 64자가 아닌 해시
- 절대 경로(`/x` · `\x` · `\\server\share` · `C:\x` · `C:x`), `..` 마디가 있는 경로 — 실행 디렉터리 밖을 읽지 않게
- 같은 경로 두 번(정리한 뒤 비교: `a.txt`와 `./a.txt`, `sub/b`와 `sub\b`는 같은 경로)
- 항목이 하나도 없는 매니페스트(빈 파일, 주석 · 빈 줄뿐)
- UTF-16(BOM 있음, 또는 NUL 바이트) — Windows PowerShell 5.1의 `>`가 UTF-16으로 저장하므로 안내 문구에 PowerShell 5.1을 적음
- UTF-8이 아닌 바이트

RUN_ID는 `^[A-Za-z0-9._-]+$`이고 `.` · `..`은 안 된다(아니면 65).

## 예제 3개

`examples/` 아래 결과 트리와 기대 매니페스트:

- `results/run-001/` — `logs/train.txt` · `metrics.json` · `model.txt`. 그대로 둠.
- `results/run-002/` — 매니페스트를 만든 뒤 `model.txt`를 지움.
- `results/run-003/` — 매니페스트를 만든 뒤 `model.txt`의 마지막 가중치 `0.31`을 `0.00`으로 바꿈.
- `expected/run-00N.sha256` — 지우거나 바꾸기 전에 각 실행 디렉터리 안에서 Git Bash `sha256sum`으로 만듦(run-001은 `-b`로 ` *` 표시, run-002 · 003은 `-t`로 공백 두 칸).

예제 파일은 LF로 커밋했다(`.gitattributes`). `git add` 뒤 작업 폴더의 `examples/`를 지우고 `git checkout`으로 다시 꺼낸 파일로 아래를 실행했다.

실행 환경: 2026-12-04 · Windows · Git Bash · go1.27.4 windows/amd64. `go build`로 만든 `artifactcheck.exe`를 임시 폴더에 두고 PATH에 넣은 뒤 `artifactcheck/` 폴더에서 실행. 종료코드는 `echo "exit=$?"`로 찍음. 아래는 출력을 그대로 옮긴 것(표준오류는 세 경우 모두 비어 있었음).

### 1. run-001 — 모두 OK → 0

```
$ artifactcheck -root examples/results -run run-001 -expect examples/expected/run-001.sha256
OK logs/train.txt
OK metrics.json
OK model.txt
run run-001: 3 files · ok 3 · missing 0 · mismatch 0 · extra 0
exit=0
```

종료코드: **0**

### 2. run-002 — 파일 하나 빠짐 → 2

```
$ artifactcheck -root examples/results -run run-002 -expect examples/expected/run-002.sha256
OK logs/train.txt
OK metrics.json
MISSING model.txt
run run-002: 3 files · ok 2 · missing 1 · mismatch 0 · extra 0
exit=2
```

종료코드: **2**

### 3. run-003 — 파일 하나 내용 바뀜 → 3

```
$ artifactcheck -root examples/results -run run-003 -expect examples/expected/run-003.sha256
OK logs/train.txt
OK metrics.json
MISMATCH model.txt expected b6739a443c8f got 1c90a1bbdeae
run run-003: 3 files · ok 2 · missing 0 · mismatch 1 · extra 0
exit=3
```

종료코드: **3** (`got 1c90a1bbdeae`는 바뀐 `model.txt`를 `sha256sum`으로 따로 돌린 값의 앞 12자와 같음)

EXTRA가 종료코드를 바꾸지 않는 것은 예제가 아니라 시험 `TestExtraDoesNotChangeExitCode`(0 · 2 · 3 세 경우)로 확인한다.

## 시험

`go test -count=1 -v ./...` — 최상위 13개 · 하위 63개 모두 통과, `go vet` 경고 없음. 기록: `../기록/artifactcheck_test_20261204_233348.log`.
시험은 실행 파일을 띄우지 않고 `run(args, stdout, stderr) int`를 바로 부르며, 결과 트리는 `t.TempDir()`에 만든다.
Windows에서만 돌렸다(Linux · macOS 미실행).

## 한계

- 해시만 본다. 크기 · 수정 시각 · 권한 · 소유자는 보지 않는다.
- 매니페스트 자체의 진위(서명 · 변조 여부)는 확인하지 않는다. 결과 파일과 매니페스트가 함께 바뀌면 잡지 못한다.
- 큰 파일 속도는 재지 않았다. 흘려 읽기라 메모리는 파일 크기와 상관없지만, 파일을 하나씩 차례로 해시한다(병렬 없음). 시험에서 가장 큰 파일은 128 KiB.
- SHA-256만 지원한다.
- 항목을 해시할 때 심볼릭 링크를 따라간다(실행 디렉터리 밖을 가리키는 링크도 막지 않음). EXTRA를 찾을 때는 링크 안으로 들어가지 않는다.
- Windows에서는 매니페스트 경로와 실제 파일 이름의 대소문자가 다르면 같은 파일이 `OK Model.txt`와 `EXTRA model.txt`로 함께 나온다(12-04 직접 확인). 대소문자만 다른 중복도 막지 않는다.
- `\`를 구분자로 보므로 이름에 `\`가 든 파일(Linux에서는 가능)은 적을 수 없다. `sha256sum`의 이스케이프 형식(줄 앞 `\`)도 지원하지 않는다(65).
- 종료코드 70 경로는 시험으로 확인하지 않았다.

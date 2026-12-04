# [Claude 준비] PowerShell에서 Go 시험 + 채점. 사용자 몫을 쓰기 전에는 빨강이 정상이다.
$ErrorActionPreference = 'Stop'
$lab = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not (Get-Command go -ErrorAction SilentlyContinue)) {
    Write-Host 'Go 미설치 — 내려받기_필요목록.md 참고(설치는 사용자 허락 뒤)'
    exit 127
}
Push-Location (Join-Path $lab 'rolloutjudge')
try { go test -count=1 ./... } finally { Pop-Location }
$py = 'C:\Users\diego\AppData\Local\Programs\Python\Python312\python.exe'
if (-not (Test-Path $py)) { $py = 'python' }
& $py -X utf8 (Join-Path $lab 'tools\grade.py')

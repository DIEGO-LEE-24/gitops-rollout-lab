# gpu-wsl — P7 실제 GPU 1개를 붙인 단일 노드 Kubernetes

노트북의 실제 GPU(RTX 3060 Laptop 6GB)를 WSL2 안 k3s 단일 노드에 NVIDIA device plugin으로 붙여, 실제 장치로 다음을 확인한 실습입니다.
P6(`experiment-launch/`)의 GPU는 개수만 계산하는 가짜 확장 자원이었고, 이 실습은 그 빈칸(장치 등록 → 스케줄링 → CUDA 실행)을 채웁니다.

| 단계 | 스크립트 | 확인한 것 |
|---|---|---|
| g0 준비 | `scripts/g0_setup.sh` | NVIDIA Container Toolkit 1.20.2(공식 apt 저장소) · k3s v1.37.3+k3s1 바이너리(공식 sha256 대조) |
| g1 기동 | `scripts/g1_up.sh` | k3s 단일 노드(traefik · servicelb · metrics-server · local-storage · coredns 끔) Ready · `nvidia` RuntimeClass 자동 생성 |
| g2 등록 | `scripts/g2_plugin.sh` | device plugin v0.20.2(공식 정적 매니페스트 + `runtimeClassName: nvidia`) → 노드 capacity · allocatable `nvidia.com/gpu` 1 |
| g3 실행 | `scripts/g34_job_and_plugin_fail.sh` | GPU 1개 요청 Job → CUDA 벡터 합산 `Test PASSED` · 종료코드 0 |
| g4 장애 | 같은 스크립트 | device plugin만 정지 → allocatable 0 → 새 GPU 파드 Pending → plugin 복구 → 같은 파드가 배정 · 완료 |
| g5 공유 | `scripts/g5_timeslice.sh` | 슬롯 1에서 둘째 Job 대기 ↔ time-slicing 슬롯 2에서 두 Job 동시 실행 |

## 결과 (2026-12-07 05:16~05:22 KST · 1회 실행 · `기록/run_20261207_051635/`)

| 측정 | 값 | 기록 |
|---|---|---|
| 노드 Ready | 대기 시작 뒤 3초 · `nvidia` RuntimeClass 있음(첫 기동은 WSL 인스턴스가 내려가며 같이 멈춰, 기록은 다시 띄운 두 번째 기동 값) | `g1_up.txt` |
| GPU 등록 | capacity 1 · allocatable 1 · plugin 로그 `Detected platform: wsl` · apply → allocatable 1까지 36초(이미지 내려받기 포함) | `g2_plugin.txt` |
| CUDA 실행 | 원소 50,000개 벡터 합산 · `Test PASSED` · 종료코드 0 · GPU 요청 1 | `g34.txt` g3 |
| plugin 정지 → 할당 불가 | 정지 줄(20:20:16.842) → allocatable 0 관찰 줄(20:20:20.934) 4.1초 · capacity는 1 그대로 · 새 GPU 파드 `FailedScheduling: 1 Insufficient nvidia.com/gpu` (로그 괄호의 「정지 뒤 5.3s」는 같은 줄의 조회 명령 2번이 끝난 뒤 계산돼 늘어난 값 · 스크립트는 고침) | `g34.txt` g4 |
| plugin 복구 | 복구 5.4초 뒤 plugin Ready · 6.0초 뒤 allocatable 1 · 10.5초 뒤 대기하던 **같은 파드(UID 동일)** 완료 · `Test PASSED` | `g34.txt` g4 |
| 슬롯 1(기본) | 둘째 Job은 첫째가 도는 동안 Pending → 첫째 종료(20:21:35Z) 4초 뒤 시작 | `g5_timeslice.txt` |
| time-slicing 슬롯 2 | allocatable 2 · 두 Job이 20:22:05Z부터 동시에 실행 · 16회 모두 `Test PASSED` | `g5_timeslice.txt` |

## 한계

- GPU 1개 · 노드 1개 · 노트북(WSL2, VM 메모리 상한 2GB). 각 단계 1회 실행 값이고 통계가 아닙니다. 시각은 1초 · 0.5초 간격 조회 기준입니다.
- WSL2에서는 device plugin이 GPU를 장치 하나(`all`)로 보고합니다. 여러 GPU의 개별 배정 · 토폴로지는 다루지 않았습니다.
- 장애는 device plugin 프로세스 정지만 시험했습니다. 드라이버 · 장치 자체의 장애(Xid 등) · DCGM 경보 · GPU Feature Discovery 라벨은 다루지 않았습니다(노드 라벨 `nvidia.com/gpu.replicas`도 없음).
- time-slicing의 슬롯 2개는 GPU 메모리 격리나 처리량 두 배가 아니라, 같은 GPU를 시간으로 나눠 쓰도록 광고하는 설정입니다. 작업은 작은 CUDA 샘플입니다.

## 다시 돌리기 · 정리 (WSL2 Ubuntu · root)

```bash
REC=$PWD/기록/run_$(date +%Y%m%d_%H%M%S)
bash scripts/g0_setup.sh && bash scripts/g1_up.sh && bash scripts/g2_plugin.sh
bash scripts/g34_job_and_plugin_fail.sh && bash scripts/g5_timeslice.sh
systemctl stop gpu-lab-k3s     # 정리: rm -rf /opt/gpu-lab /var/lib/rancher /etc/rancher · apt purge nvidia-container-toolkit
```
WSL은 마지막 세션이 끝나면 인스턴스를 내리므로, 실행 동안 다른 세션(`wsl -- sleep 3600`)을 열어 두었습니다.

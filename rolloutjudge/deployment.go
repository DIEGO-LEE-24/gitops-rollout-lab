// [Claude 준비] `kubectl get deployment NAME -o json` 출력에서 판정에 필요한 칸만 담는 자료형.
// 표준 라이브러리만 쓴다(client-go 없음 · 클러스터 없이 저장한 JSON으로 실행).
//
// 주의: kubectl은 값이 0인 status 칸(readyReplicas 등)을 출력에서 아예 뺀다.
// 빠진 칸은 Go의 0으로 읽히므로 따로 처리할 필요는 없지만, spec.replicas는 포인터라 nil일 수 있다.
package main

// Deployment는 apps/v1 Deployment의 일부다.
type Deployment struct {
	APIVersion string           `json:"apiVersion"`
	Kind       string           `json:"kind"`
	Metadata   ObjectMeta       `json:"metadata"`
	Spec       DeploymentSpec   `json:"spec"`
	Status     DeploymentStatus `json:"status"`
}

type ObjectMeta struct {
	Name       string `json:"name"`
	Namespace  string `json:"namespace"`
	Generation int64  `json:"generation"`
}

type DeploymentSpec struct {
	// Replicas가 nil이면 Kubernetes 기본값은 1이다.
	Replicas *int32 `json:"replicas"`
	Paused   bool   `json:"paused"`
}

type DeploymentStatus struct {
	ObservedGeneration  int64       `json:"observedGeneration"`
	Replicas            int32       `json:"replicas"`
	UpdatedReplicas     int32       `json:"updatedReplicas"`
	ReadyReplicas       int32       `json:"readyReplicas"`
	AvailableReplicas   int32       `json:"availableReplicas"`
	UnavailableReplicas int32       `json:"unavailableReplicas"`
	Conditions          []Condition `json:"conditions"`
}

type Condition struct {
	Type    string `json:"type"`   // 예: "Available", "Progressing"
	Status  string `json:"status"` // "True" · "False" · "Unknown"
	Reason  string `json:"reason"` // 예: "NewReplicaSetAvailable", "ProgressDeadlineExceeded"
	Message string `json:"message"`
}

// State는 판정 결과다. 종료코드는 main.go가 정한다(READY 0 · PROGRESSING 2 · FAILED 3).
type State string

const (
	Ready       State = "READY"
	Progressing State = "PROGRESSING"
	Failed      State = "FAILED"
)

// Verdict는 판정과 그 이유다. Reason은 사람이 읽을 한 줄(빈 문자열이면 시험 실패).
type Verdict struct {
	State  State
	Reason string
}

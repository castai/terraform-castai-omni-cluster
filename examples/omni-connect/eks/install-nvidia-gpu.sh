#!/usr/bin/env bash
# Install NVIDIA GPU Operator (MIG on Omni edges) + standalone DRA driver.
# Cast AI DRA docs: https://docs.cast.ai/docs/dra
# GPU Operator + DRA: device plugin off; DRA via separate helm chart (not GPUCluster).
# Prereqs: Kubernetes >= 1.34, kubectl + helm.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GPU_OPERATOR_NS=gpu-operator
DRA_NS=nvidia
GPU_OPERATOR_VERSION="${GPU_OPERATOR_VERSION:-v26.3.3}"

echo "==> Checking Kubernetes version (need >= 1.34)"
server_ver="$(kubectl version -o json | python3 -c 'import json,sys; print(json.load(sys.stdin)["serverVersion"]["gitVersion"])')"
echo "    server: ${server_ver}"

if kubectl get gpucluster -A --ignore-not-found 2>/dev/null | grep -qi .; then
  echo "WARN: GPUCluster found. Switching to ClusterPolicy + standalone DRA."
  echo "      Deleting GPUCluster so it does not conflict with ClusterPolicy..."
  kubectl delete gpucluster --all --ignore-not-found --wait=true
fi

if kubectl get ds -A -o name 2>/dev/null | grep -qi 'nvidia-device-plugin\|nvidia-device-plugin-daemonset'; then
  echo "WARN: NVIDIA device plugin DaemonSet found."
  echo "      GPU Operator installs with devicePlugin.enabled=false for DRA."
  echo "      Exclude nodes with nvidia.com/gpu.dra=true from any remaining plugin."
  echo "      See https://docs.cast.ai/docs/dra#updating-existing-nvidia-device-plugin"
fi

echo "==> Adding NVIDIA Helm repo"
helm repo add nvidia https://helm.ngc.nvidia.com/nvidia >/dev/null
helm repo update nvidia >/dev/null

echo "==> Applying GPU Operator CRDs (${GPU_OPERATOR_VERSION}); helm upgrade does not update CRDs"
helm show crds nvidia/gpu-operator --version "${GPU_OPERATOR_VERSION}" | kubectl apply --server-side --force-conflicts -f -

echo "==> Applying mig-manager GPU clients (host services stopped during MIG reconfig)"
kubectl create namespace "${GPU_OPERATOR_NS}" --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -n "${GPU_OPERATOR_NS}" -f - <<'EOF'
apiVersion: v1
kind: ConfigMap
metadata:
  name: mig-gpu-clients
data:
  clients.yaml: |
    version: v1
    systemd-services:
      - nvidia-mps.service
      - nvsm.service
      - nvsm-mqtt.service
      - nvsm-core.service
      - nvsm-api-gateway.service
      - nvsm-notifier.service
      - nv_peer_mem.service
      - nvidia-dcgm.service
      - dcgm.service
      - dcgm-exporter.service
EOF

echo "==> Installing/upgrading GPU Operator (${GPU_OPERATOR_VERSION}) for MIG (no managed DRA)"
helm upgrade -i gpu-operator nvidia/gpu-operator \
  --version "${GPU_OPERATOR_VERSION}" \
  --namespace "${GPU_OPERATOR_NS}" \
  --create-namespace \
  -f "${ROOT}/gpu-operator-values.yaml" \
  --wait \
  --timeout 15m

echo "==> Ensuring DRA namespace ${DRA_NS}"
kubectl create namespace "${DRA_NS}" --dry-run=client -o yaml | kubectl apply -f -

echo "==> Applying ResourceQuota for system PriorityClasses"
kubectl apply -n "${DRA_NS}" -f - <<'EOF'
apiVersion: v1
kind: ResourceQuota
metadata:
  name: nvidia
spec:
  hard:
    pods: "100"
  scopeSelector:
    matchExpressions:
      - operator: In
        scopeName: PriorityClass
        values:
          - system-node-critical
          - system-cluster-critical
EOF

echo "==> Installing/upgrading standalone nvidia-dra-driver-gpu"
helm upgrade -i nvidia-dra-driver-gpu \
  oci://registry.k8s.io/dra-driver-nvidia/charts/dra-driver-nvidia-gpu \
  --namespace "${DRA_NS}" \
  -f "${ROOT}/dra-nvidia-values.yaml" \
  --wait \
  --timeout 10m

echo "==> Applying DeviceClasses (nvidia-gpu-generic)"
kubectl apply -f "${ROOT}/dra-deviceclasses.yaml"

echo "==> Status"
kubectl get pods -n "${GPU_OPERATOR_NS}" -o wide || true
kubectl get pods -n "${DRA_NS}" -o wide || true
kubectl get DeviceClasses
kubectl get ds -n "${DRA_NS}" || true

cat <<'EOF'

Done. Next:
  1. Confirm DRA controller is Running: kubectl get pods -n nvidia
  2. kubectl apply -f draworkload.yaml
  3. kubectl -n gpu-test1-dra get pods -w
  4. For edge DRA: set omni.cast.ai/edge-location-id in draworkload-edge.yaml, then apply it

Notes:
  - Standalone DRA controller runs without GPU nodes so Cast AI can detect DRA.
  - DRA kubelet plugin targets nvidia.com/gpu.dra=true (+ Omni edge tolerations).
  - GPU Operator DaemonSets are scoped to Omni edge nodes (MIG); device plugin is off.
  - Do not use GPUCluster / Operator-managed DRA with this example.
EOF

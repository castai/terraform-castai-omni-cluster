#!/usr/bin/env bash
# Install standalone NVIDIA DRA driver (no GPU Operator).
# Cast AI DRA docs: https://docs.cast.ai/docs/dra
# Prereqs: Kubernetes >= 1.34, kubectl + helm.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DRA_NS=nvidia

echo "==> Checking Kubernetes version (need >= 1.34)"
server_ver="$(kubectl version -o json | python3 -c 'import json,sys; print(json.load(sys.stdin)["serverVersion"]["gitVersion"])')"
echo "    server: ${server_ver}"

if kubectl get gpucluster -A --ignore-not-found 2>/dev/null | grep -qi .; then
  echo "WARN: GPUCluster found. This example uses standalone DRA only."
  echo "      Delete GPUCluster if it conflicts with standalone DRA."
fi

if kubectl get ds -A -o name 2>/dev/null | grep -qi 'nvidia-device-plugin\|nvidia-device-plugin-daemonset'; then
  echo "WARN: NVIDIA device plugin DaemonSet found."
  echo "      Exclude nodes with nvidia.com/gpu.dra=true from any remaining plugin."
  echo "      See https://docs.cast.ai/docs/dra#updating-existing-nvidia-device-plugin"
fi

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
kubectl get pods -n "${DRA_NS}" -o wide || true
kubectl get DeviceClasses
kubectl get ds -n "${DRA_NS}" || true

cat <<'EOF'

Done. Next:
  1. Confirm the DRA controller is Running: kubectl get pods -n nvidia
  2. Confirm DeviceClasses exist: kubectl get DeviceClasses
  3. Optional main-region workload: kubectl apply -f assets/draworkload-main-region.yaml
  4. Optional US-edge workload: fill edge_location_id, then apply assets/draworkload-us-edge.yaml

Notes:
  - Standalone DRA controller runs without GPU nodes so Cast AI can detect DRA.
  - DRA kubelet plugin targets nvidia.com/gpu.dra=true (+ Omni edge tolerations).
  - kubeletPlugin.affinity is cleared so edge nodes still get the plugin.
  - Do not use GPUCluster / Operator-managed DRA with this example.
EOF

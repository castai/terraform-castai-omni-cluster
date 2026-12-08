#!/usr/bin/env bash
# Install NVIDIA DRA driver + DeviceClasses for in-region and native Omni edge DRA/MIG.
# Cast AI docs: https://docs.cast.ai/docs/dra
# Prereqs: Kubernetes >= 1.34, Cast AI agent chart >= 0.132.0, kubectl + helm.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
NS=nvidia

echo "==> Checking Kubernetes version (need >= 1.34)"
server_ver="$(kubectl version -o json | python3 -c 'import json,sys; print(json.load(sys.stdin)["serverVersion"]["gitVersion"])')"
echo "    server: ${server_ver}"

if kubectl get ds -A -o name 2>/dev/null | grep -qi 'nvidia-device-plugin\|nvidia-device-plugin-daemonset'; then
  echo "WARN: NVIDIA device plugin DaemonSet found."
  echo "      Update it to exclude nodes with nvidia.com/gpu.dra=true before GPU nodes join."
  echo "      See https://docs.cast.ai/docs/dra#updating-existing-nvidia-device-plugin"
fi

echo "==> Ensuring namespace ${NS}"
kubectl create namespace "${NS}" --dry-run=client -o yaml | kubectl apply -f -

echo "==> Applying ResourceQuota for system PriorityClasses"
kubectl apply -n "${NS}" -f - <<'EOF'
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

echo "==> Installing/upgrading nvidia-dra-driver-gpu"
helm upgrade -i nvidia-dra-driver-gpu \
  oci://registry.k8s.io/dra-driver-nvidia/charts/dra-driver-nvidia-gpu \
  --namespace "${NS}" \
  -f "${ROOT}/dra-nvidia-values.yaml" \
  --wait \
  --timeout 10m

echo "==> Applying DeviceClasses (nvidia-gpu-generic, mig.nvidia.com)"
kubectl apply -f "${ROOT}/dra-deviceclasses.yaml"

echo "==> Status"
kubectl get DeviceClasses
kubectl get pods -n "${NS}" -o wide

cat <<'EOF'

Done. Next:
  1. terraform apply   # creates dra-gpu node config + dra-in-region / dra-edge templates
  2. kubectl apply -f draworkload.yaml
  3. kubectl -n gpu-test1-dra get pods,resourceclaims -w
  4. For edge DRA: set omni.cast.ai/edge-location-id in draworkload-edge.yaml, then apply it

Notes:
  - Kubelet plugin tolerates omni.cast.ai/edge and virtual-node.omni.cast.ai/not-allowed
    so it can run on native Omni edges in virtual-node mode.
  - Claim matches MIG 1g.16gb/1g.24gb OR whole A10G/L4.
  - Template families: g5, g6, p4d, p5, p5e, p5en on Bottlerocket.
EOF

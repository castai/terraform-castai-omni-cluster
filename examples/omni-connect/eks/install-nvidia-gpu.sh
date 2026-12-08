#!/usr/bin/env bash
# Install NVIDIA GPU Operator with managed DRA (GPUCluster) on the main EKS
# cluster for in-region and native Omni edge (virtual-node) DRA.
# Cast AI DRA docs: https://docs.cast.ai/docs/dra
# GPU Operator DRA: https://docs.nvidia.com/datacenter/cloud-native/gpu-operator/latest/dra-intro-install.html#install
# Prereqs: Kubernetes >= 1.34.2, kubectl + helm.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
GPU_OPERATOR_NS=gpu-operator
GPU_OPERATOR_VERSION="${GPU_OPERATOR_VERSION:-v26.7.3}"

echo "==> Checking Kubernetes version (need >= 1.34.2)"
server_ver="$(kubectl version -o json | python3 -c 'import json,sys; print(json.load(sys.stdin)["serverVersion"]["gitVersion"])')"
echo "    server: ${server_ver}"

if kubectl get clusterpolicy -A --ignore-not-found 2>/dev/null | grep -qi .; then
  echo "ERROR: A ClusterPolicy exists. GPUCluster (managed DRA) cannot coexist with it."
  echo "       Use a fresh cluster or remove ClusterPolicy before continuing."
  echo "       See https://docs.nvidia.com/datacenter/cloud-native/gpu-operator/latest/dra-intro-install.html"
  exit 1
fi

if kubectl get ds -A -o name 2>/dev/null | grep -qi 'nvidia-device-plugin\|nvidia-device-plugin-daemonset'; then
  echo "WARN: NVIDIA device plugin DaemonSet found."
  echo "      GPUCluster replaces the device plugin for GPU allocation."
  echo "      Update any existing plugin to exclude nvidia.com/gpu.dra=true nodes."
  echo "      See https://docs.cast.ai/docs/dra#updating-existing-nvidia-device-plugin"
fi

if helm status nvidia-dra-driver-gpu -n nvidia >/dev/null 2>&1; then
  echo "WARN: standalone nvidia-dra-driver-gpu release found in namespace nvidia."
  echo "      Managed GPUCluster workflow must not use a separate DRA Helm release."
  echo "      Uninstall it before relying on Operator-managed DRA."
fi

echo "==> Adding NVIDIA Helm repo"
helm repo add nvidia https://helm.ngc.nvidia.com/nvidia >/dev/null
helm repo update nvidia >/dev/null

echo "==> Installing/upgrading GPU Operator (${GPU_OPERATOR_VERSION}) with GPUCluster DRA"
# Operator-managed driver path from NVIDIA docs:
#   clusterPolicy.deployCR=false gpuCluster.deployCR=true driver.nvidiaDriverCRD.enabled=true
helm upgrade -i gpu-operator nvidia/gpu-operator \
  --version "${GPU_OPERATOR_VERSION}" \
  --namespace "${GPU_OPERATOR_NS}" \
  --create-namespace \
  -f "${ROOT}/gpu-operator-values.yaml" \
  --wait \
  --timeout 15m

echo "==> Applying workload DeviceClass alias (nvidia-gpu-generic)"
# Operator creates gpu.nvidia.com / mig.nvidia.com; keep the Cast AI sample alias.
kubectl apply -f "${ROOT}/dra-deviceclasses.yaml"

echo "==> Status"
kubectl get gpucluster gpu-cluster -o wide || true
kubectl get pods -n "${GPU_OPERATOR_NS}" -o wide || true
kubectl get DeviceClasses

cat <<'EOF'

Done. Next:
  1. terraform apply   # creates dra-gpu node config + dra-in-region / dra-edge templates
  2. kubectl apply -f draworkload.yaml
  3. kubectl -n gpu-test1-dra get pods,resourceclaims -w
  4. For edge DRA: set omni.cast.ai/edge-location-id in draworkload-edge.yaml, then apply it

Notes:
  - GPU Operator manages DRA via GPUCluster (no separate dra-driver Helm release).
  - DRA operands run in the gpu-operator namespace; daemonsets.tolerations cover
    Cast AI GPU / Omni edge taints.
  - No edge-location GPU addons are required for NATIVE.
  - Claim matches MIG 1g.16gb/1g.24gb OR whole A10G/L4.
  - Template families: g5, g6, p4d, p5, p5e, p5en on Bottlerocket.
EOF

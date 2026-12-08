#!/bin/bash
# Boot-time MIG layout for AWS RTX PRO GPUs (g7 / g7e).
# Applied via edge configuration user_data — no GPU Operator / mig-manager.
set -euo pipefail

command -v nvidia-smi >/dev/null 2>&1 || {
  echo "nvidia-smi not found; skipping MIG setup"
  exit 0
}

# Edge AMIs may run nvidia-mps, which holds the GPU (ERROR_IN_USE).
command -v systemctl >/dev/null 2>&1 \
  && systemctl is-active --quiet nvidia-mps \
  && systemctl stop nvidia-mps || true

nvidia-smi -mig 1

GPU_NAME="$(nvidia-smi --query-gpu=name --format=csv,noheader | head -1)"
case "${GPU_NAME}" in
  *"RTX PRO 6000"*|*"RTX 6000"*)
    # g7e — RTX PRO 6000 Blackwell (96 GB): up to 4x 1g.24gb
    MIG_PARTITIONS="1g.24gb,1g.24gb,1g.24gb,1g.24gb"
    ;;
  *"RTX PRO 4500"*|*"RTX 4500"*)
    # g7 — RTX PRO 4500 Blackwell (32 GB): up to 2x 1g.16gb
    MIG_PARTITIONS="1g.16gb,1g.16gb"
    ;;
  *)
    echo "Unsupported GPU for this example MIG layout: ${GPU_NAME}"
    echo "Expected RTX PRO 4500 (g7) or RTX PRO 6000 (g7e)."
    exit 1
    ;;
esac

echo "Configuring MIG on ${GPU_NAME}: ${MIG_PARTITIONS}"

GPU_COUNT="$(nvidia-smi -L | wc -l | tr -d ' ')"
for i in $(seq 0 $((GPU_COUNT - 1))); do
  nvidia-smi mig -i "${i}" -cgi "${MIG_PARTITIONS}" -C
done

nvidia-smi -L

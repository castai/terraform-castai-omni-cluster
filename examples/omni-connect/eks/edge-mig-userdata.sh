#!/bin/bash
# Boot-time MIG layout for AWS RTX PRO GPUs (g7 / g7e).
# Applied via edge configuration user_data - no GPU Operator / mig-manager.
#
# scripts-user can run before the NVIDIA driver is fully ready; nvidia-smi -mig 1
# then fails with exit 9 (GPU in use / not ready). Wait and retry.
set -euo pipefail

log() { echo "[edge-mig] $*"; }

stop_gpu_holders() {
  command -v systemctl >/dev/null 2>&1 || return 0
  # Edge AMIs may run nvidia-mps, which holds the GPU (ERROR_IN_USE).
  systemctl stop nvidia-mps 2>/dev/null || true
  systemctl stop nvidia-persistenced 2>/dev/null || true
}

wait_for_nvidia() {
  local i
  for i in $(seq 1 60); do
    if command -v nvidia-smi >/dev/null 2>&1 && nvidia-smi -L >/dev/null 2>&1; then
      return 0
    fi
    log "waiting for nvidia-smi (${i}/60)"
    sleep 5
  done
  log "nvidia-smi not ready; skipping MIG setup"
  exit 0
}

enable_mig_mode() {
  local i
  for i in $(seq 1 36); do
    stop_gpu_holders
    if nvidia-smi -mig 1; then
      return 0
    fi
    log "nvidia-smi -mig 1 failed (attempt ${i}/36); retrying in 5s"
    sleep 5
  done
  log "failed to enable MIG mode after retries"
  exit 1
}

create_mig_partitions() {
  local gpu_index="$1"
  local partitions="$2"
  local i
  for i in $(seq 1 12); do
    stop_gpu_holders
    if nvidia-smi mig -i "${gpu_index}" -cgi "${partitions}" -C; then
      return 0
    fi
    log "MIG create on GPU ${gpu_index} failed (attempt ${i}/12); retrying in 5s"
    sleep 5
  done
  log "failed to create MIG partitions on GPU ${gpu_index}"
  exit 1
}

wait_for_nvidia
stop_gpu_holders
enable_mig_mode

GPU_NAME="$(nvidia-smi --query-gpu=name --format=csv,noheader | head -1)"
case "${GPU_NAME}" in
  *"RTX PRO 6000"*|*"RTX 6000"*)
    # g7e - RTX PRO 6000 Blackwell (96 GB): up to 4x 1g.24gb
    MIG_PARTITIONS="1g.24gb,1g.24gb,1g.24gb,1g.24gb"
    ;;
  *"RTX PRO 4500"*|*"RTX 4500"*)
    # g7 - RTX PRO 4500 Blackwell (32 GB): up to 2x 1g.16gb
    MIG_PARTITIONS="1g.16gb,1g.16gb"
    ;;
  *)
    log "Unsupported GPU for this example MIG layout: ${GPU_NAME}"
    log "Expected RTX PRO 4500 (g7) or RTX PRO 6000 (g7e)."
    exit 1
    ;;
esac

log "Configuring MIG on ${GPU_NAME}: ${MIG_PARTITIONS}"

GPU_COUNT="$(nvidia-smi -L | wc -l | tr -d ' ')"
for i in $(seq 0 $((GPU_COUNT - 1))); do
  create_mig_partitions "${i}" "${MIG_PARTITIONS}"
done

nvidia-smi -L
log "MIG setup complete"

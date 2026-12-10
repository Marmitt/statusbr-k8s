#!/usr/bin/env bash
# Creates the local image registry (if missing), then the k3d cluster.
# The registry lives outside the cluster, so `k3d cluster delete` keeps the
# images: step 5 deletes and recreates the cluster often.
set -euo pipefail
cd "$(dirname "$0")/.."

# k3d names the container k3d-statusbr-registry.
if ! docker inspect k3d-statusbr-registry >/dev/null 2>&1; then
  # 127.0.0.1 only: the registry has no password, so it must never listen
  # on the network. Port 5001 because macOS uses 5000 for AirPlay.
  k3d registry create statusbr-registry --port 127.0.0.1:5001
fi

if k3d cluster get statusbr >/dev/null 2>&1; then
  echo "Cluster statusbr already exists."
else
  k3d cluster create --config cluster/k3d.yaml
fi

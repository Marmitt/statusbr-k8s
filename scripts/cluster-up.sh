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
  exit 0
fi

# A cluster delete leaves the network behind, because the registry is still
# attached to it. k3d then reuses that network as it is and quietly ignores
# the fixed address range in k3d.yaml (seen on 11 Dec), so the server node
# gets no fixed IP. With no cluster, only the registry uses the network:
# detach it and remove the network, and k3d creates a new one with the range
# and reattaches the registry.
if docker network inspect k3d-statusbr >/dev/null 2>&1; then
  docker network disconnect k3d-statusbr k3d-statusbr-registry 2>/dev/null || true
  docker network rm k3d-statusbr >/dev/null
fi

k3d cluster create --config cluster/k3d.yaml

# Check the server node really got its fixed IP.
pinned=$(docker inspect -f '{{with index .NetworkSettings.Networks "k3d-statusbr"}}{{if .IPAMConfig}}{{.IPAMConfig.IPv4Address}}{{end}}{{end}}' k3d-statusbr-server-0)
if [ -z "$pinned" ]; then
  echo "WARNING: the server node has no fixed IP; see the subnet comment in cluster/k3d.yaml." >&2
  exit 1
fi
echo "Server node fixed at $pinned."

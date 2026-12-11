#!/usr/bin/env bash
# Checks the monitoring setup before it is pushed. Uses promtool, which
# ships inside the Prometheus image, so there is nothing else to install.
#   1. prometheus.yml is valid (and the rule file it names)
#   2. the alert rules pass their unit tests (apps/monitoring/tests)
#   3. both kustomizations build
# The container gets no network: it only reads these files.
set -euo pipefail
cd "$(dirname "$0")/.."

# The same Prometheus version (and digest) the cluster runs.
image=$(grep -o 'quay.io/prometheus/prometheus:[^[:space:]]*' apps/monitoring/prometheus.yaml)

promtool() {
  docker run --rm --network none \
    -v "$PWD/apps/monitoring/files:/etc/prometheus:ro" \
    -v "$PWD/apps/monitoring:/work:ro" \
    --entrypoint promtool "$image" "$@"
}

echo "== promtool check config"
promtool check config /etc/prometheus/prometheus.yml
echo "== promtool test rules"
promtool test rules /work/tests/alerts.test.yml
echo "== kustomize build"
for dir in apps/statusbr apps/monitoring bootstrap/monitoring; do
  kubectl kustomize "$dir" >/dev/null && echo "  $dir OK"
done

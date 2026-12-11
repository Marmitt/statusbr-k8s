#!/usr/bin/env bash
# Builds StatusBR's two images from ../govwatch and pushes them to the local
# registry.
#
# The build input is `git archive` of the current commit, not the folder:
# Docker gets exactly the committed code and nothing else (no .env, no
# Terraform state, no local leftovers). So the tag, the commit id, always
# means exactly one version of the code. Never "latest".
set -euo pipefail
# StatusBR's source: ../govwatch next to this repo, or wherever GOVWATCH_DIR
# points (for example while the two folders live in different places).
SRC="$(cd "${GOVWATCH_DIR:-$(dirname "$0")/../../govwatch}" && pwd)"
REGISTRY=localhost:5001

if [ -n "$(git -C "$SRC" status --porcelain)" ]; then
  echo "govwatch has uncommitted changes. They would not be in the image;" >&2
  echo "commit them first so the image matches what you are testing." >&2
  exit 1
fi
TAG="$(git -C "$SRC" rev-parse --short HEAD)"

git -C "$SRC" archive HEAD | docker build -t "$REGISTRY/statusbr-app:$TAG" -
git -C "$SRC" archive HEAD:db | docker build -t "$REGISTRY/statusbr-db:$TAG" -

docker push "$REGISTRY/statusbr-app:$TAG"
docker push "$REGISTRY/statusbr-db:$TAG"

echo
echo "Pushed tag $TAG. To deploy it, set newTag in apps/statusbr/kustomization.yaml."

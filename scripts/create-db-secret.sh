#!/usr/bin/env bash
# Creates the three database passwords as a Kubernetes Secret, directly in
# the cluster. They are random, never printed and never written to a file,
# so they cannot reach git or iCloud.
set -euo pipefail
NS=statusbr
NAME=statusbr-db

if ! kubectl get namespace "$NS" >/dev/null 2>&1; then
  echo "Namespace $NS does not exist yet: apply the manifests first." >&2
  exit 1
fi

if kubectl -n "$NS" get secret "$NAME" >/dev/null 2>&1; then
  # Postgres reads these only when the database is first created. Replacing
  # the Secret later would not change the real passwords; it would lock the
  # apps out. Rotating needs ALTER ROLE in the database as well.
  echo "Secret $NAME already exists; leaving it alone."
  exit 0
fi

pw() { openssl rand -hex 24; }

# Built with echo (a shell builtin) and sent through a pipe: the passwords
# never appear in a command line, which other programs could see with ps.
# "create", not "apply": apply would keep a plain-text copy of the Secret
# in an annotation on the object.
{
  echo "apiVersion: v1"
  echo "kind: Secret"
  echo "metadata:"
  echo "  name: $NAME"
  echo "type: Opaque"
  echo "stringData:"
  echo "  POSTGRES_PASSWORD: $(pw)"
  echo "  CHECKER_PASSWORD: $(pw)"
  echo "  WEB_PASSWORD: $(pw)"
} | kubectl -n "$NS" create -f - >/dev/null

echo "Secret $NAME created in namespace $NS."

#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RENDERED="$(mktemp)"
trap 'rm -f "$RENDERED"' EXIT

command -v kubectl >/dev/null || { printf 'Missing prerequisite: kubectl\n' >&2; exit 1; }
kubectl kustomize "$SCRIPT_DIR/gitops/image-automation" > "$RENDERED"

for name in inspector-api notes-api worker ui-gateway; do
  expected=1
  if [[ "$name" == worker ]]; then
    expected=2
  fi
  actual="$(awk -v image="docker.io/kasunsjc/kubeplay-${name}:0.1.1" \
    '$1 == "image:" && $2 == image { count++ } END { print count + 0 }' "$RENDERED")"
  if [[ "$actual" != "$expected" ]]; then
    printf 'Expected %s rendered %s images, found %s.\n' "$expected" "$name" "$actual" >&2
    exit 1
  fi
done
printf 'PASS: all four Docker Hub images are mapped, including the worker CronJob\n'

if ! grep -Fq 'storage: 1Gi' "$RENDERED" || ! grep -Fq 'storageClassName: managed-csi' "$RENDERED"; then
  printf 'The AKS storage override must preserve the Redis PVC storage request.\n' >&2
  exit 1
fi
printf 'PASS: Redis retains its storage request while using the AKS CSI storage class\n'

if grep -Eq '^kind: Ingress$|^  namespace: kubeplay$|ghcr.io/stefanprodan/podinfo' "$RENDERED"; then
  printf 'The image lesson must not retain the upstream Ingress, namespace, or Podinfo image.\n' >&2
  exit 1
fi
printf 'PASS: upstream namespace and Ingress are removed without retaining Podinfo\n'

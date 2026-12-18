#!/usr/bin/env bash
set -euo pipefail

DEMO_NAMESPACE=default
ATTACHMENT_NAME=afc-demo-attachment

if ! command -v kubectl >/dev/null 2>&1; then
  echo "kubectl is required but was not found in PATH." >&2
  exit 1
fi

kubectl delete "securitypolicyattachment/$ATTACHMENT_NAME" \
  --namespace "$DEMO_NAMESPACE" \
  --ignore-not-found
if kubectl get "securitypolicyattachment/$ATTACHMENT_NAME" \
  --namespace "$DEMO_NAMESPACE" >/dev/null 2>&1; then
  kubectl wait \
    --for=delete "securitypolicyattachment/$ATTACHMENT_NAME" \
    --namespace "$DEMO_NAMESPACE" \
    --timeout=30m
fi

kubectl delete securitypolicy/afc-demo-policy \
  --namespace "$DEMO_NAMESPACE" \
  --ignore-not-found
kubectl delete pod/developer-pod \
  --namespace "$DEMO_NAMESPACE" \
  --ignore-not-found

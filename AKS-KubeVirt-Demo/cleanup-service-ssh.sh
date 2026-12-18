#!/usr/bin/env bash
set -euo pipefail

namespace=kubevirt-service-ssh
context=$(kubectl config current-context)
echo "Context: $context"
echo "This deletes ALL resources in namespace $namespace, including the VM and its SSH Service."
read -r -p "Type $namespace to confirm: " answer
if [[ "$answer" != "$namespace" ]]; then
  echo "Cleanup cancelled." >&2
  exit 1
fi

kubectl -n "$namespace" delete service fedora-ssh --ignore-not-found --wait=true --timeout=5m
kubectl delete namespace "$namespace" --ignore-not-found --wait=true --timeout=10m
echo "Demo namespace deleted. Check the AKS-managed public IP was released; the existing cluster is unchanged."

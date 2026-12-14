#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
manifests="$root/kubernetes-manifests"
namespace=kubevirt-service-ssh

if [[ $# -ne 2 ]]; then
  echo "Usage: bash deploy-service-ssh.sh <ed25519-public-key.pub> <your-public-ipv4/32>" >&2
  exit 1
fi

for command in kubectl jq ssh-keygen; do
  if ! command -v "$command" >/dev/null 2>&1; then
    echo "Missing required command: $command" >&2
    exit 1
  fi
done

key_file="$1"
source_cidr="$2"
if [[ "$key_file" != *.pub || ! -f "$key_file" ]]; then
  echo "Supply an existing .pub file, never a private key." >&2
  exit 1
fi
public_key=$(awk 'NF {print $1 " " $2}' "$key_file")
if [[ ! "$public_key" =~ ^ssh-ed25519\ [A-Za-z0-9+/]+={0,2}$ ]] ||
   ! ssh-keygen -lf "$key_file" >/dev/null 2>&1; then
  echo "Expected exactly one valid Ed25519 public key." >&2
  exit 1
fi

if [[ ! "$source_cidr" =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}/32$ ]]; then
  echo "Supply your public IPv4 address with /32; wider networks are not accepted." >&2
  exit 1
fi
IFS=. read -r -a octets <<<"${source_cidr%/32}"
for octet in "${octets[@]}"; do
  if ((10#$octet > 255)) || [[ "$octet" != "$((10#$octet))" ]]; then
    echo "Invalid IPv4 address: $source_cidr" >&2
    exit 1
  fi
done

context=$(kubectl config current-context)
echo "Deploying to context: $context, namespace: $namespace"
kubectl get crd virtualmachines.kubevirt.io >/dev/null
kubectl apply -f "$manifests/06-ssh-namespace.yml"

user_data=$(sed "s|__SSH_PUBLIC_KEY__|$public_key|" "$root/ssh-cloud-init.yaml")
jq -n --arg namespace "$namespace" --arg userdata "$user_data" \
  '{apiVersion:"v1", kind:"Secret",
    metadata:{name:"fedora-ssh-cloud-init", namespace:$namespace},
    type:"Opaque", stringData:{userdata:$userdata}}' |
  kubectl apply -f -

kubectl apply -f "$manifests/07-ssh-vm.yml"
kubectl -n "$namespace" wait vm/fedora-ssh --for=condition=Ready --timeout=10m

kubectl create --dry-run=client -f "$manifests/08-ssh-service.yml" -o json |
  jq --arg cidr "$source_cidr" '.spec.loadBalancerSourceRanges = [$cidr]' |
  kubectl apply -f -

kubectl -n "$namespace" wait service/fedora-ssh \
  --for=jsonpath='{.status.loadBalancer.ingress[0].ip}' --timeout=5m
external_ip=$(kubectl -n "$namespace" get service fedora-ssh \
  -o jsonpath='{.status.loadBalancer.ingress[0].ip}')
if [[ -z "$external_ip" ]]; then
  echo "Service has no public IP; inspect service events before retrying." >&2
  exit 1
fi
echo "SSH endpoint: fedora@$external_ip (TCP 22), allowed source: $source_cidr"
echo "VM Ready does not imply cloud-init has finished. Follow service-ssh.md to verify the guest and host key before external SSH."
echo "Re-running updates cloud-init for the NEXT VM instance; it does not rotate a running guest's key."

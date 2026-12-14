#!/usr/bin/env bash
set -euo pipefail

release="v1.10.0"
base_url="https://github.com/kubevirt/kubevirt/releases/download/${release}"

for command in kubectl jq; do
  if ! command -v "$command" >/dev/null 2>&1; then
    echo "Missing required command: $command" >&2
    exit 1
  fi
done

kubectl apply --server-side -f "${base_url}/kubevirt-operator.yaml"
# AKS does not expose control-plane nodes; a merge patch also works on reruns.
kubectl -n kubevirt patch deployment virt-operator --type=merge \
  -p='{"spec":{"template":{"spec":{"affinity":{"nodeAffinity":{"requiredDuringSchedulingIgnoredDuringExecution":null}}}}}}'
kubectl -n kubevirt rollout status deployment/virt-operator --timeout=10m
kubectl wait --for=condition=Established crd/kubevirts.kubevirt.io --timeout=5m

kubectl apply --server-side -f - <<'EOF'
apiVersion: kubevirt.io/v1
kind: KubeVirt
metadata:
  name: kubevirt
  namespace: kubevirt
spec:
  infra:
    nodePlacement: {}
EOF

kubectl -n kubevirt wait kubevirt kubevirt --for=condition=Available --timeout=15m
kubectl -n kubevirt rollout status daemonset/virt-handler --timeout=10m

nodes=$(kubectl get nodes -o json)
if ! jq -e '(.items | length) >= 2 and all(.items[]; ((.status.allocatable["devices.kubevirt.io/kvm"] // "0") | sub("[a-zA-Z].*$"; "") | tonumber) > 0)' <<<"$nodes" >/dev/null; then
  echo "KubeVirt is installed, but not every node advertises a KVM device." >&2
  exit 1
fi

kubectl -n kubevirt get pods -o wide

# Install CDI so DataVolumes can import VM boot images into persistent volumes.
# The operator installs the DataVolume CRD after the CDI resource is created.
cdi_release="v1.67.0"
cdi_base_url="https://github.com/kubevirt/containerized-data-importer/releases/download/${cdi_release}"
kubectl apply --server-side -f "${cdi_base_url}/cdi-operator.yaml"
kubectl wait --for=condition=Established crd/cdis.cdi.kubevirt.io --timeout=5m
kubectl rollout status deployment/cdi-operator --namespace cdi --timeout=5m
kubectl apply -f "${cdi_base_url}/cdi-cr.yaml"
kubectl wait --for=condition=Available cdi/cdi --timeout=10m
kubectl wait --for=condition=Established crd/datavolumes.cdi.kubevirt.io --timeout=5m
echo "KubeVirt and CDI are ready; this script did not create any virtual machines."

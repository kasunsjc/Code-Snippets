#!/bin/bash
set -euo pipefail

# ============================================================
# Configure the Hubble CLI with the ACNS relay mTLS client certs
# and port-forward Hubble relay (4245) and Hubble UI (12000).
# Press Ctrl+C to stop the port-forwards.
# ============================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CERT_DIR="$SCRIPT_DIR/.certs"
RELAY_PORT=4245
UI_PORT=12000

GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m'

for tool in kubectl hubble; do
    if ! command -v "$tool" &> /dev/null; then
        echo -e "${RED}ERROR:${NC} $tool is not installed."
        exit 1
    fi
done

echo -e "${GREEN}==>${NC} Extracting Hubble relay client certificates to $CERT_DIR..."
umask 077
mkdir -p "$CERT_DIR"

extract_cert() {
    local key="$1" file="$2"
    kubectl get secret hubble-relay-client-certs -n kube-system \
        -o jsonpath="{.data['${key//./\\.}']}" | base64 --decode > "$CERT_DIR/$file"
}

extract_cert tls.crt tls.crt
extract_cert tls.key tls.key
extract_cert ca.crt ca.crt

echo -e "${GREEN}==>${NC} Configuring Hubble CLI..."
hubble config set tls true
hubble config set tls-server-name instance.hubble-relay.cilium.io
hubble config set tls-client-cert-file "$CERT_DIR/tls.crt"
hubble config set tls-client-key-file "$CERT_DIR/tls.key"
hubble config set tls-ca-cert-files "$CERT_DIR/ca.crt"
hubble config set server "localhost:$RELAY_PORT"

pids=()
cleanup() {
    for pid in ${pids[@]+"${pids[@]}"}; do
        kill "$pid" 2>/dev/null || true
    done
}
trap cleanup EXIT INT TERM

echo -e "${GREEN}==>${NC} Port-forwarding Hubble relay to localhost:$RELAY_PORT..."
kubectl port-forward -n kube-system svc/hubble-relay --address 127.0.0.1 "$RELAY_PORT:443" > /dev/null &
pids+=($!)

if kubectl get svc hubble-ui -n kube-system &> /dev/null; then
    echo -e "${GREEN}==>${NC} Port-forwarding Hubble UI to http://localhost:$UI_PORT..."
    kubectl port-forward -n kube-system svc/hubble-ui --address 127.0.0.1 "$UI_PORT:80" > /dev/null &
    pids+=($!)
fi

sleep 3
hubble status || true

echo ""
echo "Hubble is ready. In another terminal try:"
echo "  hubble observe -n hubble-demo --follow"
echo "  open http://localhost:$UI_PORT"
echo ""
echo "Press Ctrl+C to stop port-forwarding."
wait

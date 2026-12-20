#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
WORK_DIR=$(mktemp -d)
trap 'rm -rf "$WORK_DIR"' EXIT
mkdir -p "$WORK_DIR/demo/terraform" "$WORK_DIR/bin"
cp "$SCRIPT_DIR/cleanup.sh" "$WORK_DIR/demo/cleanup.sh"
touch "$WORK_DIR/demo/terraform/terraform.tfstate"

cat >"$WORK_DIR/bin/terraform" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
shift
echo "terraform $*" >>"$CALLS"
case "$1" in
  output)
    case "$3" in
      spoke_resource_group_name) echo spoke-rg ;;
      cluster_name) echo cluster ;;
    esac
    ;;
  state) echo azurerm_kubernetes_cluster.this ;;
esac
EOF

cat >"$WORK_DIR/bin/az" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
echo "az $*" >>"$CALLS"
if [[ "$1 $2" == "aks show" ]]; then
  case "$LOOKUP_RESULT" in
    exists) exit 0 ;;
    missing) echo 'ERROR: (ResourceNotFound) cluster was not found' >&2 ;;
    missing_group) echo 'ERROR: (ResourceGroupNotFound) group was not found' >&2 ;;
    auth) echo 'ERROR: Please run az login' >&2 ;;
    network) echo 'ERROR: Connection failed' >&2 ;;
    other) echo 'ERROR: (AuthorizationFailed) access denied' >&2 ;;
  esac
  exit 1
fi
EOF

for command in kubectl helm; do
  cat >"$WORK_DIR/bin/$command" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
echo "$(basename "$0") $*" >>"$CALLS"
EOF
done
chmod +x "$WORK_DIR/bin/"*
export PATH="$WORK_DIR/bin:$PATH"
export CALLS="$WORK_DIR/calls"

for LOOKUP_RESULT in exists missing missing_group auth network other; do
  export LOOKUP_RESULT
  : >"$CALLS"
  touch "$WORK_DIR/demo/terraform/terraform.tfstate"
  if printf 'y\n' | bash "$WORK_DIR/demo/cleanup.sh" >"$WORK_DIR/output" 2>&1; then
    case "$LOOKUP_RESULT" in
      exists)
        grep -Fq 'kubectl delete securitypolicyattachment/afc-demo-attachment' "$CALLS"
        grep -Fq 'helm uninstall azfw-controller' "$CALLS"
        ;;
      missing | missing_group)
        if grep -Eq '^(kubectl|helm) ' "$CALLS"; then
          echo "Unexpected detachment for $LOOKUP_RESULT" >&2
          exit 1
        fi
        ;;
      *) echo "Unexpected success for $LOOKUP_RESULT" >&2; exit 1 ;;
    esac
    grep -Fq 'terraform destroy -auto-approve' "$CALLS"
  else
    case "$LOOKUP_RESULT" in
      auth | network | other)
        grep -Fq 'Unable to determine whether the AKS cluster exists' "$WORK_DIR/output"
        if grep -Fq 'terraform destroy' "$CALLS"; then
          echo "Unexpected destruction for $LOOKUP_RESULT" >&2
          exit 1
        fi
        ;;
      *) echo "Unexpected failure for $LOOKUP_RESULT" >&2; cat "$WORK_DIR/output" >&2; exit 1 ;;
    esac
  fi
done
echo "Cleanup lookup tests passed."

#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$SCRIPT_DIR/terraform"

usage() {
  echo "Usage:"
  echo "  $0 create <run-name> full [kubernetes-version]"
  echo "  $0 create <run-name> node-image"
  echo "  $0 monitor <run-name>"
  echo "  $0 approve <run-name> <gate-name>"
  echo "  $0 stop <run-name>"
  echo "  $0 skip <run-name> <Stage:name|Group:name> [...]"
  exit 2
}

if [[ $# -lt 1 ]]; then
  usage
fi

RESOURCE_GROUP="$(terraform -chdir="$TF_DIR" output -raw resource_group_name)"
FLEET_NAME="$(terraform -chdir="$TF_DIR" output -raw fleet_name)"
STRATEGY_NAME="$(terraform -chdir="$TF_DIR" output -raw update_strategy_name)"

command_name="$1"
shift

case "$command_name" in
  create)
    if [[ $# -lt 2 ]]; then
      usage
    fi
    run_name="$1"
    upgrade_type="$2"
    shift 2
    case "$upgrade_type" in
      full)
        if [[ $# -gt 1 ]]; then
          usage
        fi
        version="${1:-$(terraform -chdir="$TF_DIR" output -raw target_kubernetes_version)}"
        az fleet updaterun create \
          --resource-group "$RESOURCE_GROUP" \
          --fleet-name "$FLEET_NAME" \
          --name "$run_name" \
          --upgrade-type Full \
          --kubernetes-version "$version" \
          --update-strategy-name "$STRATEGY_NAME"
        ;;
      node-image)
        if [[ $# -ne 0 ]]; then
          usage
        fi
        az fleet updaterun create \
          --resource-group "$RESOURCE_GROUP" \
          --fleet-name "$FLEET_NAME" \
          --name "$run_name" \
          --upgrade-type NodeImageOnly \
          --update-strategy-name "$STRATEGY_NAME"
        ;;
      *)
        usage
        ;;
    esac
    ;;
  monitor)
    if [[ $# -ne 1 ]]; then
      usage
    fi
    az fleet updaterun show \
      --resource-group "$RESOURCE_GROUP" \
      --fleet-name "$FLEET_NAME" \
      --name "$1" \
      --output json
    ;;
  approve)
    if [[ $# -ne 2 ]]; then
      usage
    fi
    az fleet gate approve \
      --resource-group "$RESOURCE_GROUP" \
      --fleet-name "$FLEET_NAME" \
      --gate-name "$2"
    ;;
  stop)
    if [[ $# -ne 1 ]]; then
      usage
    fi
    az fleet updaterun stop \
      --resource-group "$RESOURCE_GROUP" \
      --fleet-name "$FLEET_NAME" \
      --name "$1"
    ;;
  skip)
    if [[ $# -lt 2 ]]; then
      usage
    fi
    run_name="$1"
    shift
    az fleet updaterun skip \
      --resource-group "$RESOURCE_GROUP" \
      --fleet-name "$FLEET_NAME" \
      --name "$run_name" \
      --targets "$@"
    ;;
  *)
    usage
    ;;
esac

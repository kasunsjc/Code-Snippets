#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TF_DIR="$SCRIPT_DIR/terraform"
# Microsoft Entra resource ID for Azure DevOps; az rest uses the az login identity.
ADO_RESOURCE="499b84ac-1321-427f-aa17-267ca6975798"
ZERO_COMMIT="0000000000000000000000000000000000000000"

POOL_NAME="$(terraform -chdir="$TF_DIR" output -raw pool_name)"
ADO_ORG_URL="$(terraform -chdir="$TF_DIR" output -raw azure_devops_organization_url)"
ADO_PROJECT="$(terraform -chdir="$TF_DIR" output -raw azure_devops_project)"
API="$ADO_ORG_URL/${ADO_PROJECT// /%20}/_apis"

ado() { az rest --resource "$ADO_RESOURCE" --headers Content-Type=application/json "$@"; }

PIPELINE_ID="$(ado --url "$API/build/definitions?name=$POOL_NAME&api-version=7.1" --query "value[0].id" -o tsv)"
if [[ -z "$PIPELINE_ID" ]]; then
  echo "==> Creating repository '$POOL_NAME' in project '$ADO_PROJECT'..."
  REPO_ID="$(ado --method post --url "$API/git/repositories?api-version=7.1" --body "{\"name\":\"$POOL_NAME\"}" --query id -o tsv)"

  echo "==> Committing azure-pipelines.yml with pool '$POOL_NAME'..."
  YAML_B64="$(sed "s/REPLACE_WITH_POOL_NAME/$POOL_NAME/" "$SCRIPT_DIR/azure-pipelines.yml" | base64 | tr -d '\n')"
  ado --method post --url "$API/git/repositories/$REPO_ID/pushes?api-version=7.1" --output none --body "{\"refUpdates\":[{\"name\":\"refs/heads/main\",\"oldObjectId\":\"$ZERO_COMMIT\"}],\"commits\":[{\"comment\":\"Add Managed DevOps Pools demo pipeline\",\"changes\":[{\"changeType\":\"add\",\"item\":{\"path\":\"/azure-pipelines.yml\"},\"newContent\":{\"content\":\"$YAML_B64\",\"contentType\":\"base64encoded\"}}]}]}"

  echo "==> Creating pipeline and authorizing it to use the pool..."
  PIPELINE_ID="$(ado --method post --url "$API/pipelines?api-version=7.1" --query id -o tsv --body "{\"name\":\"$POOL_NAME\",\"folder\":\"\\\\\",\"configuration\":{\"type\":\"yaml\",\"path\":\"/azure-pipelines.yml\",\"repository\":{\"id\":\"$REPO_ID\",\"type\":\"azureReposGit\"}}}")"
  QUEUE_ID="$(ado --url "$API/distributedtask/queues?queueNames=$POOL_NAME&api-version=7.1" --query "value[0].id" -o tsv)"
  ado --method patch --url "$API/pipelines/pipelinePermissions/queue/$QUEUE_ID?api-version=7.1-preview.1" --output none --body "{\"pipelines\":[{\"id\":$PIPELINE_ID,\"authorized\":true}]}"
fi

echo "==> Queuing a test run..."
RUN_ID="$(ado --method post --url "$API/pipelines/$PIPELINE_ID/runs?api-version=7.1" --body '{}' --query id -o tsv)"
echo "  Run: $ADO_ORG_URL/${ADO_PROJECT// /%20}/_build/results?buildId=$RUN_ID"

echo "==> Waiting for the run (the first agent can take several minutes to provision)..."
RUN_URL="$API/pipelines/$PIPELINE_ID/runs/$RUN_ID?api-version=7.1"
for _ in $(seq 1 90); do
  [[ "$(ado --url "$RUN_URL" --query state -o tsv)" == completed ]] && break
  sleep 20
done
RESULT="$(ado --url "$RUN_URL" --query result -o tsv)"
echo "  Result: ${RESULT:-still running after 30 minutes}"
[[ "$RESULT" == succeeded ]]

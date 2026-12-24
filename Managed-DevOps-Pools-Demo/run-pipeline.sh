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

# Commits a pipeline file (with the pool name filled in) unless it is already in the repo.
add_file() {
  local file="$1" head content
  ado --url "$API/git/repositories/$REPO_ID/items?path=/$file&api-version=7.1" --output none 2>/dev/null && return
  echo "==> Committing $file with pool '$POOL_NAME'..."
  head="$(ado --url "$API/git/repositories/$REPO_ID/refs?filter=heads/main&api-version=7.1" --query "value[0].objectId" -o tsv)"
  content="$(sed "s/REPLACE_WITH_POOL_NAME/$POOL_NAME/" "$SCRIPT_DIR/$file" | base64 | tr -d '\n')"
  ado --method post --url "$API/git/repositories/$REPO_ID/pushes?api-version=7.1" --output none --body "{\"refUpdates\":[{\"name\":\"refs/heads/main\",\"oldObjectId\":\"${head:-$ZERO_COMMIT}\"}],\"commits\":[{\"comment\":\"Add $file\",\"changes\":[{\"changeType\":\"add\",\"item\":{\"path\":\"/$file\"},\"newContent\":{\"content\":\"$content\",\"contentType\":\"base64encoded\"}}]}]}"
}

# Prints the pipeline ID, creating the pipeline and authorizing it for the pool if needed.
ensure_pipeline() {
  local name="$1" file="$2" id queue_id
  id="$(ado --url "$API/build/definitions?name=$name&api-version=7.1" --query "value[0].id" -o tsv)"
  if [[ -z "$id" ]]; then
    echo "==> Creating pipeline '$name' and authorizing it to use the pool..." >&2
    id="$(ado --method post --url "$API/pipelines?api-version=7.1" --query id -o tsv --body "{\"name\":\"$name\",\"folder\":\"\\\\\",\"configuration\":{\"type\":\"yaml\",\"path\":\"/$file\",\"repository\":{\"id\":\"$REPO_ID\",\"type\":\"azureReposGit\"}}}")"
    queue_id="$(ado --url "$API/distributedtask/queues?queueNames=$POOL_NAME&api-version=7.1" --query "value[0].id" -o tsv)"
    ado --method patch --url "$API/pipelines/pipelinePermissions/queue/$queue_id?api-version=7.1-preview.1" --output none --body "{\"pipelines\":[{\"id\":$id,\"authorized\":true}]}"
  fi
  echo "$id"
}

REPO_ID="$(ado --url "$API/git/repositories/$POOL_NAME?api-version=7.1" --query id -o tsv 2>/dev/null || true)"
if [[ -z "$REPO_ID" ]]; then
  echo "==> Creating repository '$POOL_NAME' in project '$ADO_PROJECT'..."
  REPO_ID="$(ado --method post --url "$API/git/repositories?api-version=7.1" --body "{\"name\":\"$POOL_NAME\"}" --query id -o tsv)"
fi
add_file azure-pipelines.yml
add_file load-pattern-pipeline.yml
add_file weekend-pattern-pipeline.yml
PIPELINE_ID="$(ensure_pipeline "$POOL_NAME" azure-pipelines.yml)"
ensure_pipeline "$POOL_NAME-load-pattern" load-pattern-pipeline.yml >/dev/null
ensure_pipeline "$POOL_NAME-weekend-pattern" weekend-pattern-pipeline.yml >/dev/null
echo "  Scheduled pipelines: '$POOL_NAME-load-pattern' (weekdays 07:00, 11:00, 15:00 UTC, 3 jobs)"
echo "  and '$POOL_NAME-weekend-pattern' (weekends 09:00, 14:00 UTC, 1 job)."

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

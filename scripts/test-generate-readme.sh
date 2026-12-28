#!/bin/bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

TEST_REPO="$TMP_DIR/repo"
mkdir -p "$TEST_REPO/scripts" \
         "$TEST_REPO/AKS-ArgoCD-Extension" \
         "$TEST_REPO/AKS-Harbor-Registry-Demo" \
         "$TEST_REPO/BYO-CNI-AKS" \
         "$TEST_REPO/New-Demo"

cp "$REPO_ROOT/scripts/generate-readme.sh" "$TEST_REPO/scripts/generate-readme.sh"
cp "$REPO_ROOT/scripts/generate_blog_mappings.py" "$TEST_REPO/scripts/generate_blog_mappings.py"
chmod +x "$TEST_REPO/scripts/generate-readme.sh"

cat > "$TEST_REPO/AKS-ArgoCD-Extension/README.md" <<'EOF'
# AKS Argo CD Extension with Microsoft Entra SSO
Sample Argo CD extension demo.
EOF

cat > "$TEST_REPO/BYO-CNI-AKS/README.md" <<'EOF'
# BYO CNI on AKS | with Cilium
Sample BYO CNI demo.
EOF

cat > "$TEST_REPO/AKS-Harbor-Registry-Demo/README.md" <<'EOF'
# Harbor on AKS — Terraform + Traefik + cert-manager + Azure DNS

- [Harbor Audit Logs in Azure Log Analytics: A Fluent Bit Bridge](https://kasunrajapakse.me/blog/harbor-audit-logs-azure-log-analytics/)
- [Monitoring Harbor with Azure Monitor and Azure Managed Grafana](https://kasunrajapakse.me/blog/monitor-harbor-azure-monitor-managed-grafana/)
- [Harbor Audit Logs duplicate](https://kasunrajapakse.me/blog/harbor-audit-logs-azure-log-analytics/?utm=test#section)
EOF

cat > "$TEST_REPO/New-Demo/README.md" <<'EOF'
A new demo README without an H1 heading.
EOF

printf 'Ignored-Demo/\n' > "$TEST_REPO/.gitignore"
git -C "$TEST_REPO" init -q
git -C "$TEST_REPO" config user.name "README generator test"
git -C "$TEST_REPO" config user.email "readme-generator-test@example.invalid"
git -C "$TEST_REPO" add .
git -C "$TEST_REPO" commit -qm "Create README generator fixture"

mkdir -p "$TEST_REPO/Uncommitted-Demo" "$TEST_REPO/Ignored-Demo"
cat > "$TEST_REPO/Uncommitted-Demo/README.md" <<'EOF'
# Uncommitted Demo
A demo not yet added to Git.
EOF
cat > "$TEST_REPO/Ignored-Demo/README.md" <<'EOF'
# Ignored Demo
This ignored demo should not appear in the catalog.
EOF

bash "$TEST_REPO/scripts/generate-readme.sh"

grep -Fq "Deploying the AKS Argo CD Extension with App Routing Ingress and Entra ID SSO" "$TEST_REPO/README.md"
grep -Fq "[BYO CNI on AKS \\| with Cilium](./BYO-CNI-AKS/)" "$TEST_REPO/README.md"
grep -Fq "| [New-Demo](./New-Demo/)" "$TEST_REPO/README.md"
grep -Fq "| [Uncommitted-Demo](./Uncommitted-Demo/)" "$TEST_REPO/README.md"
if grep -Fq "Ignored-Demo" "$TEST_REPO/README.md"; then
  echo "Ignored demo unexpectedly appeared in the README catalog" >&2
  exit 1
fi

harbor_count="$(grep -Fc "| [Harbor Audit Logs in Azure Log Analytics: A Fluent Bit Bridge](https://kasunrajapakse.me/blog/harbor-audit-logs-azure-log-analytics/) | [Harbor on AKS — Terraform + Traefik + cert-manager + Azure DNS](./AKS-Harbor-Registry-Demo/) |" "$TEST_REPO/README.md")"
if [[ "$harbor_count" -ne 1 ]]; then
  echo "Expected Harbor audit log blog to appear once, found $harbor_count" >&2
  exit 1
fi

cat > "$TMP_DIR/feed.xml" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0">
  <channel>
    <item>
      <title>Harbor OIDC with Azure Monitor and Grafana</title>
      <link>https://kasunrajapakse.me/blog/harbor-oidc-azure-monitor-grafana/</link>
      <description>Harbor with oidc, azure monitor, grafana, and log analytics on AKS.</description>
    </item>
    <item>
      <title>Different Harbor Audit Title</title>
      <link>https://kasunrajapakse.me/blog/harbor-audit-logs-azure-log-analytics/?ref=feed</link>
      <description>Harbor log analytics duplicate.</description>
    </item>
  </channel>
</rss>
EOF

ENABLE_BLOG_DISCOVERY=1 BLOG_FEED_FIXTURE="$TMP_DIR/feed.xml" bash "$TEST_REPO/scripts/generate-readme.sh"
grep -Fq "https://kasunrajapakse.me/blog/harbor-oidc-azure-monitor-grafana/" "$TEST_REPO/README.md"
grep -Fq "[Harbor Audit Logs in Azure Log Analytics: A Fluent Bit Bridge](https://kasunrajapakse.me/blog/harbor-audit-logs-azure-log-analytics/)" "$TEST_REPO/README.md"

REPO_ROOT="$TEST_REPO" ENABLE_BLOG_DISCOVERY=1 python3 - <<'PY'
import importlib.util
import os
import pathlib
import sys

repo_root = pathlib.Path(os.environ["REPO_ROOT"])
script_path = repo_root / "scripts" / "generate_blog_mappings.py"
spec = importlib.util.spec_from_file_location("generate_blog_mappings", script_path)
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

module.ENABLE_BLOG_DISCOVERY = True
module.FEED_URLS = ["http://127.0.0.1:9/unreachable-feed"]
sys.exit(module.main())
PY

echo "README generator tests passed"

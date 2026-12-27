#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
export TEST_OUTPUT="$work"
mkdir "$work/bin"

cat > "$work/bin/kubectl" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
echo "$*" >> "$TEST_OUTPUT/calls"
if [[ "${FAIL_VM_WAIT:-0}" == 1 && "$*" == *"wait vm/fedora-ssh"* ]]; then
  echo "Simulated VM readiness timeout" >&2
  exit 1
fi
case "$*" in
  "config current-context") echo mock-context ;;
  "create --dry-run=client"*)
    [[ -f "$4" ]]
    echo '{"apiVersion":"v1","kind":"Service","metadata":{"name":"fedora-ssh","namespace":"kubevirt-service-ssh"},"spec":{}}'
    ;;
  "apply -f -")
    payload=$(cat)
    if kind=$(jq -er .kind <<<"$payload" 2>/dev/null); then
      printf '%s\n' "$payload" > "$TEST_OUTPUT/$kind.json"
    else
      kind=$(sed -n 's/^kind: //p' <<<"$payload")
      printf '%s\n' "$payload" > "$TEST_OUTPUT/$kind.yaml"
    fi
    ;;
  "apply -f "*) [[ -f "$3" ]] ;;
  *"get service fedora-ssh"*) echo 192.0.2.10 ;;
esac
MOCK
chmod +x "$work/bin/kubectl"
export PATH="$work/bin:$PATH"
ssh-keygen -q -t ed25519 -N '' -f "$work/client"
ssh-keygen -q -t rsa -b 2048 -N '' -f "$work/rsa"

expect_rejected() {
  : > "$work/calls"
  if bash "$root/deploy-service-ssh.sh" "$@" > "$work/error" 2>&1; then
    echo "FAIL: accepted invalid input: $*" >&2
    exit 1
  fi
  if [[ -s "$work/calls" ]]; then
    echo "FAIL: contacted cluster before rejecting invalid input" >&2
    exit 1
  fi
}

for cidr in 0.0.0.0/0 203.0.113.1/24 999.1.1.1/32 01.2.3.4/32 203.0.113.1 '::1/128'; do
  expect_rejected "$work/client.pub" "$cidr"
done
expect_rejected "$work/client" 203.0.113.1/32
expect_rejected "$work/missing.pub" 203.0.113.1/32
expect_rejected "$work/rsa.pub" 203.0.113.1/32
cat "$work/client.pub" "$work/client.pub" > "$work/multiple.pub"
expect_rejected "$work/multiple.pub" 203.0.113.1/32
printf 'ssh-ed25519 not-a-valid-key\n' > "$work/invalid.pub"
expect_rejected "$work/invalid.pub" 203.0.113.1/32

bash "$root/deploy-service-ssh.sh" "$work/client.pub" 203.0.113.1/32
jq -e '.spec.loadBalancerSourceRanges == ["203.0.113.1/32"]' "$work/Service.json" >/dev/null
grep -Fqx '  namespace: kubevirt-service-ssh' "$work/Secret.yaml"
cp "$work/Secret.yaml" "$work/userdata"
grep -Fq "$(awk '{print $1 " " $2}' "$work/client.pub")" "$work/userdata"
grep -Fq 'AuthenticationMethods publickey' "$work/userdata"
grep -Fq 'PasswordAuthentication no' "$work/userdata"
grep -Fq 'lock_passwd: true' "$work/userdata"
if grep -Eq '__SSH_PUBLIC_KEY__|PRIVATE KEY' "$work/userdata"; then
  echo "FAIL: unrendered key placeholder or private key in userdata" >&2
  exit 1
fi

: > "$work/calls"
if FAIL_VM_WAIT=1 bash "$root/deploy-service-ssh.sh" "$work/client.pub" 203.0.113.1/32 > "$work/error" 2>&1; then
  echo "FAIL: deployment ignored VM readiness failure" >&2
  exit 1
fi
if grep -q 'create --dry-run=client' "$work/calls"; then
  echo "FAIL: published Service after VM readiness failure" >&2
  exit 1
fi

: > "$work/calls"
if printf 'no\n' | bash "$root/cleanup-service-ssh.sh" > "$work/cleanup" 2>&1; then
  echo "FAIL: cleanup accepted incorrect confirmation" >&2
  exit 1
fi
if grep -q delete "$work/calls"; then
  echo "FAIL: cleanup deleted resources without confirmation" >&2
  exit 1
fi
printf 'kubevirt-service-ssh\n' | bash "$root/cleanup-service-ssh.sh"
grep -Fq 'delete service fedora-ssh' "$work/calls"
grep -Fq 'delete namespace kubevirt-service-ssh' "$work/calls"
echo "PASS: input rejection, public-key rendering, source restriction, readiness failure and cleanup confirmation"

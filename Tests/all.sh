#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
py=${PYTHON:-python3}
mkdir -p build
sources=(Sources/Engine.swift Sources/Transport.swift Sources/Library.swift Sources/Shared.swift)
logs=$(mktemp -d)
trap 'rm -rf "$logs"' EXIT
sync_test() { swiftc -DTEST_LOCAL "$sources[@]" Tests/Sync.swift -o build/sync-test && build/sync-test; }
lifecycle() {
  swiftc -DTEST_LOCAL "$sources[@]" Tests/Lifecycle.swift -o build/lifecycle-test && build/lifecycle-test
}
typeset -A jobs_
start() {
  local name=$1
  shift
  "$@" > "$logs/$name" 2>&1 &
  jobs_[$name]=${!}
}
# Independent suites: each uses its own temporary folder, keys, servers and ports.
start sync sync_test
start lifecycle lifecycle
start forwarding "$py" -W ignore Tests/run.py
start helpers "$py" Tests/helpers.py "$@"
start ports "$py" -W ignore Tests/recovery.py ports
start network "$py" -W ignore Tests/recovery.py network
start keepalive "$py" -W ignore Tests/recovery.py keepalive
failed=0
for name in ${(ko)jobs_}; do
  result=PASS
  wait $jobs_[$name] || { result=FAIL; failed=1; }
  echo "== $name: $result"
  cat "$logs/$name"
done
exit $failed

# Sourced by the checks that run a real server: scripts/check-restore.sh, check-resources.sh and
# git-conformance/lib.sh. Each starts its server itself (`&`), so its `$!` is the server's PID.

# build_binaries ROOT DIR: release builds of the workspace at ROOT, DIR/bloodline-server and DIR/bl.
build_binaries() {
  (cd "$1" && blood build bloodline_server.main --release -o "$2/bloodline-server" >/dev/null && blood build bl.main --release -o "$2/bl" >/dev/null)
}

# wait_health URL ERRFILE: returns once URL (a server's /health) answers, within 10 s; else prints
# ERRFILE, the server's stderr, and returns 1.
wait_health() {
  for _ in $(seq 1 200); do curl -s -o /dev/null "$1" && return 0; sleep 0.05; done
  cat "$2"
  return 1
}

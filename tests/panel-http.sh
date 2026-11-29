#!/usr/bin/env bash
# Starts the panel server under pwsh and checks its HTTP guards with curl. Run from the repository
# root: bash tests/panel-http.sh. Needs pwsh and curl; Docker is replaced by a stub that fails, so
# nothing touches real containers.
set -euo pipefail

port=${PANEL_PORT:-18765}
work=$(mktemp -d)
root="$work/media-stack"
data="$work/data"
mkdir -p "$root/bin" "$data"
cp -R panel "$root/panel"
printf "DATA_DIR='%s/library'\nJELLYFIN_USER='admin'\nJELLYFIN_PASSWORD='ci-\$pw'\n" "$work" > "$root/.env"
printf '#!/bin/sh\necho "Cannot connect to the Docker daemon" >&2\nexit 1\n' > "$root/bin/docker"
chmod +x "$root/bin/docker"

PATH="$root/bin:$PATH" MEDIA_STACK_DATA="$data" MEDIA_STACK_PANEL_PORT="$port" \
  pwsh -NoProfile -File "$root/panel/panel.ps1" -Root "$root" > "$work/server.log" 2>&1 &
pid=$!
trap 'kill $pid 2>/dev/null || true; rm -rf "$work"' EXIT

for _ in $(seq 1 80); do
  curl -fsS "http://127.0.0.1:$port/api/hello" > /dev/null 2>&1 && break
  sleep 0.25
done
token=$(cat "$data/panel-token")
base="http://127.0.0.1:$port"
origin="Origin: http://127.0.0.1:$port"
failed=0

expect() { # expect STATUS DESCRIPTION CURL-ARGS...
  local want=$1 what=$2
  shift 2
  local got
  got=$(curl -s -o "$work/body" -w '%{http_code}' "$@" || true)
  if [ "$got" = "$want" ]; then echo "ok   $want $what"; else echo "FAIL $what: want $want, got $got: $(head -c 300 "$work/body")"; failed=1; fi
}

expect 200 'the page' "$base/"
headers=$(curl -s -D - -o /dev/null "$base/")
for header in "Content-Security-Policy: default-src 'self'" 'X-Frame-Options: DENY' 'X-Content-Type-Options: nosniff'; do
  grep -qiF "$header" <<< "$headers" && echo "ok   header $header" || { echo "FAIL missing header $header"; failed=1; }
done
grep -qi 'Access-Control' <<< "$headers" && { echo 'FAIL sends CORS headers'; failed=1; } || echo 'ok   no CORS headers'
expect 200 'the gull' "$base/gull.svg"
expect 403 'a rebound Host' -H "Host: attacker.example:$port" "$base/"
expect 401 'status without the token' "$base/api/status"
expect 200 'status with the token' -H "X-Panel-Token: $token" "$base/api/status"
expect 403 'a cross-site API call' -H "X-Panel-Token: $token" -H 'Sec-Fetch-Site: cross-site' "$base/api/status"
expect 403 'a POST without Origin' -H "X-Panel-Token: $token" -H 'Content-Type: application/json' -d '{"name":"setup"}' "$base/api/action"
expect 403 'a POST from another origin' -H "X-Panel-Token: $token" -H 'Origin: http://evil.example' -d '{"name":"setup"}' "$base/api/action"
expect 400 'an unknown action' -H "X-Panel-Token: $token" -H "$origin" -d '{"name":"nope"}' "$base/api/action"
expect 400 'uninstall without REMOVE' -H "X-Panel-Token: $token" -H "$origin" -d '{"name":"uninstall"}' "$base/api/action"
expect 401 'a CORS preflight is refused' -X OPTIONS -H "Origin: http://evil.example" "$base/api/action"
expect 404 'path traversal' --path-as-is "$base/../.env"
expect 404 'the server script' "$base/panel.ps1"
expect 400 'a bad VPN file' -H "X-Panel-Token: $token" -H "$origin" --data-binary 'hello' "$base/api/vpn-file"
expect 200 'reveal by POST' -H "X-Panel-Token: $token" -H "$origin" -d '{}' "$base/api/reveal"
grep -qF 'ci-$pw' "$work/body" && echo 'ok   reveal returns the password' || { echo 'FAIL reveal'; failed=1; }

# A malformed request and an oversized upload must not stop the server.
printf 'GARBAGE\r\n\r\n' | curl -s --max-time 3 telnet://127.0.0.1:"$port" > /dev/null || true
head -c 3000000 /dev/zero > "$work/big"
curl -s -o /dev/null --max-time 10 -H "X-Panel-Token: $token" -H "$origin" --data-binary @"$work/big" "$base/api/vpn-file" || true
expect 200 'still answering after bad requests' "$base/api/hello"

wait_task() { # wait_task ID: polls until the task is done; leaves its JSON in $work/task
  for _ in $(seq 1 60); do
    curl -s -H "X-Panel-Token: $token" "$base/api/task?id=$1&from=0" > "$work/task"
    grep -q '"done":true' "$work/task" && return 0
    sleep 0.5
  done
  return 1
}
task_id() { grep -o '"task":"[0-9a-f]*"' "$1" | cut -d'"' -f4; }

# A read task runs in a runspace and finishes with a plain message (Docker is stubbed to fail).
curl -s -H "X-Panel-Token: $token" -H "$origin" -d '{"name":"logs","service":"sonarr","lines":50}' "$base/api/read" > "$work/started"
if wait_task "$(task_id "$work/started")" && grep -q 'Docker Desktop is not running' "$work/task"; then echo 'ok   read task finished with a plain message'
else echo "FAIL read task: $(head -c 400 "$work/task")"; failed=1; fi

# Actions: one at a time, each ends with a message and the next step.
curl -s -H "X-Panel-Token: $token" -H "$origin" -d '{"name":"setup"}' "$base/api/action" > "$work/action"
if wait_task "$(task_id "$work/action")" && grep -q '"nextStep":"Press' "$work/task"; then echo 'ok   setup refused with the next step'
else echo "FAIL setup: $(head -c 400 "$work/task")"; failed=1; fi
curl -s -H "X-Panel-Token: $token" -H "$origin" -d '{"name":"start-docker"}' "$base/api/action" > "$work/action"
if wait_task "$(task_id "$work/action")" && grep -q 'Starting Docker Desktop' "$work/task"; then echo 'ok   start-docker streamed its progress'
else echo "FAIL start-docker: $(head -c 400 "$work/task")"; failed=1; fi

if grep -qi 'error\|exception' "$work/server.log"; then echo "server output:"; cat "$work/server.log"; fi
if [ -f "$data/logs/panel.log" ] && grep -qF 'ci-$pw' "$data/logs/panel.log"; then echo 'FAIL the log has the password'; failed=1; fi
exit $failed

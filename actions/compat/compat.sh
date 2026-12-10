#!/usr/bin/env bash
# SPDX-FileCopyrightText: Copyright (c) 2026 NVIDIA CORPORATION & AFFILIATES. All rights reserved.
# SPDX-License-Identifier: Apache-2.0

# Compatibility check: run an extension's container image against a released
# OpenShell gateway with the Docker driver, then run the extension's checks.
#
# usage: compat.sh [extension directory]
#
# The extension directory defaults to the current directory. It holds
# extension.toml, .openshell-version, deploy/registration.toml, and
# test/compat.sh.
#
# Environment:
#   OPENSHELL_VERSION  OpenShell release to test against. Default: .openshell-version.
#   EXTENSION_IMAGE    Image to test, such as a release candidate. Default: build
#                      the extension directory's Dockerfile.
#   SANDBOX_IMAGE      Sandbox image for the extension's checks. Default: build
#                      sandbox/, the gateway's default image plus curl.
#   SERVICE_HOST       Non-loopback IPv4 address of this host that sandbox
#                      containers can reach. Default: detected.
#   OPENSHELL_CACHE    Directory for downloaded releases. Default: ~/.cache/openshell.
#   KEEP_LOGS          Set to 1 to keep logs after a passing run.
#
# The extension's test/compat.sh runs with these variables set:
#   OPENSHELL_CLI      Path to the openshell CLI.
#   GATEWAY_ENDPOINT   Gateway address for --gateway-endpoint.
#   SERVICE_HOST       See above.
#   SANDBOX_IMAGE      See above.
#   EXTENSION_DIR      The extension directory.
#   WORK_DIR           Scratch directory, removed after a passing run.
#   LOG_DIR            Directory whose files are printed when the check fails.
#   RUN_ID             Short identifier, unique for this run.

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EXTENSION_DIR="$(cd "${1:-.}" && pwd)"
if [[ ! -f "$EXTENSION_DIR/extension.toml" ]]; then
  echo "no extension.toml in $EXTENSION_DIR" >&2
  exit 2
fi

OPENSHELL_VERSION="${OPENSHELL_VERSION:-$(tr -d '[:space:]' <"$EXTENSION_DIR/.openshell-version")}"
OPENSHELL_VERSION="${OPENSHELL_VERSION#v}"
SANDBOX_IMAGE="${SANDBOX_IMAGE:-}"

for command in curl docker openssl python3 sha256sum; do
  command -v "$command" >/dev/null 2>&1 || {
    echo "missing required command: $command" >&2
    exit 1
  }
done

metadata() {
  python3 -I -c 'import sys, tomllib; print(tomllib.load(open(sys.argv[1], "rb"))[sys.argv[2]])' \
    "$EXTENSION_DIR/extension.toml" "$1"
}
EXTENSION="$(metadata name)"
PORT_IN_CONTAINER="$(metadata port)"

detect_service_host() {
  local address
  address="$(ip route get 1.1.1.1 2>/dev/null |
    awk '{ for (i = 1; i <= NF; i++) if ($i == "src") { print $(i + 1); exit } }')"
  if [[ -z "$address" ]]; then
    address="$(hostname -I 2>/dev/null | awk '{ print $1 }')"
  fi
  printf '%s\n' "$address"
}
SERVICE_HOST="${SERVICE_HOST:-$(detect_service_host)}"
if [[ -z "$SERVICE_HOST" || "$SERVICE_HOST" == 127.* ]]; then
  echo "set SERVICE_HOST to a non-loopback IPv4 address reachable from containers" >&2
  exit 1
fi

RUN_ID="x$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')"
WORK_DIR="$(mktemp -d)"
LOG_DIR="$WORK_DIR/logs"
mkdir -p "$LOG_DIR"
CONTAINER="openshell-compat-$EXTENSION-$RUN_ID"
GATEWAY_PID=""

dump_logs() {
  local file
  for file in "$LOG_DIR"/*; do
    [[ -f "$file" ]] || continue
    printf '\n--- %s ---\n' "$(basename "$file")" >&2
    tail -n 200 "$file" >&2
  done
}

cleanup() {
  local status=$?
  trap - EXIT
  docker logs "$CONTAINER" >"$LOG_DIR/extension.log" 2>&1 || true
  docker rm -f "$CONTAINER" >/dev/null 2>&1 || true
  if [[ -n "$GATEWAY_PID" ]]; then
    kill "$GATEWAY_PID" 2>/dev/null || true
    wait "$GATEWAY_PID" 2>/dev/null || true
  fi
  if [[ "$status" -ne 0 ]]; then
    dump_logs
    echo "FAIL $EXTENSION against OpenShell $OPENSHELL_VERSION; logs in $LOG_DIR" >&2
  elif [[ "${KEEP_LOGS:-0}" == 1 ]]; then
    echo "logs in $LOG_DIR"
  else
    rm -rf "$WORK_DIR"
  fi
  exit "$status"
}
trap cleanup EXIT

step() {
  printf 'INFO %s\n' "$*"
}

step "installing OpenShell $OPENSHELL_VERSION"
BIN_DIR="$("$HERE/install-openshell.sh" "$OPENSHELL_VERSION" "${OPENSHELL_CACHE:-$HOME/.cache/openshell}" | tail -n 1)"
BIN_DIR="$(cd "$BIN_DIR" && pwd)"

if [[ -z "${EXTENSION_IMAGE:-}" ]]; then
  EXTENSION_IMAGE="localhost/openshell-compat/$EXTENSION:compat"
  step "building $EXTENSION_IMAGE"
  docker build --quiet -t "$EXTENSION_IMAGE" "$EXTENSION_DIR" >"$LOG_DIR/build.log" 2>&1
fi

if [[ -z "$SANDBOX_IMAGE" ]]; then
  SANDBOX_IMAGE="localhost/openshell-compat/sandbox:compat"
  step "building $SANDBOX_IMAGE"
  docker build --quiet -t "$SANDBOX_IMAGE" "$HERE/sandbox" >"$LOG_DIR/sandbox-build.log" 2>&1
fi

step "starting $EXTENSION from $EXTENSION_IMAGE"
docker run -d --name "$CONTAINER" -p "0.0.0.0::$PORT_IN_CONTAINER" "$EXTENSION_IMAGE" >/dev/null
HOST_PORT="$(docker port "$CONTAINER" "$PORT_IN_CONTAINER/tcp" | awk -F: 'NR == 1 { print $NF }')"
ENDPOINT="http://$SERVICE_HOST:$HOST_PORT"
for _ in {1..60}; do
  if (exec 3<>"/dev/tcp/$SERVICE_HOST/$HOST_PORT") 2>/dev/null; then
    break
  fi
  sleep 1
done

free_port() {
  python3 -I -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'
}
GATEWAY_PORT="$(free_port)"
HEALTH_PORT="$(free_port)"
GATEWAY_ENDPOINT="http://127.0.0.1:$GATEWAY_PORT"

JWT_DIR="$WORK_DIR/jwt"
mkdir -p "$JWT_DIR"
openssl genpkey -algorithm ed25519 -out "$JWT_DIR/signing.pem" 2>/dev/null
openssl pkey -in "$JWT_DIR/signing.pem" -pubout -out "$JWT_DIR/public.pem" 2>/dev/null
printf '%s\n' "$RUN_ID" >"$JWT_DIR/kid"

CONFIG="$WORK_DIR/gateway.toml"
cat >"$CONFIG" <<EOF
[openshell]
version = 2

[openshell.gateway.auth]
allow_unauthenticated_users = true

[openshell.gateway.gateway_jwt]
signing_key_path = "$JWT_DIR/signing.pem"
public_key_path = "$JWT_DIR/public.pem"
kid_path = "$JWT_DIR/kid"
gateway_id = "$RUN_ID"

[openshell.drivers.docker]
# Keep this gateway's sandboxes apart from other gateways on the same daemon.
sandbox_label = "$RUN_ID"
EOF
if [[ -x "$BIN_DIR/openshell-driver-docker" ]]; then
  # Releases from 0.1.11 run the Docker driver as a separate binary.
  printf '\n[openshell.gateway]\ndriver_dir = "%s"\n' "$BIN_DIR" >>"$CONFIG"
fi
# The extension's registration, as an operator would add it.
sed "s|\${ENDPOINT}|$ENDPOINT|g" "$EXTENSION_DIR/deploy/registration.toml" >>"$CONFIG"
cp "$CONFIG" "$LOG_DIR/gateway.toml"

step "starting gateway $OPENSHELL_VERSION"
env -u OPENSHELL_DRIVERS -u OPENSHELL_COMPUTE_DRIVER -u OPENSHELL_GATEWAY \
  "$BIN_DIR/openshell-gateway" \
  --compute-driver docker \
  --config "$CONFIG" \
  --bind-address 127.0.0.1 \
  --port "$GATEWAY_PORT" \
  --health-port "$HEALTH_PORT" \
  --metrics-port 0 \
  --disable-tls \
  --db-url "sqlite://$WORK_DIR/gateway.db" >"$LOG_DIR/gateway.log" 2>&1 &
GATEWAY_PID=$!

for _ in {1..60}; do
  if ! kill -0 "$GATEWAY_PID" 2>/dev/null; then
    echo "gateway exited during startup" >&2
    exit 1
  fi
  if curl -fsS "http://127.0.0.1:$HEALTH_PORT/healthz" >/dev/null 2>&1; then
    break
  fi
  sleep 1
done
curl -fsS "http://127.0.0.1:$HEALTH_PORT/healthz" >/dev/null

step "running $EXTENSION checks"
OPENSHELL_CLI="$BIN_DIR/openshell"
export OPENSHELL_CLI GATEWAY_ENDPOINT SERVICE_HOST SANDBOX_IMAGE EXTENSION_DIR WORK_DIR LOG_DIR RUN_ID
bash "$EXTENSION_DIR/test/compat.sh"

echo "PASS $EXTENSION against OpenShell $OPENSHELL_VERSION ($EXTENSION_IMAGE)"

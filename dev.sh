#!/usr/bin/env bash
# Local development: starts db + keycloak (docker compose), the backend and the frontend with one command.
#
#   ./dev.sh          start everything; Ctrl+C stops backend + frontend (containers keep running for a fast restart)
#   ./dev.sh stop     stop the containers too
#   ./dev.sh logs     follow container logs
#
# Expects site-backend and site-frontend next to this repo; override with BACKEND_DIR / FRONTEND_DIR.
set -euo pipefail

SITE_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BACKEND_DIR="$(realpath -m "${BACKEND_DIR:-$SITE_DIR/../site-backend}")"
FRONTEND_DIR="$(realpath -m "${FRONTEND_DIR:-$SITE_DIR/../site-frontend}")"
COMPOSE=(docker compose -f "$SITE_DIR/docker-compose-dev.yml" --env-file "$SITE_DIR/.env")

info() { printf '\033[1;34m[dev]\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31m[dev]\033[0m %s\n' "$*" >&2; exit 1; }

port_in_use() { # ng serve binds IPv6 localhost only, so check both
  (exec 3<>"/dev/tcp/127.0.0.1/$1") 2>/dev/null || (exec 3<>"/dev/tcp/::1/$1") 2>/dev/null
}

ensure_env() { # copy .env.dist -> .env on first run
  local dir=$1
  if [[ ! -f "$dir/.env" ]]; then
    [[ -f "$dir/.env.dist" ]] || fail "$dir has neither .env nor .env.dist"
    cp "$dir/.env.dist" "$dir/.env"
    info "created $dir/.env from .env.dist"
  fi
}

case "${1:-up}" in
  stop) ensure_env "$SITE_DIR"; "${COMPOSE[@]}" stop; exit ;;
  logs) ensure_env "$SITE_DIR"; "${COMPOSE[@]}" logs -f; exit ;;
  up) ;;
  *) fail "usage: $0 [up|stop|logs]" ;;
esac

# --- preflight -------------------------------------------------------------------------------------------
command -v docker >/dev/null || fail "docker is not installed"
command -v npm >/dev/null || fail "npm is not installed"
[[ -x "$BACKEND_DIR/mvnw" ]] || fail "backend not found at $BACKEND_DIR (set BACKEND_DIR)"
[[ -f "$FRONTEND_DIR/package.json" ]] || fail "frontend not found at $FRONTEND_DIR (set FRONTEND_DIR)"
for port in 8090 4200; do
  port_in_use "$port" && fail "port $port is already in use - stop the other backend/frontend instance first"
done
ensure_env "$SITE_DIR"
ensure_env "$BACKEND_DIR"

# --- infrastructure ----------------------------------------------------------------------------------------
info "starting postgres + keycloak (docker compose)..."
"${COMPOSE[@]}" up -d --wait be-postgres kc-postgres keycloak

if [[ ! -d "$FRONTEND_DIR/node_modules" ]]; then
  info "installing frontend dependencies..."
  (cd "$FRONTEND_DIR" && npm ci)
fi

# --- apps --------------------------------------------------------------------------------------------------
export NG_CLI_ANALYTICS=false # never block on the analytics prompt
pids=()
start() { # start <name> <color> <dir> <command...>: own process group so the whole tree can be stopped
  local name=$1 color=$2 dir=$3; shift 3
  (cd "$dir" && exec setsid "$@") > >(sed -u "s/^/\x1b[${color}m[$name]\x1b[0m /") 2>&1 &
  pids+=("$!")
}

cleanup() {
  trap - INT TERM EXIT
  info "stopping backend + frontend..."
  for pid in "${pids[@]}"; do kill -TERM -- "-$pid" 2>/dev/null || true; done
  wait 2>/dev/null || true
  info "stopped. Containers are still running ('./dev.sh stop' to stop them)."
}
trap cleanup INT TERM EXIT

start backend '1;33' "$BACKEND_DIR" ./mvnw -q spring-boot:run
start frontend '1;36' "$FRONTEND_DIR" npm start

info "frontend  http://localhost:4200  (API proxied to the backend, no CORS)"
info "backend   http://localhost:8090  (swagger: /api/v1/docs)"
info "keycloak  http://localhost:8080  (dev login: dev / dev)"
info "Ctrl+C to stop"

wait -n # if either app exits (e.g. compile error), stop the other one too

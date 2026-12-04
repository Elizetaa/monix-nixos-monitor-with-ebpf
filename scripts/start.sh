#!/usr/bin/env bash
# Sobe Prometheus + Grafana (nativo em NixOS/Arch/Ubuntu ou via Docker/Podman Compose)
# e opcionalmente inicia o agente eBPF src/telemetria no mesmo comando.
set -euo pipefail

REPO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
RUNTIME_DIR="${MONIX_RUNTIME_DIR:-$REPO_ROOT/.runtime}"
MODE="auto"
STOP_ONLY=0
WITH_TELEMETRY=0
NO_SUDO=0
INTERVAL="2"
HOST="127.0.0.1"
PORT="9108"

usage() {
  cat <<'EOF'
Uso: ./scripts/start.sh [opções]

Opções:
  --mode auto|native|docker|podman  Backend do Prometheus/Grafana (padrão: auto)
  --with-telemetry                  Também inicia src/telemetria em primeiro plano
  --no-sudo                         Não usa sudo ao iniciar telemetria
  --interval <segundos>             Intervalo de coleta da telemetria (padrão: 2)
  --host <endereço>                 Bind HTTP da telemetria (padrão: 127.0.0.1)
  --port <porta>                    Porta HTTP da telemetria (padrão: 9108)
  --stop                            Encerra stack Docker/Podman ou processos nativos
  -h, --help                        Exibe esta ajuda
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --mode) shift; MODE="${1:?Informe o modo após --mode}" ;;
    --native) MODE="native" ;;
    --docker) MODE="docker" ;;
    --podman) MODE="podman" ;;
    --with-telemetry) WITH_TELEMETRY=1 ;;
    --no-sudo) NO_SUDO=1 ;;
    --interval) shift; INTERVAL="${1:?Informe intervalo}" ;;
    --host) shift; HOST="${1:?Informe host}" ;;
    --port) shift; PORT="${1:?Informe porta}" ;;
    --stop) STOP_ONLY=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Opção desconhecida: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

find_grafana_bin() {
  local bin
  for bin in grafana grafana-server /usr/sbin/grafana-server /usr/bin/grafana-server; do
    if command -v "$bin" >/dev/null 2>&1; then
      command -v "$bin"
      return 0
    elif [[ -x "$bin" ]]; then
      echo "$bin"
      return 0
    fi
  done
  return 1
}

find_grafana_home() {
  local bin="$1"
  if [[ -n "${GRAFANA_HOME:-}" && -f "$GRAFANA_HOME/conf/defaults.ini" ]]; then
    echo "$GRAFANA_HOME"
    return 0
  fi
  local resolved
  resolved="$(readlink -f -- "$bin")"
  local candidate
  for candidate in \
    "$(dirname -- "$(dirname -- "$resolved")")/share/grafana" \
    /usr/share/grafana \
    /usr/local/share/grafana; do
    if [[ -f "$candidate/conf/defaults.ini" ]]; then
      echo "$candidate"
      return 0
    fi
  done
  return 1
}

has_native_stack() {
  command -v prometheus >/dev/null 2>&1 && find_grafana_bin >/dev/null 2>&1
}

detect_compose_cmd() {
  local preferred="$1"
  if [[ "$preferred" == "docker" || "$preferred" == "auto" ]]; then
    if command -v docker >/dev/null 2>&1; then
      if docker compose version >/dev/null 2>&1; then
        echo "docker compose"
        return 0
      elif command -v docker-compose >/dev/null 2>&1; then
        echo "docker-compose"
        return 0
      fi
    fi
  fi
  if [[ "$preferred" == "podman" || "$preferred" == "auto" ]]; then
    if command -v podman >/dev/null 2>&1 && podman compose version >/dev/null 2>&1; then
      echo "podman compose"
      return 0
    elif command -v podman-compose >/dev/null 2>&1; then
      echo "podman-compose"
      return 0
    fi
  fi
  return 1
}

prepare_docker_config() {
  local sanitized
  sanitized="$(python3 - "$RUNTIME_DIR/docker-config" <<'PY'
from pathlib import Path
import json
import os
import shutil
import sys

src_dir = Path(os.environ.get("DOCKER_CONFIG") or (Path.home() / ".docker"))
src_cfg = src_dir / "config.json"
out_dir = Path(sys.argv[1])
if not src_cfg.is_file():
    sys.exit(0)
try:
    data = json.loads(src_cfg.read_text(encoding="utf-8"))
except (OSError, ValueError):
    sys.exit(0)
if not isinstance(data, dict):
    sys.exit(0)

changed = False
store = data.get("credsStore")
if isinstance(store, str) and store and shutil.which(f"docker-credential-{store}") is None:
    data.pop("credsStore", None)
    changed = True

helpers = data.get("credHelpers")
if isinstance(helpers, dict):
    filtered = {
        reg: helper for reg, helper in helpers.items()
        if not helper or shutil.which(f"docker-credential-{helper}") is not None
    }
    if len(filtered) != len(helpers):
        data["credHelpers"] = filtered
        changed = True

if not changed:
    sys.exit(0)

out_dir.mkdir(parents=True, exist_ok=True)
(out_dir / "config.json").write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
for extra in ("contexts", "cli-plugins"):
    src_extra = src_dir / extra
    dst_extra = out_dir / extra
    if src_extra.exists() and not dst_extra.exists() and not dst_extra.is_symlink():
        dst_extra.symlink_to(src_extra)
print(out_dir)
PY
)"
  if [[ -n "$sanitized" ]]; then
    echo "Aviso: helper docker-credential-* configurado em ~/.docker/config.json não está no PATH; usando config anônimo temporário para imagens públicas." >&2
    export DOCKER_CONFIG="$sanitized"
  fi
}

run_compose() {
  local compose_cmd="$1"
  shift
  if [[ "$compose_cmd" == docker* ]]; then
    prepare_docker_config
  fi
  # shellcheck disable=SC2086
  $compose_cmd -f "$REPO_ROOT/compose.yml" --project-directory "$REPO_ROOT" "$@"
}

stop_stack() {
  local stopped=0
  if [[ -f "$RUNTIME_DIR/native.pids" ]]; then
    while read -r pid; do
      if [[ -n "$pid" ]] && kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null || true
        stopped=1
      fi
    done < "$RUNTIME_DIR/native.pids"
    rm -f "$RUNTIME_DIR/native.pids"
  fi
  if compose_cmd="$(detect_compose_cmd auto 2>/dev/null)"; then
    if run_compose "$compose_cmd" ps -q 2>/dev/null | grep -q .; then
      run_compose "$compose_cmd" down
      stopped=1
    fi
  fi
  if [[ "$stopped" -eq 0 ]]; then
    echo "Nenhum serviço Prometheus/Grafana em execução encontrado."
  else
    echo "Stack Prometheus/Grafana encerrado."
  fi
}

if [[ "$STOP_ONLY" -eq 1 ]]; then
  stop_stack
  exit 0
fi

resolve_mode() {
  case "$MODE" in
    native|docker|podman) echo "$MODE" ;;
    auto)
      if has_native_stack; then
        echo "native"
      elif detect_compose_cmd docker >/dev/null 2>&1; then
        echo "docker"
      elif detect_compose_cmd podman >/dev/null 2>&1; then
        echo "podman"
      else
        cat >&2 <<'EOF'
Nem Prometheus/Grafana nativos nem Docker/Podman Compose foram encontrados.
Instale uma das opções:
  - Arch Linux : make deps-observability   (ou make deps-docker)
  - Ubuntu     : make deps-docker          (ou ./scripts/install-deps.sh --with-observability)
  - NixOS      : nix develop               (inclui prometheus e grafana)
EOF
        exit 1
      fi
      ;;
    *)
      echo "Modo inválido: $MODE (use auto, native, docker ou podman)" >&2
      exit 2
      ;;
  esac
}

RESOLVED_MODE="$(resolve_mode)"

PROM_PID=""
GRAFANA_PID=""
DOCKER_STARTED=0

cleanup() {
  trap - EXIT INT TERM
  if [[ -n "$GRAFANA_PID" ]]; then kill "$GRAFANA_PID" 2>/dev/null || true; fi
  if [[ -n "$PROM_PID" ]]; then kill "$PROM_PID" 2>/dev/null || true; fi
  rm -f "$RUNTIME_DIR/native.pids"
  wait 2>/dev/null || true
}

start_native_services() {
  if ! command -v prometheus >/dev/null 2>&1; then
    echo "Dependência ausente: prometheus" >&2
    exit 1
  fi
  local grafana_bin grafana_home
  grafana_bin="$(find_grafana_bin)" || {
    echo "Dependência ausente: grafana / grafana-server" >&2
    exit 1
  }
  grafana_home="$(find_grafana_home "$grafana_bin")" || {
    echo "Não foi possível localizar conf/defaults.ini do Grafana. Defina GRAFANA_HOME." >&2
    exit 1
  }
  if command -v promtool >/dev/null 2>&1; then
    promtool check config "$REPO_ROOT/config/prometheus.yml" >/dev/null
  fi

  mkdir -p "$RUNTIME_DIR/prometheus" "$RUNTIME_DIR/grafana/data" \
    "$RUNTIME_DIR/grafana/log" "$RUNTIME_DIR/grafana/plugins" \
    "$RUNTIME_DIR/provisioning/dashboards" "$RUNTIME_DIR/provisioning/datasources"

  python3 - "$REPO_ROOT" "$RUNTIME_DIR" <<'PY'
from pathlib import Path
import json
import sys

root, runtime = map(Path, sys.argv[1:])
dashboard_path = json.dumps(str(root / "config/grafana/dashboards"))
(runtime / "provisioning/dashboards/monix.yml").write_text(
    "apiVersion: 1\nproviders:\n  - name: Monix\n    orgId: 1\n"
    "    folder: Monix\n    type: file\n    disableDeletion: true\n"
    "    updateIntervalSeconds: 10\n    allowUiUpdates: true\n"
    f"    options:\n      path: {dashboard_path}\n"
)
PY
  cp "$REPO_ROOT/config/grafana/provisioning/datasources/prometheus.yml" \
    "$RUNTIME_DIR/provisioning/datasources/prometheus.yml"

  prometheus \
    --config.file="$REPO_ROOT/config/prometheus.yml" \
    --storage.tsdb.path="$RUNTIME_DIR/prometheus" \
    --storage.tsdb.retention.time=15d \
    --web.listen-address=127.0.0.1:9090 \
    >"$RUNTIME_DIR/prometheus.log" 2>&1 &
  PROM_PID=$!

  local grafana_cmd=("$grafana_bin")
  if [[ "$(basename -- "$grafana_bin")" == "grafana" ]]; then
    grafana_cmd+=(server)
  fi

  GF_SERVER_HTTP_ADDR="${GRAFANA_HTTP_ADDR:-127.0.0.1}" \
  GF_SERVER_HTTP_PORT="${GRAFANA_HTTP_PORT:-3000}" \
  GF_PATHS_DATA="$RUNTIME_DIR/grafana/data" \
  GF_PATHS_LOGS="$RUNTIME_DIR/grafana/log" \
  GF_PATHS_PLUGINS="$RUNTIME_DIR/grafana/plugins" \
  GF_PATHS_PROVISIONING="$RUNTIME_DIR/provisioning" \
  GF_DASHBOARDS_DEFAULT_HOME_DASHBOARD_PATH="$REPO_ROOT/config/grafana/dashboards/monix-lab.json" \
  GF_AUTH_ANONYMOUS_ENABLED="${GF_AUTH_ANONYMOUS_ENABLED:-true}" \
  GF_SECURITY_ADMIN_USER="${GRAFANA_ADMIN_USER:-admin}" \
  GF_SECURITY_ADMIN_PASSWORD="${GRAFANA_ADMIN_PASSWORD:-monix-local-admin}" \
  "${grafana_cmd[@]}" \
    --homepath="$grafana_home" \
    --config="$REPO_ROOT/config/grafana/grafana.ini" \
    >"$RUNTIME_DIR/grafana.log" 2>&1 &
  GRAFANA_PID=$!

  printf '%s\n%s\n' "$PROM_PID" "$GRAFANA_PID" > "$RUNTIME_DIR/native.pids"
}

start_compose_services() {
  local compose_cmd
  compose_cmd="$(detect_compose_cmd "$RESOLVED_MODE")" || {
    echo "Compose ($RESOLVED_MODE) não encontrado." >&2
    exit 1
  }
  run_compose "$compose_cmd" up -d
  DOCKER_STARTED=1
}

run_telemetry() {
  local py
  py="$(command -v python3)"
  local cmd=("$py" -m telemetria --interval "$INTERVAL" --host "$HOST" --port "$PORT")
  if [[ "$NO_SUDO" -eq 0 && "$(id -u)" -ne 0 ]]; then
    sudo env PYTHONPATH="$REPO_ROOT/src" "${cmd[@]}"
  else
    PYTHONPATH="$REPO_ROOT/src" "${cmd[@]}"
  fi
}

print_urls() {
  local gf_addr="${GRAFANA_HTTP_ADDR:-127.0.0.1}"
  local gf_port="${GRAFANA_HTTP_PORT:-3000}"
  cat <<EOF
=== Monix Observability Stack ($RESOLVED_MODE) ===
  Grafana    : http://${gf_addr}:${gf_port}
               - Todos os computadores (Lab): http://${gf_addr}:${gf_port}/d/monix-lab
               - Um computador (Individual) : http://${gf_addr}:${gf_port}/d/monix-overview
  Prometheus : http://127.0.0.1:9090 (targets: config/targets/lab.yml)
  Telemetria : http://${HOST}:${PORT}/api/metrics  |  http://${HOST}:${PORT}/metrics
  Admin      : usuário ${GRAFANA_ADMIN_USER:-admin} | senha via GRAFANA_ADMIN_PASSWORD (padrão local: monix-local-admin)
EOF
}

if [[ "$RESOLVED_MODE" == "native" ]]; then
  trap cleanup EXIT
  trap 'exit 0' INT TERM
  start_native_services
  print_urls
  if [[ "$WITH_TELEMETRY" -eq 1 ]]; then
    echo "Iniciando telemetria eBPF (Ctrl+C encerra telemetria, Prometheus e Grafana)..."
    run_telemetry
  else
    echo "Logs locais em $RUNTIME_DIR/{prometheus,grafana}.log. Ctrl+C encerra ambos os serviços."
    wait -n "$PROM_PID" "$GRAFANA_PID"
  fi
else
  start_compose_services
  print_urls
  if [[ "$WITH_TELEMETRY" -eq 1 ]]; then
    echo "Containers ativos em segundo plano (use 'make stack-down' para pará-los)."
    echo "Iniciando telemetria eBPF (Ctrl+C encerra a telemetria)..."
    run_telemetry
  else
    echo "Stack iniciado em segundo plano. Execute 'make run' para iniciar o agente eBPF, ou 'make stack-down' para encerrar."
  fi
fi

#!/usr/bin/env bash
# Instala ou verifica dependências do Monix em Arch Linux, Ubuntu/Debian e NixOS.
set -euo pipefail

DRY_RUN=0
WITH_OBSERVABILITY=0
WITH_DOCKER=0
PRINT_DISTRO=0
OVERRIDE_DISTRO="${MONIX_DISTRO:-}"

usage() {
  cat <<'EOF'
Uso: ./scripts/install-deps.sh [opções]

Opções:
  --check, --dry-run      Mostra os comandos/pacotes sem alterar o sistema
  --print-distro          Imprime apenas a distro detectada (arch|ubuntu|nixos|unknown)
  --with-observability    Inclui Prometheus e Grafana nativos (quando disponíveis)
  --with-docker           Inclui Docker + Docker Compose para subir Prometheus/Grafana
  --distro <nome>         Força distro: arch | ubuntu | nixos
  -h, --help              Exibe esta ajuda
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --check|--dry-run) DRY_RUN=1 ;;
    --print-distro) PRINT_DISTRO=1 ;;
    --with-observability) WITH_OBSERVABILITY=1 ;;
    --with-docker) WITH_DOCKER=1 ;;
    --distro)
      shift
      OVERRIDE_DISTRO="${1:?Informe o nome da distro após --distro}"
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Opção desconhecida: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

detect_distro() {
  if [[ -n "$OVERRIDE_DISTRO" ]]; then
    echo "$OVERRIDE_DISTRO"
    return
  fi
  if [[ ! -r /etc/os-release ]]; then
    echo "unknown"
    return
  fi
  # shellcheck disable=SC1091
  source /etc/os-release
  local id="${ID:-}"
  local like="${ID_LIKE:-}"
  case "$id" in
    nixos) echo "nixos"; return ;;
    arch|garuda|manjaro|endeavouros|cachyos|artix) echo "arch"; return ;;
    ubuntu|debian|pop|linuxmint|elementary|zorin) echo "ubuntu"; return ;;
  esac
  if [[ " $like " == *" arch "* ]]; then
    echo "arch"
  elif [[ " $like " == *" ubuntu "* || " $like " == *" debian "* ]]; then
    echo "ubuntu"
  else
    echo "unknown"
  fi
}

run_cmd() {
  if [[ "$DRY_RUN" -eq 1 ]]; then
    printf '[dry-run] %s\n' "$*"
  else
    "$@"
  fi
}

DISTRO="$(detect_distro)"
if [[ "$PRINT_DISTRO" -eq 1 ]]; then
  echo "$DISTRO"
  exit 0
fi
SUDO=()
if [[ "$(id -u)" -ne 0 ]]; then
  SUDO=(sudo)
fi

echo "Distro detectada: $DISTRO (kernel $(uname -r), arch $(uname -m))"

case "$DISTRO" in
  arch)
    pkgs=(
      clang
      llvm
      gcc
      make
      pkgconf
      libbpf
      bpf
      libelf
      zlib
      python
      pam
      systemd-libs
      dbus
    )
    if [[ "$WITH_OBSERVABILITY" -eq 1 ]]; then
      pkgs+=(prometheus grafana)
    fi
    if [[ "$WITH_DOCKER" -eq 1 ]]; then
      pkgs+=(docker docker-compose)
    fi
    echo "Pacotes Arch Linux: ${pkgs[*]}"
    run_cmd "${SUDO[@]}" pacman -S --needed "${pkgs[@]}"
    if [[ "$WITH_DOCKER" -eq 1 ]]; then
      echo "Dica: habilite o daemon Docker com: sudo systemctl enable --now docker"
    fi
    ;;

  ubuntu)
    pkgs=(
      clang
      llvm
      gcc
      make
      pkg-config
      libbpf-dev
      libelf-dev
      zlib1g-dev
      python3
      libpam0g-dev
      libsystemd-dev
      dbus
      linux-tools-common
      linux-tools-generic
    )
    if [[ "$WITH_OBSERVABILITY" -eq 1 ]]; then
      pkgs+=(prometheus)
    fi
    if [[ "$WITH_DOCKER" -eq 1 ]]; then
      if command -v apt-cache >/dev/null 2>&1 && apt-cache show docker-compose-v2 >/dev/null 2>&1; then
        pkgs+=(docker.io docker-compose-v2)
      else
        pkgs+=(docker.io docker-compose)
      fi
    fi
    echo "Pacotes Ubuntu/Debian: ${pkgs[*]}"
    run_cmd "${SUDO[@]}" apt-get update
    run_cmd "${SUDO[@]}" apt-get install -y "${pkgs[@]}"

    kernel_tools="linux-tools-$(uname -r)"
    echo "Tentando instalar $kernel_tools (opcional; o build tem fallback nativo via libbpf se indisponível):"
    if [[ "$DRY_RUN" -eq 1 ]]; then
      printf '[dry-run] %s apt-get install -y %s || true\n' "${SUDO[*]}" "$kernel_tools"
    else
      "${SUDO[@]}" apt-get install -y "$kernel_tools" || \
        echo "Aviso: $kernel_tools indisponível para este kernel; o Makefile usará fallback via libbpf."
    fi

    if [[ "$WITH_OBSERVABILITY" -eq 1 ]]; then
      if command -v apt-cache >/dev/null 2>&1 && apt-cache show grafana >/dev/null 2>&1; then
        run_cmd "${SUDO[@]}" apt-get install -y grafana
      else
        cat <<'EOF'

Nota (Ubuntu/Debian): o pacote 'grafana' não vem nos repositórios padrão do Ubuntu.
Você tem duas opções:
  1. (Recomendado) Usar Docker/Podman Compose:
       ./scripts/install-deps.sh --with-docker
       make stack-docker
  2. Instalar Grafana nativo via repositório oficial da Grafana Labs:
       sudo apt-get install -y apt-transport-https software-properties-common wget
       sudo mkdir -p /etc/apt/keyrings/
       wget -q -O - https://apt.grafana.com/gpg.key | gpg --dearmor | sudo tee /etc/apt/keyrings/grafana.gpg > /dev/null
       echo "deb [signed-by=/etc/apt/keyrings/grafana.gpg] https://apt.grafana.com stable main" | sudo tee /etc/apt/sources.list.d/grafana.list
       sudo apt-get update && sudo apt-get install -y grafana
EOF
      fi
    fi
    ;;

  nixos)
    cat <<'EOF'
Em NixOS, as dependências são fornecidas declarativamente via Flakes ou nix-shell:
  - Ambiente completo (eBPF + controle PAM + Prometheus + Grafana):
      nix develop
  - Somente telemetria eBPF:
      nix develop 'path:.#telemetria'
      # ou: nix-shell src/telemetria/shell.nix
  - Somente controle de acesso PAM:
      nix develop 'path:.#controle'
      # ou: nix-shell src/controle/shell.nix
EOF
    ;;

  *)
    cat >&2 <<'EOF'
Distribuição não reconhecida automaticamente.
Use --distro arch | ubuntu | nixos, ou instale manualmente:
  - Compilação eBPF: clang (target bpf), llvm, gcc/cc, make, pkg-config, libbpf (headers + lib), elfutils, zlib, python3, bpftool (opcional)
  - Controle PAM: libpam (headers), libsystemd (headers), dbus
  - Observabilidade: prometheus + grafana nativos OU docker/podman compose
EOF
    exit 1
    ;;
esac

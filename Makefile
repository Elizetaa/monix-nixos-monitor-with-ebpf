# Monix — Makefile raiz multi-distro (NixOS, Arch Linux, Ubuntu/Debian).
INTERVAL ?= 2
HOST ?= 127.0.0.1
PORT ?= 9108
HOSTNAME_LABEL ?=
LAB ?= lab-01
HOST_ADDR ?=
STACK_MODE ?= auto
VALIDAR_ARGS ?=
SUDO := $(if $(filter 0,$(shell id -u)),,sudo)
PYTHON ?= $(shell command -v python3)

DISTRO := $(shell bash scripts/install-deps.sh --print-distro 2>/dev/null || echo unknown)

.DEFAULT_GOAL := help
.PHONY: help detect-os deps deps-observability deps-docker deps-dry-run \
        check build build-controle build-all test test-controle test-all \
        validate validate-ebpf run run-agent run-unprivileged \
        lab-list lab-add lab-remove lab-check \
        stack-up stack-docker stack-native stack-down up clean

help:
	@echo "Monix — Monitor de sistema eBPF + Grafana (NixOS, Arch Linux e Ubuntu)"
	@echo "Distro detectada: $(DISTRO) | Kernel: $$(uname -r)"
	@echo ""
	@echo "Preparação do ambiente:"
	@echo "  make detect-os          mostra distro, kernel, BTF e ferramentas disponíveis"
	@echo "  make deps               instala dependências de build (Arch/Ubuntu) ou orienta NixOS"
	@echo "  make deps-observability instala também Prometheus e Grafana nativos"
	@echo "  make deps-docker        instala dependências + Docker/Compose para o stack"
	@echo "  make deps-dry-run       mostra pacotes/comandos sem alterar o sistema"
	@echo "  make check              verifica ferramentas de compilação e BTF do kernel"
	@echo ""
	@echo "Build e testes:"
	@echo "  make build              compila coletores eBPF e loaders (src/telemetria)"
	@echo "  make build-controle     compila módulo PAM de controle de acesso (src/controle)"
	@echo "  make build-all          compila telemetria e controle"
	@echo "  make test               executa testes unitários da telemetria"
	@echo "  make test-controle      executa testes PAM e D-Bus do controle"
	@echo "  make test-all           executa todos os testes"
	@echo "  make validate           valida API HTTP, /metrics e encerramento sem root"
	@echo "  make validate-ebpf      valida attach real de eBPF (usa sudo)"
	@echo ""
	@echo "Execução e Grafana:"
	@echo "  make run                executa telemetria local com sudo (127.0.0.1:$(PORT))"
	@echo "  make run-agent          executa agente de rede em 0.0.0.0:$(PORT) para PCs do lab"
	@echo "  make run-unprivileged   executa telemetria sem sudo (sysfs + API + /metrics)"
	@echo "  make stack-up           sobe Prometheus + Grafana (auto: nativo ou Docker/Podman)"
	@echo "  make stack-docker       sobe Prometheus + Grafana via Docker/Podman Compose"
	@echo "  make stack-native       sobe Prometheus + Grafana instalados localmente"
	@echo "  make stack-down         encerra Prometheus + Grafana"
	@echo "  make up                 compila, sobe Prometheus + Grafana e inicia telemetria"
	@echo ""
	@echo "Laboratório (múltiplos computadores):"
	@echo "  make lab-list           lista computadores cadastrados em config/targets/lab.yml"
	@echo "  make lab-add HOST_ADDR=192.168.1.11 LAB=lab-01   adiciona PC ao Prometheus (auto-reload 15s)"
	@echo "  make lab-remove HOST_ADDR=192.168.1.11           remove PC da lista"
	@echo "  make lab-check          testa conectividade /healthz em todos os PCs do lab"
	@echo "  make clean              remove artefatos de compilação"

detect-os:
	@echo "Distro   : $(DISTRO)"
	@echo "Kernel   : $$(uname -r) ($$(uname -m))"
	@printf "BTF      : "; if [ -r /sys/kernel/btf/vmlinux ]; then echo "/sys/kernel/btf/vmlinux (OK)"; else echo "INDISPONÍVEL"; fi
	@for tool in clang gcc make pkg-config bpftool python3 prometheus grafana grafana-server docker podman nix; do \
		printf "%-9s: %s\n" "$$tool" "$$(command -v "$$tool" 2>/dev/null || echo ausente)"; \
	done
	@printf "libbpf   : "; pkg-config --modversion libbpf 2>/dev/null || echo ausente
	@printf "libsystemd: "; pkg-config --modversion libsystemd 2>/dev/null || echo ausente

deps:
	@bash scripts/install-deps.sh

deps-observability:
	@bash scripts/install-deps.sh --with-observability

deps-docker:
	@bash scripts/install-deps.sh --with-docker

deps-dry-run:
	@bash scripts/install-deps.sh --dry-run --with-observability

check:
	@$(MAKE) --no-print-directory -C src/telemetria check-native
	@echo "-- Verificando dependências de src/controle --"
	@pkg-config --exists libsystemd && echo "OK: libsystemd $$(pkg-config --modversion libsystemd)" || echo "AVISO: libsystemd ausente (necessário apenas para src/controle)"
	@command -v dbus-daemon >/dev/null 2>&1 && echo "OK: dbus-daemon -> $$(command -v dbus-daemon)" || echo "AVISO: dbus-daemon ausente (necessário apenas para testes de src/controle)"

build:
	@$(MAKE) --no-print-directory -C src/telemetria build

build-controle:
	@$(MAKE) --no-print-directory -C src/controle build

build-all: build build-controle

test:
	@$(MAKE) --no-print-directory -C src/telemetria test

test-controle:
	@$(MAKE) --no-print-directory -C src/controle test

test-all: test test-controle

validate: build
	@$(MAKE) --no-print-directory -C src/telemetria validate

validate-ebpf: build
	$(SUDO) "$(PYTHON)" src/telemetria/tests/validar_host.py --require-ebpf $(VALIDAR_ARGS)

run: build
	@$(MAKE) --no-print-directory -C src/telemetria run-sudo INTERVAL=$(INTERVAL) HOST=$(HOST) PORT=$(PORT) HOSTNAME_LABEL="$(HOSTNAME_LABEL)"

run-agent: build
	@$(MAKE) --no-print-directory -C src/telemetria run-sudo INTERVAL=$(INTERVAL) HOST=0.0.0.0 PORT=$(PORT) HOSTNAME_LABEL="$(HOSTNAME_LABEL)"

run-unprivileged: build
	@$(MAKE) --no-print-directory -C src/telemetria run INTERVAL=$(INTERVAL) HOST=$(HOST) PORT=$(PORT) HOSTNAME_LABEL="$(HOSTNAME_LABEL)"

lab-list:
	@$(PYTHON) scripts/lab-targets.sh list

lab-add:
	@if [ -z "$(HOST_ADDR)" ]; then \
		echo "Uso: make lab-add HOST_ADDR=\"192.168.1.11 192.168.1.12\" [LAB=lab-01]" >&2; exit 2; \
	fi
	@$(PYTHON) scripts/lab-targets.sh add $(HOST_ADDR) --lab "$(LAB)"

lab-remove:
	@if [ -z "$(HOST_ADDR)" ]; then \
		echo "Uso: make lab-remove HOST_ADDR=192.168.1.11" >&2; exit 2; \
	fi
	@$(PYTHON) scripts/lab-targets.sh remove $(HOST_ADDR)

lab-check:
	@$(PYTHON) scripts/lab-targets.sh check

stack-up:
	@bash scripts/start.sh --mode $(STACK_MODE)

stack-docker:
	@bash scripts/start.sh --mode docker

stack-native:
	@bash scripts/start.sh --mode native

stack-down:
	@bash scripts/start.sh --stop

up: build
	@bash scripts/start.sh --mode $(STACK_MODE) --with-telemetry --interval $(INTERVAL) --host $(HOST) --port $(PORT)

clean:
	@$(MAKE) --no-print-directory -C src/telemetria clean
	@$(MAKE) --no-print-directory -C src/controle clean

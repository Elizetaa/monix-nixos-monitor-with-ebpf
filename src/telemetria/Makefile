PYTHON ?= $(shell command -v python3)
CC ?= cc
CLANG ?= clang
PKG_CONFIG ?= pkg-config
BTF_FILE ?= /sys/kernel/btf/vmlinux
CFLAGS ?= -O2 -g -Wall -Wextra -Werror
LIBBPF_CFLAGS := $(shell $(PKG_CONFIG) --cflags libbpf 2>/dev/null)
LIBBPF_LIBS := $(shell $(PKG_CONFIG) --libs libbpf 2>/dev/null)
UNAME_M := $(shell uname -m)
BPF_ARCH := $(patsubst x86_64,x86,$(patsubst aarch64,arm64,$(patsubst arm%,arm,$(patsubst riscv64,riscv,$(patsubst ppc64%,powerpc,$(patsubst s390x,s390,$(patsubst loongarch64,loongarch,$(UNAME_M))))))))
MULTIARCH_INC := $(wildcard /usr/include/$(shell $(CC) -dumpmachine 2>/dev/null))
BPF_CFLAGS := -O2 -g -target bpf -D__TARGET_ARCH_$(BPF_ARCH) -fno-stack-protector -isystem build $(LIBBPF_CFLAGS) $(addprefix -idirafter ,$(MULTIARCH_INC))

# Descobre bpftool no PATH, sbin ou linux-tools do Ubuntu; sem ele usa fallback via libbpf.
BPFTOOL ?= $(shell \
	for candidate in "$$(command -v bpftool 2>/dev/null)" /usr/sbin/bpftool /sbin/bpftool \
		"/usr/lib/linux-tools-$$(uname -r)/bpftool" /usr/lib/linux-tools/*/bpftool; do \
		if [ -n "$$candidate" ] && [ -x "$$candidate" ] && "$$candidate" version >/dev/null 2>&1; then \
			printf '%s\n' "$$candidate"; break; \
		fi; \
	done)

INTERVAL ?= 2
HOST ?= 127.0.0.1
PORT ?= 9108
HOSTNAME_OPT := $(if $(HOSTNAME_LABEL),--hostname "$(HOSTNAME_LABEL)",)
SUDO := $(if $(filter 0,$(shell id -u)),,sudo)

.DEFAULT_GOAL := build
.PHONY: build check-native run run-sudo test validate clean
BPF_MODULES := cpu_usage memoria paginas io zonas drm filesystems
BPF_OBJECTS := $(addprefix build/,$(addsuffix .bpf.o,$(BPF_MODULES)))

build: build/cpu_usage build/observador $(BPF_OBJECTS)

check-native:
	@missing=0; \
	for cmd in "$(CLANG)" "$(CC)" "$(PKG_CONFIG)" "$(PYTHON)"; do \
		if ! command -v "$$cmd" >/dev/null 2>&1; then \
			echo "Dependência ausente: $$cmd" >&2; missing=1; \
		else \
			echo "OK: $$cmd -> $$(command -v "$$cmd")"; \
		fi; \
	done; \
	if ! $(PKG_CONFIG) --exists libbpf; then \
		echo "Dependência ausente: libbpf (pkg-config)" >&2; missing=1; \
	else \
		echo "OK: libbpf $$($(PKG_CONFIG) --modversion libbpf)"; \
	fi; \
	if [ ! -r "$(BTF_FILE)" ]; then \
		echo "BTF do kernel indisponível em $(BTF_FILE) (verifique CONFIG_DEBUG_INFO_BTF=y)" >&2; missing=1; \
	else \
		echo "OK: BTF em $(BTF_FILE)"; \
	fi; \
	if [ -n "$(BPFTOOL)" ]; then \
		echo "OK: bpftool -> $(BPFTOOL)"; \
	else \
		echo "INFO: bpftool ausente; build usará fallback nativo via libbpf (btf_dump_c)"; \
	fi; \
	if [ "$$missing" -ne 0 ]; then \
		echo "Dica: na raiz do repositório execute 'make deps' (ou ./scripts/install-deps.sh) para Arch/Ubuntu/NixOS." >&2; \
		exit 1; \
	fi

build/.dir:
	mkdir -p build
	touch $@

build/btf_dump_c: coletores/ebpf/btf_dump_c.c | build/.dir
	$(CC) $(CFLAGS) $(LIBBPF_CFLAGS) $< -o $@ $(LIBBPF_LIBS)

ifeq ($(strip $(BPFTOOL)),)
build/vmlinux.h: build/btf_dump_c | build/.dir
	./build/btf_dump_c $(BTF_FILE) > $@.tmp
	mv $@.tmp $@
else
build/vmlinux.h: | build/.dir
	$(BPFTOOL) btf dump file $(BTF_FILE) format c > $@.tmp
	mv $@.tmp $@
endif

build/%.bpf.o: coletores/ebpf/%.bpf.c build/vmlinux.h $(wildcard coletores/ebpf/*.bpf.h) coletores/ebpf/metricas.h
	$(CLANG) $(BPF_CFLAGS) -c $< -o $@

build/cpu_usage: coletores/ebpf/cpu_usage.c | build/.dir
	$(CC) $(CFLAGS) $(LIBBPF_CFLAGS) $< -o $@ $(LIBBPF_LIBS) -lm

build/observador: coletores/ebpf/observador.c coletores/ebpf/metricas.h | build/.dir
	$(CC) $(CFLAGS) $(LIBBPF_CFLAGS) $< -o $@ $(LIBBPF_LIBS) -lm

run:
	PYTHONPATH="$(abspath ..)" $(PYTHON) -m telemetria --interval $(INTERVAL) --host $(HOST) --port $(PORT) $(HOSTNAME_OPT)

run-sudo:
	$(SUDO) env PYTHONPATH="$(abspath ..)" "$(PYTHON)" -m telemetria --interval $(INTERVAL) --host $(HOST) --port $(PORT) $(HOSTNAME_OPT)

test:
	PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$(abspath ..)" $(PYTHON) -m unittest discover -s tests -v

validate:
	PYTHONDONTWRITEBYTECODE=1 $(PYTHON) tests/validar_host.py

clean:
	rm -rf build

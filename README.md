# Monix — monitor de sistema com eBPF e Grafana

Projeto de disciplina para explorar instrumentação do kernel Linux com eBPF,
suportando **NixOS, Arch Linux (e derivados) e Ubuntu/Debian**. O fluxo ativo é
**coletores → coordenador → HTTP (`GET /api/metrics` JSON e `GET /metrics` Prometheus) → Prometheus → Grafana**.
O código ativo fica em `src/telemetria/` (e `src/controle/` para controle de acesso PAM),
usando Python 3.11+ com biblioteca padrão e `libbpf`, sem dependências Python externas.
`src/generated/`, `src/ebpf/` e os laboratórios permanecem preservados e independentes.

## Instalação e execução (Arch Linux, Ubuntu e NixOS)

Na raiz do repositório há um `Makefile` unificado e o script `scripts/install-deps.sh`,
que detecta automaticamente a distribuição via `/etc/os-release`.

### 1. Instalar dependências

- **Arch Linux / Garuda / Manjaro / EndeavourOS:**
  ```sh
  make deps                   # build eBPF + módulo PAM (pacman)
  make deps-observability     # opcional: instala também prometheus e grafana nativos
  # ou, para usar Grafana/Prometheus em container:
  make deps-docker
  ```
- **Ubuntu / Debian:**
  ```sh
  make deps                   # build eBPF + módulo PAM (apt)
  make deps-docker            # recomendado no Ubuntu: Docker + Compose para Prometheus/Grafana
  # ou make deps-observability (instala prometheus via apt e orienta Grafana nativo)
  ```
- **NixOS:**
  ```sh
  nix develop                 # shell completo: eBPF + controle PAM + Prometheus + Grafana
  # ou somente telemetria:
  nix develop 'path:.#telemetria'       # ou nix-shell src/telemetria/shell.nix
  ```

> **Dica (`--dry-run`):** execute `make deps-dry-run` para inspecionar os pacotes da sua distro sem alterar o sistema, ou `make detect-os` para verificar kernel, BTF e ferramentas disponíveis.

### 2. Compilar e testar

```sh
make check          # verifica clang (BPF), cc, libbpf, BTF e libsystemd
make build          # compila loaders e 7 objetos .bpf.o (gera vmlinux.h via bpftool ou fallback libbpf)
make test           # testes unitários da telemetria, /metrics e integridade dos dashboards Grafana
make build-all      # compila telemetria + módulo PAM (src/controle)
make test-all       # executa todos os testes (telemetria + controle PAM/D-Bus)
```

### 3. Executar telemetria e Grafana

- **Tudo junto (compila, sobe Prometheus + Grafana e inicia a telemetria com `sudo`):**
  ```sh
  make up
  ```
- **Ou em terminais separados:**
  ```sh
  # Terminal 1 — Prometheus + Grafana (auto-detecta nativo ou Docker/Podman Compose):
  make stack-up        # ou explicitamente: make stack-native | make stack-docker

  # Terminal 2 — Agente eBPF (precisa de root/CAP_BPF para anexar os programas):
  make run             # equivale a: sudo env PYTHONPATH="$PWD/src" python3 -m telemetria --interval 2
  # Para testar apenas API/sysfs/Grafana sem root:
  make run-unprivileged
  ```
- **Endpoints locais:**
  - **Grafana:** `http://127.0.0.1:3000` (abre em **Monix — Laboratório (Todos os Computadores)**; clique em qualquer PC para abrir **Um Computador**; acesso de leitura habilitado em loopback, login admin configurável via `GRAFANA_ADMIN_USER` / `GRAFANA_ADMIN_PASSWORD`, padrão local `admin` / `monix-local-admin`)
  - **Prometheus:** `http://127.0.0.1:9090`
  - **JSON snapshot:** `curl -s http://127.0.0.1:9108/api/metrics | python3 -m json.tool`
  - **Exposição Prometheus:** `curl -s http://127.0.0.1:9108/metrics`
  - **Encerrar stack:** `make stack-down`

## Uso em Laboratório (Vários Computadores)

O Monix suporta um **servidor central** (rodando Prometheus + Grafana) coletando
vários **computadores clientes** no laboratório (Arch, Ubuntu ou NixOS).

1. **Em cada computador do laboratório (clientes):**
   ```sh
   make deps && make build
   # Executa o agente ouvindo na rede (0.0.0.0:9108); opcionalmente fixe o nome lógico:
   make run-agent HOSTNAME_LABEL=lab01-pc01
   ```
   Para iniciar automaticamente com o sistema, use o template systemd em
   `deploy/monix-telemetria.service` (restrinja a porta TCP `9108` no firewall apenas ao IP do servidor Prometheus).

2. **No servidor central (Prometheus + Grafana):**
   Cadastre os PCs do laboratório em `config/targets/lab.yml` (o Prometheus recarrega
   automaticamente a cada **15 segundos**, sem precisar reiniciar):
   ```sh
   make lab-add HOST_ADDR="192.168.10.11 192.168.10.12 192.168.10.13" LAB=lab-01
   make lab-list       # lista os PCs cadastrados
   make lab-check      # testa /healthz em todos os PCs
   make lab-remove HOST_ADDR=192.168.10.13
   ```
   Para acessar o Grafana de outra máquina da rede do laboratório:
   ```sh
   GRAFANA_HTTP_ADDR=0.0.0.0 make stack-up
   ```

## Dashboards Grafana (Todos os Computadores + Um Computador)

Os dashboards são provisionados automaticamente em `config/grafana/dashboards/` na pasta **Monix**:

| Dashboard | UID | Conteúdo |
| --- | --- | --- |
| **Monix — Laboratório (Todos os Computadores)** | `monix-lab` | Painel inicial da frota: PCs online/offline, médias/picos do lab, **tabela clicável** com todos os computadores (clique no nome de um PC para abrir sua visão individual), gráficos comparativos, rankings e seções expansíveis por subsistema |
| **Monix — Um Computador (Visão Geral)** | `monix-overview` | Visão de **um único computador** (seletor `Computador` no topo): principais métricas (CPU %, RAM %, Disco Máx %, Temp Máx °C, GPU %, Coletores Ativos + tendências), **6 seções colapsáveis** inline e atalhos para vistas dedicadas |
| **Monix — CPU** | `monix-cpu` | Uso total e por núcleo (`sched_switch`) de um PC, filtro `$core` e ranking por núcleo |
| **Monix — Memória & Páginas** | `monix-memory` | Breakdown da RAM (`si_meminfo`/`si_mem_available`), taxa de páginas alocadas/liberadas (`mm_page_*`) e volume equivalente em B/s |
| **Monix — Armazenamento & Block I/O** | `monix-storage-io` | Throughput (B/s), IOPS, latência média (ms), erros e perdas BPF por `$device`, ocupação de filesystems (`fd_statfs`) por `$mountpoint` e inventário bruto de blocos |
| **Monix — Térmica & GPU** | `monix-thermal-gpu` | Zonas térmicas eBPF + idade do último evento, sensores `hwmon` por `$chip`, utilização/temperatura/ventoinhas DRM & NVIDIA e taxa de jobs do escalonador DRM (`gpu_sched`) |

## Requisitos de build e kernel

Build exige `clang` com backend BPF, compilador C (`gcc`/`cc`), `make`, `pkg-config`,
`libbpf` (headers + biblioteca), `elfutils`, `zlib` e Python 3.11+. O `bpftool` é usado
quando instalado; se estiver ausente (comum em kernels customizados/HWE no Ubuntu ou Arch
sem o pacote `bpf`), o Makefile compila automaticamente `build/btf_dump_c` com `libbpf`
para gerar `build/vmlinux.h` a partir de `/sys/kernel/btf/vmlinux`.

Execução com eBPF exige root ou capacidades adequadas, BTF em `/sys/kernel/btf/vmlinux`,
suporte a BPF, raw tracepoints e trampolins BPF/fexit. Hooks ausentes ou incompatíveis
são sinalizados por categoria, sem fallback silencioso. DRM depende de driver com
`gpu_sched` (`drm_sched_job_queue/run/done`). `nvidia-smi` é opcional e vem do driver do host.

Opções do agente: `--interval`, `--host`, `--port`, `--helper /caminho/cpu_usage` e
`--observer-helper /caminho/observador`. Os objetos `.bpf.o` ficam ao lado dos
loaders. Ctrl+C/SIGTERM fecha servidor, worker, processos e links BPF; não há
objetos pinados. `make clean` remove os builds de `src/telemetria` e `src/controle`.

## Fontes das métricas

| Categoria / métrica | Fonte |
| --- | --- |
| `cpu`: uso total e por núcleo | eBPF, `sched_switch` |
| `memory`: RAM total, livre, disponível, compartilhada e buffers | eBPF, fexit de `si_meminfo` e `si_mem_available` |
| `memory_usage`: RAM usada e uso % | Derivação dos dados BPF: total − disponível |
| `memory_events`: páginas alocadas/liberadas | eBPF, eventos `mm_page_*`; atividade, não RSS nem RAM usada |
| `block_io`: emissões, bytes concluídos, erros e latência média | eBPF, `block_rq_issue/complete`, por dispositivo e leitura/escrita |
| `filesystems`: espaço total/livre/disponível/usado e uso % | eBPF, fexit de `fd_statfs`; montagens enumeradas por procfs |
| `temperature_zones`: temperaturas das zonas térmicas | eBPF, `thermal_temperature`, com idade e disponibilidade por zona |
| `gpu_events`: jobs enfileirados, executados e concluídos | eBPF, eventos DRM; **não equivale a uso global em %** |
| `storage`: inventário e capacidade bruta de blocos/partições | sysfs; não atribui espaço livre a disco bruto |
| `gpu`: identificação, uso %, temperatura e fan RPM | DRM/sysfs/hwmon, conforme driver |
| `gpu_nvidia`: identificação, uso %, temperatura e fan % | Ferramenta externa `nvidia-smi`, separada de sysfs |
| `temperature`: demais sensores identificados | hwmon/sysfs, sem inferir temperatura ambiente |

Para amostrar memória, o loader lê `/proc/meminfo` **somente como disparo** das
funções instrumentadas e descarta o texto. Para filesystems, chama `fstatfs`
e descarta a estrutura recebida em espaço de usuário. Em ambos os casos os
valores publicados vêm exclusivamente dos mapas BPF.
Detalhes, mapas e limites: [coletores eBPF](src/telemetria/coletores/ebpf/README.md).

Cada categoria tem `source`, `status`, `data`, `error`. Leituras ausentes ficam
`null` (e não são fabricadas como zero no `/metrics` Prometheus); estados:
`available`, `partial`, `unavailable`, `pending`, `error`. HTTP retorna 503 antes
do primeiro snapshot e 200 depois, inclusive com falhas explicadas no JSON.

## Validação

```sh
make validate       # API JSON, /metrics Prometheus e SIGTERM (relata falta de privilégios)
make validate-ebpf  # exige attach real de CPU, memória, páginas, I/O e filesystems (usa sudo)
```

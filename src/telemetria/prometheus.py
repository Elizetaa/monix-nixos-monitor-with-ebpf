"""Renderiza o snapshot em RAM no formato texto do Prometheus (0.0.4), só com stdlib."""
from datetime import datetime
import math

STATE_CODES = {
    "available": 1,
    "partial": 2,
    "pending": 3,
    "unavailable": 4,
    "error": 5,
}

FAMILIES = {
    "monix_scrape_interval_seconds": ("gauge", "Intervalo configurado entre ciclos de coleta, em segundos."),
    "monix_snapshot_timestamp_seconds": ("gauge", "Instante Unix do último snapshot publicado."),
    "monix_collector_available": ("gauge", "1 quando a categoria está available ou partial; 0 caso contrário."),
    "monix_collector_state_code": ("gauge", "Estado da categoria (1=available, 2=partial, 3=pending, 4=unavailable, 5=error)."),
    "monix_cpu_usage_percent": ("gauge", "Uso total de CPU medido via eBPF sched_switch (%)."),
    "monix_cpu_core_usage_percent": ("gauge", "Uso de CPU por núcleo medido via eBPF sched_switch (%)."),
    "monix_cpu_cores_online": ("gauge", "Quantidade de núcleos com amostra válida no ciclo."),
    "monix_memory_total_bytes": ("gauge", "Memória RAM total reportada via eBPF si_meminfo (bytes)."),
    "monix_memory_free_bytes": ("gauge", "Memória RAM livre reportada via eBPF si_meminfo (bytes)."),
    "monix_memory_available_bytes": ("gauge", "Memória RAM disponível reportada via eBPF si_mem_available (bytes)."),
    "monix_memory_shared_bytes": ("gauge", "Memória RAM compartilhada reportada via eBPF si_meminfo (bytes)."),
    "monix_memory_buffer_bytes": ("gauge", "Memória RAM em buffers reportada via eBPF si_meminfo (bytes)."),
    "monix_memory_used_bytes": ("gauge", "Memória RAM usada derivada de total menos disponível (bytes)."),
    "monix_memory_usage_percent": ("gauge", "Percentual de uso de RAM derivado dos dados eBPF (%)."),
    "monix_memory_pages_allocated_total": ("counter", "Total cumulativo de páginas alocadas via eBPF mm_page_alloc."),
    "monix_memory_pages_freed_total": ("counter", "Total cumulativo de páginas liberadas via eBPF mm_page_free*."),
    "monix_memory_page_size_bytes": ("gauge", "Tamanho da página de memória do kernel (bytes)."),
    "monix_block_io_lost_events_total": ("counter", "Total cumulativo de eventos de I/O perdidos por limite de mapa BPF."),
    "monix_block_io_issued_total": ("counter", "Total cumulativo de requisições de bloco emitidas (eBPF block_rq_issue)."),
    "monix_block_io_completions_total": ("counter", "Total cumulativo de eventos de conclusão de bloco (eBPF block_rq_complete)."),
    "monix_block_io_completed_bytes_total": ("counter", "Total cumulativo de bytes concluídos em block I/O."),
    "monix_block_io_errors_total": ("counter", "Total cumulativo de conclusões de block I/O com erro."),
    "monix_block_io_latency_samples_total": ("counter", "Total cumulativo de amostras completas de latência de block I/O."),
    "monix_block_io_mean_latency_ms": ("gauge", "Latência média cumulativa de block I/O da última emissão à conclusão (ms)."),
    "monix_filesystem_total_bytes": ("gauge", "Capacidade total do filesystem medida via eBPF fd_statfs (bytes)."),
    "monix_filesystem_free_bytes": ("gauge", "Espaço livre do filesystem medido via eBPF fd_statfs (bytes)."),
    "monix_filesystem_available_bytes": ("gauge", "Espaço disponível para usuários no filesystem via eBPF fd_statfs (bytes)."),
    "monix_filesystem_used_bytes": ("gauge", "Espaço usado no filesystem via eBPF fd_statfs (bytes)."),
    "monix_filesystem_usage_percent": ("gauge", "Percentual de uso do filesystem via eBPF fd_statfs (%)."),
    "monix_storage_block_capacity_bytes": ("gauge", "Capacidade bruta de dispositivo de bloco ou partição via sysfs (bytes)."),
    "monix_thermal_zone_temperature_celsius": ("gauge", "Temperatura da zona térmica capturada via eBPF thermal_temperature (°C)."),
    "monix_thermal_zone_age_seconds": ("gauge", "Idade do último evento térmico recebido pelo eBPF (s)."),
    "monix_hwmon_temperature_celsius": ("gauge", "Temperatura de sensor hwmon via sysfs (°C)."),
    "monix_gpu_usage_percent": ("gauge", "Percentual de uso da GPU exposto pelo driver DRM/sysfs (%)."),
    "monix_gpu_temperature_celsius": ("gauge", "Temperatura da GPU exposta via DRM/hwmon (°C)."),
    "monix_gpu_fan_rpm": ("gauge", "Velocidade da ventoinha da GPU via DRM/hwmon (RPM)."),
    "monix_gpu_nvidia_usage_percent": ("gauge", "Percentual de uso da GPU NVIDIA via nvidia-smi (%)."),
    "monix_gpu_nvidia_temperature_celsius": ("gauge", "Temperatura da GPU NVIDIA via nvidia-smi (°C)."),
    "monix_gpu_nvidia_fan_percent": ("gauge", "Velocidade da ventoinha da GPU NVIDIA via nvidia-smi (%)."),
    "monix_gpu_drm_jobs_queued_total": ("counter", "Total cumulativo de jobs enfileirados no escalonador DRM (eBPF)."),
    "monix_gpu_drm_jobs_run_total": ("counter", "Total cumulativo de jobs iniciados no escalonador DRM (eBPF)."),
    "monix_gpu_drm_jobs_done_total": ("counter", "Total cumulativo de jobs concluídos no escalonador DRM (eBPF)."),
}


def _escape_label(value):
    text = "" if value is None else str(value)
    return text.replace("\\", "\\\\").replace("\n", "\\n").replace('"', '\\"')


def _format_labels(labels):
    if not labels:
        return ""
    pairs = ",".join(f'{key}="{_escape_label(val)}"' for key, val in labels.items())
    return "{" + pairs + "}"


def _format_number(value):
    if type(value) is bool or not isinstance(value, (int, float)):
        return None
    if isinstance(value, float):
        if not math.isfinite(value):
            return None
        return repr(value)
    return str(value)


def render_prometheus(snapshot):
    """Converte um snapshot dicionário da telemetria em texto Prometheus 0.0.4."""
    samples = {}

    def emit(name, value, labels):
        rendered = _format_number(value)
        if rendered is None:
            return
        samples.setdefault(name, []).append(f"{name}{_format_labels(labels)} {rendered}")

    hostname = str(snapshot.get("hostname") or "unknown")
    base = {"hostname": hostname}

    emit("monix_scrape_interval_seconds", snapshot.get("interval_seconds"), base)
    ts = snapshot.get("timestamp")
    if isinstance(ts, str):
        try:
            emit("monix_snapshot_timestamp_seconds", datetime.fromisoformat(ts).timestamp(), base)
        except ValueError:
            pass

    for key, reading in snapshot.items():
        if not isinstance(reading, dict) or "status" not in reading or "source" not in reading:
            continue
        status = str(reading["status"])
        labels = {"hostname": hostname, "category": key, "source": str(reading["source"])}
        emit("monix_collector_available", 1 if status in ("available", "partial") else 0, labels)
        if status in STATE_CODES:
            emit("monix_collector_state_code", STATE_CODES[status], labels)

    # Mapa device_id ("major:minor") -> nome do dispositivo de bloco (ex.: nvme0n1)
    block_names = {}
    storage = snapshot.get("storage")
    if isinstance(storage, dict) and isinstance(storage.get("data"), dict):
        for block in storage["data"].get("blocks") or []:
            if not isinstance(block, dict):
                continue
            dev_name = block.get("device") or ""
            dev_id = block.get("device_id") or ""
            if dev_id and dev_name:
                block_names[dev_id] = dev_name
            cap = block.get("capacity_bytes")
            if isinstance(cap, dict):
                emit(
                    "monix_storage_block_capacity_bytes",
                    cap.get("data"),
                    {
                        "hostname": hostname,
                        "device": dev_name,
                        "device_id": dev_id,
                        "partition": "true" if block.get("partition") else "false",
                        "model": block.get("model") or "",
                    },
                )

    # CPU (eBPF sched_switch)
    cpu = snapshot.get("cpu")
    if isinstance(cpu, dict) and isinstance(cpu.get("data"), dict):
        cpu_data = cpu["data"]
        emit("monix_cpu_usage_percent", cpu_data.get("usage_percent"), base)
        cores = cpu_data.get("cores")
        if isinstance(cores, dict):
            emit("monix_cpu_cores_online", len(cores), base)
            for core_id, usage in sorted(cores.items(), key=lambda item: int(item[0]) if str(item[0]).isdigit() else str(item[0])):
                emit("monix_cpu_core_usage_percent", usage, {"hostname": hostname, "core": str(core_id)})

    # Memória (eBPF si_meminfo / si_mem_available + derivada)
    memory = snapshot.get("memory")
    if isinstance(memory, dict) and isinstance(memory.get("data"), dict):
        mem = memory["data"]
        emit("monix_memory_total_bytes", mem.get("total_bytes"), base)
        emit("monix_memory_free_bytes", mem.get("free_bytes"), base)
        emit("monix_memory_available_bytes", mem.get("available_bytes"), base)
        emit("monix_memory_shared_bytes", mem.get("shared_bytes"), base)
        emit("monix_memory_buffer_bytes", mem.get("buffer_bytes"), base)

    mem_usage = snapshot.get("memory_usage")
    if isinstance(mem_usage, dict) and isinstance(mem_usage.get("data"), dict):
        mu = mem_usage["data"]
        emit("monix_memory_used_bytes", mu.get("used_bytes"), base)
        emit("monix_memory_usage_percent", mu.get("usage_percent"), base)

    mem_events = snapshot.get("memory_events")
    if isinstance(mem_events, dict) and isinstance(mem_events.get("data"), dict):
        me = mem_events["data"]
        emit("monix_memory_pages_allocated_total", me.get("allocated_pages"), base)
        emit("monix_memory_pages_freed_total", me.get("freed_pages"), base)
        emit("monix_memory_page_size_bytes", me.get("page_size_bytes"), base)

    # Block I/O (eBPF block_rq_issue/complete)
    block_io = snapshot.get("block_io")
    if isinstance(block_io, dict) and isinstance(block_io.get("data"), dict):
        io_data = block_io["data"]
        emit("monix_block_io_lost_events_total", io_data.get("lost_events"), base)
        for entry in io_data.get("devices") or []:
            if not isinstance(entry, dict):
                continue
            dev_id = str(entry.get("device_id") or "")
            labels = {
                "hostname": hostname,
                "device_id": dev_id,
                "device": block_names.get(dev_id, dev_id),
                "operation": str(entry.get("operation") or ""),
            }
            emit("monix_block_io_issued_total", entry.get("issued"), labels)
            emit("monix_block_io_completions_total", entry.get("completion_events"), labels)
            emit("monix_block_io_completed_bytes_total", entry.get("completed_bytes"), labels)
            emit("monix_block_io_errors_total", entry.get("errors"), labels)
            emit("monix_block_io_latency_samples_total", entry.get("latency_samples"), labels)
            emit("monix_block_io_mean_latency_ms", entry.get("mean_latency_ms"), labels)

    # Filesystems (eBPF fd_statfs)
    filesystems = snapshot.get("filesystems")
    if isinstance(filesystems, dict) and isinstance(filesystems.get("data"), list):
        for fs in filesystems["data"]:
            if not isinstance(fs, dict) or not isinstance(fs.get("data"), dict):
                continue
            labels = {
                "hostname": hostname,
                "device": str(fs.get("device") or ""),
                "mountpoint": str(fs.get("mountpoint") or ""),
                "fstype": str(fs.get("fstype") or ""),
            }
            fs_data = fs["data"]
            emit("monix_filesystem_total_bytes", fs_data.get("total_bytes"), labels)
            emit("monix_filesystem_free_bytes", fs_data.get("free_bytes"), labels)
            emit("monix_filesystem_available_bytes", fs_data.get("available_bytes"), labels)
            emit("monix_filesystem_used_bytes", fs_data.get("used_bytes"), labels)
            emit("monix_filesystem_usage_percent", fs_data.get("usage_percent"), labels)

    # Zonas térmicas (eBPF thermal_temperature)
    zones = snapshot.get("temperature_zones")
    if isinstance(zones, dict) and isinstance(zones.get("data"), list):
        for zone in zones["data"]:
            if not isinstance(zone, dict):
                continue
            labels = {
                "hostname": hostname,
                "zone_id": str(zone.get("id") if zone.get("id") is not None else ""),
                "zone_type": str(zone.get("type") or ""),
            }
            emit("monix_thermal_zone_temperature_celsius", zone.get("temperature_celsius"), labels)
            emit("monix_thermal_zone_age_seconds", zone.get("age_seconds"), labels)

    # Sensores hwmon (sysfs)
    temperature = snapshot.get("temperature")
    if isinstance(temperature, dict) and isinstance(temperature.get("data"), list):
        for sensor in temperature["data"]:
            if not isinstance(sensor, dict):
                continue
            labels = {
                "hostname": hostname,
                "chip": str(sensor.get("chip") or ""),
                "sensor": str(sensor.get("sensor") or ""),
                "label": str(sensor.get("label") or ""),
            }
            emit("monix_hwmon_temperature_celsius", sensor.get("data"), labels)

    # GPU DRM/sysfs
    gpu = snapshot.get("gpu")
    if isinstance(gpu, dict) and isinstance(gpu.get("data"), list):
        for dev in gpu["data"]:
            if not isinstance(dev, dict):
                continue
            gpu_labels = {
                "hostname": hostname,
                "card": str(dev.get("id") or ""),
                "pci_address": str(dev.get("pci_address") or ""),
                "vendor": str(dev.get("vendor") or "unknown"),
                "name": str(dev.get("name") or dev.get("id") or ""),
            }
            usage = dev.get("usage_percent")
            if isinstance(usage, dict):
                emit("monix_gpu_usage_percent", usage.get("data"), gpu_labels)
            for temp in dev.get("temperatures_celsius") or []:
                if isinstance(temp, dict):
                    emit("monix_gpu_temperature_celsius", temp.get("data"),
                         {**gpu_labels, "label": str(temp.get("label") or "")})
            for fan in dev.get("fans_rpm") or []:
                if isinstance(fan, dict):
                    emit("monix_gpu_fan_rpm", fan.get("data"),
                         {**gpu_labels, "sensor": str(fan.get("sensor") or "")})

    # GPU NVIDIA (nvidia-smi)
    gpu_nvidia = snapshot.get("gpu_nvidia")
    if isinstance(gpu_nvidia, dict) and isinstance(gpu_nvidia.get("data"), list):
        for dev in gpu_nvidia["data"]:
            if not isinstance(dev, dict):
                continue
            nv_labels = {
                "hostname": hostname,
                "pci_address": str(dev.get("pci_address") or ""),
                "name": str(dev.get("name") or ""),
            }
            if isinstance(dev.get("usage_percent"), dict):
                emit("monix_gpu_nvidia_usage_percent", dev["usage_percent"].get("data"), nv_labels)
            if isinstance(dev.get("temperature_celsius"), dict):
                emit("monix_gpu_nvidia_temperature_celsius", dev["temperature_celsius"].get("data"), nv_labels)
            if isinstance(dev.get("fan_percent"), dict):
                emit("monix_gpu_nvidia_fan_percent", dev["fan_percent"].get("data"), nv_labels)

    # Eventos DRM (eBPF gpu_sched)
    gpu_events = snapshot.get("gpu_events")
    if isinstance(gpu_events, dict) and isinstance(gpu_events.get("data"), dict):
        ge = gpu_events["data"]
        emit("monix_gpu_drm_jobs_queued_total", ge.get("queued"), base)
        emit("monix_gpu_drm_jobs_run_total", ge.get("run"), base)
        emit("monix_gpu_drm_jobs_done_total", ge.get("done"), base)

    lines = []
    for metric_name, (metric_type, help_text) in FAMILIES.items():
        series = samples.get(metric_name)
        if not series:
            continue
        lines.append(f"# HELP {metric_name} {help_text}")
        lines.append(f"# TYPE {metric_name} {metric_type}")
        lines.extend(series)
    return ("\n".join(lines) + "\n").encode("utf-8")

#!/usr/bin/env python3
"""Gerencia computadores do laboratório em config/targets/lab.yml (Prometheus file_sd).

Sem dependências externas: lê/grava YAML simples compatível com file_sd_configs.
Alterações são recarregadas automaticamente pelo Prometheus a cada 15 segundos.
"""
import argparse
from pathlib import Path
import re
import sys
from urllib.error import URLError
from urllib.request import urlopen

DEFAULT_FILE = Path(__file__).resolve().parents[1] / "config/targets/lab.yml"
DEFAULT_PORT = 9108


def normalize_target(raw):
    value = raw.strip()
    if not value:
        raise ValueError("Endereço vazio")
    if value.startswith(("http://", "https://")):
        value = value.split("://", 1)[1].split("/", 1)[0]
    if value.startswith("["):
        # IPv6: [::1] ou [::1]:9108
        if "]:" not in value:
            value = f"{value}:{DEFAULT_PORT}"
    elif ":" not in value:
        value = f"{value}:{DEFAULT_PORT}"
    return value


def unquote(text):
    text = text.strip()
    if len(text) >= 2 and text[0] == text[-1] and text[0] in ("'", '"'):
        return text[1:-1]
    return text


def load_groups(path):
    if not path.exists():
        return []
    groups = []
    current = None
    section = None
    for raw_line in path.read_text(encoding="utf-8").splitlines():
        stripped = raw_line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if stripped.startswith("- targets:"):
            current = {"targets": [], "labels": {}}
            groups.append(current)
            section = "targets"
            inline = stripped[len("- targets:"):].strip()
            if inline.startswith("[") and inline.endswith("]"):
                for item in inline[1:-1].split(","):
                    item = unquote(item)
                    if item:
                        current["targets"].append(item)
            continue
        if current is None:
            continue
        if stripped == "labels:" or stripped.startswith("labels:"):
            section = "labels"
            continue
        if section == "targets" and stripped.startswith("- "):
            target = unquote(stripped[2:])
            if target:
                current["targets"].append(target)
        elif section == "labels" and ":" in stripped:
            key, val = stripped.split(":", 1)
            current["labels"][key.strip()] = unquote(val)
    return groups


def save_groups(path, groups):
    path.parent.mkdir(parents=True, exist_ok=True)
    lines = [
        "# Computadores do laboratório monitorados pelo Prometheus.",
        "# Alterações aqui são recarregadas automaticamente a cada 15s (sem reiniciar o Prometheus).",
        "# Use também: make lab-add HOST_ADDR=192.168.1.11:9108 LAB=lab-01",
    ]
    for group in groups:
        if not group["targets"]:
            continue
        lines.append("- targets:")
        for target in group["targets"]:
            lines.append(f"    - {target}")
        if group["labels"]:
            lines.append("  labels:")
            for key, val in sorted(group["labels"].items()):
                safe = val if re.fullmatch(r"[A-Za-z0-9._-]+", val) else f'"{val}"'
                lines.append(f"    {key}: {safe}")
    if len(lines) == 3:
        lines.append("[]")
    path.write_text("\n".join(lines) + "\n", encoding="utf-8")


def cmd_list(path):
    groups = load_groups(path)
    total = 0
    for group in groups:
        lab = group["labels"].get("lab", "(sem lab)")
        for target in group["targets"]:
            print(f"{lab:<16} {target}")
            total += 1
    if total == 0:
        print("(nenhum computador configurado)")


def cmd_add(path, hosts, lab):
    groups = load_groups(path)
    normalized = [normalize_target(h) for h in hosts]
    # Remove duplicatas de outros grupos caso o usuário esteja movendo um host de lab
    for group in groups:
        group["targets"] = [t for t in group["targets"] if t not in normalized]
    groups = [g for g in groups if g["targets"]]

    target_group = next((g for g in groups if g["labels"].get("lab") == lab), None)
    if target_group is None:
        target_group = {"targets": [], "labels": {"lab": lab}}
        groups.append(target_group)
    for host in normalized:
        if host not in target_group["targets"]:
            target_group["targets"].append(host)
    save_groups(path, groups)
    print(f"Adicionado(s) em lab '{lab}': {', '.join(normalized)}")


def cmd_remove(path, hosts):
    groups = load_groups(path)
    normalized = {normalize_target(h) for h in hosts}
    removed = []
    for group in groups:
        kept = []
        for target in group["targets"]:
            if target in normalized:
                removed.append(target)
            else:
                kept.append(target)
        group["targets"] = kept
    groups = [g for g in groups if g["targets"]]
    save_groups(path, groups)
    if removed:
        print(f"Removido(s): {', '.join(removed)}")
    else:
        print("Nenhum dos endereços informados estava cadastrado.")


def cmd_check(path, timeout):
    groups = load_groups(path)
    online = 0
    total = 0
    for group in groups:
        lab = group["labels"].get("lab", "-")
        for target in group["targets"]:
            total += 1
            try:
                with urlopen(f"http://{target}/healthz", timeout=timeout) as resp:
                    status = "ONLINE" if resp.status == 200 else f"HTTP {resp.status}"
                    if resp.status == 200:
                        online += 1
            except URLError as exc:
                status = f"OFFLINE ({exc.reason})"
            except OSError as exc:
                status = f"OFFLINE ({exc})"
            print(f"{lab:<16} {target:<28} {status}")
    print(f"Resumo: {online}/{total} computador(es) respondendo em /healthz.")
    return 0 if total == 0 or online > 0 else 1


def main():
    parser = argparse.ArgumentParser(description="Gerencia os computadores monitorados no laboratório.")
    parser.add_argument("--file", type=Path, default=DEFAULT_FILE, help="Arquivo YAML de targets")
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("list", help="Lista os computadores cadastrados")

    p_add = sub.add_parser("add", help="Adiciona um ou mais computadores")
    p_add.add_argument("hosts", nargs="+", help="IP ou hostname (porta padrão: 9108)")
    p_add.add_argument("--lab", default="lab-01", help="Nome do laboratório/sala (padrão: lab-01)")

    p_rm = sub.add_parser("remove", help="Remove um ou mais computadores")
    p_rm.add_argument("hosts", nargs="+", help="IP ou hostname a remover")

    p_chk = sub.add_parser("check", help="Testa /healthz em todos os computadores cadastrados")
    p_chk.add_argument("--timeout", type=float, default=2.0)

    args = parser.parse_args()
    if args.command == "list":
        cmd_list(args.file)
    elif args.command == "add":
        cmd_add(args.file, args.hosts, args.lab)
    elif args.command == "remove":
        cmd_remove(args.file, args.hosts)
    elif args.command == "check":
        raise SystemExit(cmd_check(args.file, args.timeout))


if __name__ == "__main__":
    main()

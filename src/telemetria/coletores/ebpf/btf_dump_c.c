/* Gera vmlinux.h a partir do BTF do kernel usando libbpf (fallback para bpftool). */
#include <bpf/btf.h>
#include <bpf/libbpf.h>
#include <bpf/libbpf_version.h>
#include <errno.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

static void dump_printf(void *ctx, const char *fmt, va_list args)
{
    FILE *out = ctx ? (FILE *)ctx : stdout;
    vfprintf(out, fmt, args);
}

int main(int argc, char **argv)
{
    const char *btf_path = argc > 1 ? argv[1] : "/sys/kernel/btf/vmlinux";
    struct btf *btf = btf__parse(btf_path, NULL);
    if (!btf) {
        fprintf(stderr, "Erro ao abrir BTF em %s: %s\n", btf_path, strerror(errno));
        return 1;
    }

#if LIBBPF_MAJOR_VERSION >= 1
    struct btf_dump *dump = btf_dump__new(btf, dump_printf, stdout, NULL);
    uint32_t count = btf__type_cnt(btf);
#else
    struct btf_dump_opts opts = { .ctx = stdout };
    struct btf_dump *dump = btf_dump__new(btf, NULL, &opts, dump_printf);
    uint32_t count = btf__get_nr_types(btf) + 1;
#endif
    if (!dump) {
        fprintf(stderr, "Erro ao inicializar btf_dump: %s\n", strerror(errno));
        btf__free(btf);
        return 1;
    }

    fputs("#ifndef __VMLINUX_H__\n", stdout);
    fputs("#define __VMLINUX_H__\n\n", stdout);
    fputs("#ifndef BPF_NO_PRESERVE_ACCESS_INDEX\n", stdout);
    fputs("#pragma clang attribute push (__attribute__((preserve_access_index)), apply_to = record)\n", stdout);
    fputs("#endif\n\n", stdout);
    fputs("#ifndef __ksym\n#define __ksym __attribute__((section(\".ksyms\")))\n#endif\n\n", stdout);
    fputs("#ifndef __weak\n#define __weak __attribute__((weak))\n#endif\n\n", stdout);

    int status = 0;
    for (uint32_t id = 1; id < count; id++) {
        int err = btf_dump__dump_type(dump, id);
        if (err) {
            fprintf(stderr, "Erro ao gerar tipo BTF %u: %s\n", id, strerror(-err));
            status = 1;
            break;
        }
    }

    fputs("\n#ifndef BPF_NO_PRESERVE_ACCESS_INDEX\n", stdout);
    fputs("#pragma clang attribute pop\n", stdout);
    fputs("#endif\n\n", stdout);
    fputs("#endif /* __VMLINUX_H__ */\n", stdout);

    btf_dump__free(dump);
    btf__free(btf);
    return status;
}

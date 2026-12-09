/* Restringe hooks ativos (fexit) ao PID do processo loader observador. */
#ifndef MONIX_AMOSTRAGEM_BPF_H
#define MONIX_AMOSTRAGEM_BPF_H

struct {
    __uint(type, BPF_MAP_TYPE_ARRAY);
    __uint(max_entries, 1);
    __type(key, __u32);
    __type(value, __u32);
} owner SEC(".maps");

static __always_inline bool own_call(void)
{
    __u32 key = 0;
    __u32 *pid = bpf_map_lookup_elem(&owner, &key);
    if (!pid || !*pid)
        return false;
    return (bpf_get_current_pid_tgid() >> 32) == *pid;
}

#endif

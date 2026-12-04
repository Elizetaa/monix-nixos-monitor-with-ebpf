/* Contador por CPU de eventos perdidos quando um mapa BPF atinge seu limite. */
#ifndef MONIX_PERDAS_BPF_H
#define MONIX_PERDAS_BPF_H

struct {
    __uint(type, BPF_MAP_TYPE_PERCPU_ARRAY);
    __uint(max_entries, 1);
    __type(key, __u32);
    __type(value, __u64);
} lost SEC(".maps");

static __always_inline void count_lost(void)
{
    __u32 key = 0;
    __u64 *count = bpf_map_lookup_elem(&lost, &key);
    if (count)
        __sync_fetch_and_add(count, 1);
}

#endif

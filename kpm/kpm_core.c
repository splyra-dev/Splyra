#include "splyra_bridge.h"

KPM_NAME("splyra-bridge");
KPM_VERSION(SPLYRA_KPM_VER);
KPM_LICENSE("GPL v2");
KPM_AUTHOR("Splyra");
KPM_DESCRIPTION("Splyra KernelPatch Bridge: scoped prctl IPC, anti-detection, proc filter, generic syscall engine");

volatile int g_lock = 0;
volatile int g_active_rules = 0;
volatile int g_active_redirects = 0;
volatile int g_active_maps_rules = 0;
volatile int g_active_policies = 0;
volatile int g_active_tracked_fds = 0;
volatile int g_active_sc_rules = 0;
volatile int g_active_hw_watches = 0;
volatile int g_active_fd_hide_rules = 0;
volatile int g_active_uname_rules = 0;
volatile int g_dyn_hooked[MAX_DYN_SYSCALL_NR];

struct splyra_session g_sessions[MAX_SESSIONS];
struct splyra_rule g_rules[MAX_RULES];
struct splyra_redirect g_redirects[MAX_REDIRECTS];
struct splyra_maps_rule g_maps_rules[MAX_MAPS_RULES];
struct splyra_policy g_policies[MAX_POLICIES];
struct splyra_tracked_fd g_tracked_fds[MAX_TRACKED_FDS];
struct splyra_fd_hide_rule g_fd_hide_rules[MAX_FD_HIDE_RULES];
struct splyra_uname_rule g_uname_rules[MAX_UNAME_RULES];
struct splyra_sc_rule g_sc_rules[MAX_SC_RULES];
struct splyra_event_ring g_event_rings[MAX_EVENT_RINGS];
struct splyra_hw_watch g_hw_watches[MAX_HW_WATCHES];
char g_diag_lines[SPLYRA_DIAG_LOG_CAP][SPLYRA_DIAG_LINE_LEN];
uint32_t g_diag_head = 0;
uint64_t g_total_hits = 0;
uint64_t g_fd_seq = 0;
uint64_t g_ev_seq = 0;
uint32_t g_next_rule_id = 1;

task_pid_nr_ns_fn g_task_pid_nr_ns = NULL;
arch_copy_from_user_fn g_arch_copy_from_user = NULL;
arch_copy_to_user_fn g_arch_copy_to_user = NULL;
vmalloc_fn g_vmalloc = NULL;
vfree_fn g_vfree = NULL;
ktime_get_ns_fn g_ktime_ns = NULL;
access_process_vm_fn g_access_process_vm = NULL;
access_remote_vm_fn g_access_remote_vm = NULL;
get_task_mm_fn g_get_task_mm = NULL;
mmput_fn g_mmput = NULL;
find_get_pid_fn g_find_get_pid = NULL;
pid_task_fn g_pid_task = NULL;
put_pid_fn g_put_pid = NULL;
rcu_lock_fn g_rcu_read_lock = NULL;
rcu_lock_fn g_rcu_read_unlock = NULL;
register_user_hw_breakpoint_fn g_register_user_hw_breakpoint = NULL;
unregister_hw_breakpoint_fn g_unregister_hw_breakpoint = NULL;

void *g_do_exit_addr = NULL;
void *g_hwbp_hook_addr = NULL;
int g_exit_hook_installed = 0;
int g_hwbp_hook_mode = 0;
int g_hooked_openat2 = 0;
int g_hooked_faccessat2 = 0;
int g_hooked_statx = 0;
int g_hooked_inotify_add_watch = 0;
int g_hooked_uname = 0;

pid_t splyra_get_current_tgid(void)
{
    if (!g_task_pid_nr_ns)
        return 0;
    return g_task_pid_nr_ns(current, PIDTYPE_TGID, NULL);
}

pid_t splyra_get_current_pid(void)
{
    if (!g_task_pid_nr_ns)
        return 0;
    return g_task_pid_nr_ns(current, PIDTYPE_PID, NULL);
}

int splyra_valid_user_stack_ptr(const void *p)
{
    uintptr_t u = (uintptr_t)p;
    return p != NULL && u > 0x1000UL && u < 0x0001000000000000UL;
}

int splyra_safe_copy_from_user(void *dst, const void __user *src, size_t n)
{
    unsigned long rem;
    if (!dst || !src || n == 0)
        return -1;
    if (!g_arch_copy_from_user)
        return -1;
    rem = g_arch_copy_from_user(dst, src, (unsigned long)n);
    return (rem == 0) ? 0 : -1;
}

int splyra_safe_copy_to_user(void __user *dst, const void *src, size_t n)
{
    size_t off = 0;
    if (!dst || !src || n == 0)
        return -1;
    if (g_arch_copy_to_user) {
        unsigned long rem = g_arch_copy_to_user(dst, src, (unsigned long)n);
        return (rem == 0) ? 0 : -1;
    }
    while (off < n) {
        size_t chunk = n - off;
        int copied;
        if (chunk > 4096)
            chunk = 4096;
        copied = compat_copy_to_user((char __user *)dst + off, (const char *)src + off, (int)chunk);
        if (copied <= 0)
            return -1;
        off += (size_t)copied;
    }
    return 0;
}

void splyra_copy_str_safe(char *dst, const char *src, size_t cap)
{
    size_t i;
    if (!dst || cap == 0)
        return;
    if (!src) {
        dst[0] = '\0';
        return;
    }
    for (i = 0; i + 1 < cap && src[i] != '\0'; i++) {
        dst[i] = src[i];
    }
    dst[i] = '\0';
}

int splyra_parse_u64_hex_str(const char *s, uint64_t *out)
{
    uint64_t val = 0;
    size_t digits = 0;
    if (!s || !out)
        return -1;
    while (*s == ' ' || *s == '\t')
        s++;
    if (s[0] == '0' && (s[1] == 'x' || s[1] == 'X'))
        s += 2;
    while (*s) {
        char c = *s;
        uint64_t d;
        if (c >= '0' && c <= '9')
            d = (uint64_t)(c - '0');
        else if (c >= 'a' && c <= 'f')
            d = (uint64_t)(c - 'a' + 10);
        else if (c >= 'A' && c <= 'F')
            d = (uint64_t)(c - 'A' + 10);
        else if (c == ' ' || c == '\t' || c == '\r' || c == '\n')
            break;
        else
            return -1;
        val = (val << 4) | d;
        digits++;
        s++;
    }
    if (digits == 0 || digits > 16)
        return -1;
    *out = val;
    return 0;
}

int splyra_parse_u32_dec_str(const char *s, uid_t *out, const char **rest)
{
    uint64_t val = 0;
    size_t digits = 0;
    if (!s || !out)
        return -1;
    while (*s == ' ' || *s == '\t')
        s++;
    while (*s >= '0' && *s <= '9') {
        val = val * 10 + (uint64_t)(*s - '0');
        if (val > 0xFFFFFFFFULL)
            return -1;
        digits++;
        s++;
    }
    if (digits == 0)
        return -1;
    *out = (uid_t)val;
    if (rest)
        *rest = s;
    return 0;
}

uint64_t splyra_generate_nonzero_token(void)
{
    uint64_t token = get_random_u64();
    if (token == 0)
        token = 0x53504C5952413031ULL;
    return token;
}

void splyra_diag_log_locked(const char *msg)
{
    uint32_t idx;
    if (!msg || msg[0] == '\0')
        return;
    idx = g_diag_head % SPLYRA_DIAG_LOG_CAP;
    splyra_copy_str_safe(g_diag_lines[idx], msg, SPLYRA_DIAG_LINE_LEN);
    g_diag_head++;
}

void splyra_diag_log(const char *msg)
{
    if (!msg || msg[0] == '\0')
        return;
    bridge_lock();
    splyra_diag_log_locked(msg);
    bridge_unlock();
}

void splyra_refresh_counts_locked(void)
{
    int rules = 0;
    int redirs = 0;
    int maps = 0;
    int pols = 0;
    int fds = 0;
    int sc = 0;
    int hw = 0;
    int fdh = 0;
    int unm = 0;
    int i;

    for (i = 0; i < MAX_RULES; i++) {
        if (g_rules[i].active)
            rules++;
    }
    for (i = 0; i < MAX_REDIRECTS; i++) {
        if (g_redirects[i].active)
            redirs++;
    }
    for (i = 0; i < MAX_MAPS_RULES; i++) {
        if (g_maps_rules[i].active)
            maps++;
    }
    for (i = 0; i < MAX_POLICIES; i++) {
        if (g_policies[i].active && g_policies[i].flags != 0)
            pols++;
    }
    for (i = 0; i < MAX_TRACKED_FDS; i++) {
        if (g_tracked_fds[i].active)
            fds++;
    }
    for (i = 0; i < MAX_SC_RULES; i++) {
        if (g_sc_rules[i].active && !g_sc_rules[i].muted)
            sc++;
    }
    for (i = 0; i < MAX_HW_WATCHES; i++) {
        if (g_hw_watches[i].active)
            hw++;
    }
    for (i = 0; i < MAX_FD_HIDE_RULES; i++) {
        if (g_fd_hide_rules[i].active)
            fdh++;
    }
    for (i = 0; i < MAX_UNAME_RULES; i++) {
        if (g_uname_rules[i].active)
            unm++;
    }

    __atomic_store_n(&g_active_rules, rules, __ATOMIC_RELEASE);
    __atomic_store_n(&g_active_redirects, redirs, __ATOMIC_RELEASE);
    __atomic_store_n(&g_active_maps_rules, maps, __ATOMIC_RELEASE);
    __atomic_store_n(&g_active_policies, pols, __ATOMIC_RELEASE);
    __atomic_store_n(&g_active_tracked_fds, fds, __ATOMIC_RELEASE);
    __atomic_store_n(&g_active_sc_rules, sc, __ATOMIC_RELEASE);
    __atomic_store_n(&g_active_hw_watches, hw, __ATOMIC_RELEASE);
    __atomic_store_n(&g_active_fd_hide_rules, fdh, __ATOMIC_RELEASE);
    __atomic_store_n(&g_active_uname_rules, unm, __ATOMIC_RELEASE);
}

uint64_t splyra_get_ktime_ns(void)
{
    if (g_ktime_ns)
        return g_ktime_ns();
    return 0;
}

void splyra_free_detached_ring_bufs(struct splyra_event *bufs[], int count)
{
    int i;
    if (!g_vfree)
        return;
    for (i = 0; i < count; i++) {
        if (bufs[i])
            g_vfree(bufs[i]);
    }
}

int splyra_ensure_event_ring(uid_t uid, pid_t owner_tgid, uint64_t token)
{
    struct splyra_event *new_ring_buf = NULL;
    int has_ring = 0;
    int free_ring_slot = -1;
    int i;

    if (!g_vmalloc || !g_vfree)
        return -EOPNOTSUPP;

    bridge_lock();
    for (i = 0; i < MAX_EVENT_RINGS; i++) {
        if (g_event_rings[i].active && g_event_rings[i].uid == uid &&
            g_event_rings[i].owner_tgid == owner_tgid) {
            has_ring = 1;
            break;
        }
    }
    bridge_unlock();
    if (has_ring)
        return 0;

    new_ring_buf = (struct splyra_event *)g_vmalloc(SPLYRA_RING_CAP * sizeof(struct splyra_event));
    if (!new_ring_buf)
        return -ENOMEM;
    memset(new_ring_buf, 0, SPLYRA_RING_CAP * sizeof(struct splyra_event));

    bridge_lock();
    if (!splyra_is_authorized_locked(uid, token)) {
        bridge_unlock();
        g_vfree(new_ring_buf);
        return -EPERM;
    }
    for (i = 0; i < MAX_EVENT_RINGS; i++) {
        if (g_event_rings[i].active && g_event_rings[i].uid == uid &&
            g_event_rings[i].owner_tgid == owner_tgid) {
            bridge_unlock();
            g_vfree(new_ring_buf);
            return 0;
        }
        if (!g_event_rings[i].active && free_ring_slot < 0)
            free_ring_slot = i;
    }
    if (free_ring_slot < 0) {
        bridge_unlock();
        g_vfree(new_ring_buf);
        return -ENOSPC;
    }
    g_event_rings[free_ring_slot].active = 1;
    g_event_rings[free_ring_slot].uid = uid;
    g_event_rings[free_ring_slot].owner_tgid = owner_tgid;
    g_event_rings[free_ring_slot].head = 0;
    g_event_rings[free_ring_slot].tail = 0;
    g_event_rings[free_ring_slot].dropped = 0;
    g_event_rings[free_ring_slot].buf = new_ring_buf;
    bridge_unlock();
    return 0;
}

void splyra_push_event_locked(uid_t uid, pid_t tgid, const struct splyra_event *ev)
{
    struct splyra_event_ring *ring = NULL;
    uint32_t idx;
    int i;

    for (i = 0; i < MAX_EVENT_RINGS; i++) {
        if (g_event_rings[i].active && g_event_rings[i].uid == uid &&
            g_event_rings[i].owner_tgid == tgid && g_event_rings[i].buf != NULL) {
            ring = &g_event_rings[i];
            break;
        }
    }
    if (!ring) {
        for (i = 0; i < MAX_EVENT_RINGS; i++) {
            if (g_event_rings[i].active && g_event_rings[i].uid == uid &&
                g_event_rings[i].owner_tgid == 0 && g_event_rings[i].buf != NULL) {
                ring = &g_event_rings[i];
                break;
            }
        }
    }
    if (!ring)
        return;

    idx = ring->head & (SPLYRA_RING_CAP - 1U);
    memcpy(&ring->buf[idx], ev, sizeof(*ev));
    ring->head++;
    if (ring->head - ring->tail > SPLYRA_RING_CAP) {
        ring->tail = ring->head - SPLYRA_RING_CAP;
        ring->dropped++;
    }
}

int splyra_is_authorized_locked(uid_t uid, uint64_t token)
{
    int i;
    if (token == 0)
        return 0;
    for (i = 0; i < MAX_SESSIONS; i++) {
        if (g_sessions[i].active && g_sessions[i].uid == uid && g_sessions[i].token == token)
            return 1;
    }
    return 0;
}

int splyra_upsert_session_locked(uid_t uid, uint64_t token)
{
    int i;
    for (i = 0; i < MAX_SESSIONS; i++) {
        if (g_sessions[i].active && g_sessions[i].uid == uid) {
            g_sessions[i].token = token;
            return i;
        }
    }
    for (i = 0; i < MAX_SESSIONS; i++) {
        if (!g_sessions[i].active) {
            g_sessions[i].active = 1;
            g_sessions[i].uid = uid;
            g_sessions[i].token = token;
            return i;
        }
    }
    return -1;
}

void splyra_clear_uid_rules_locked(
    uid_t uid,
    pid_t match_tgid,
    int all_tgids,
    int *removed_out,
    struct splyra_event *free_bufs[MAX_EVENT_RINGS],
    int *free_cnt_out,
    void *free_bps[MAX_HW_WATCHES],
    int *bp_cnt_out)
{
    int removed = 0;
    int free_cnt = 0;
    int hw_removed = 0;
    int i;

    for (i = 0; i < MAX_RULES; i++) {
        if (g_rules[i].active && g_rules[i].uid == uid &&
            (all_tgids || g_rules[i].owner_tgid == match_tgid)) {
            g_rules[i].active = 0;
            g_rules[i].owner_tgid = 0;
            g_rules[i].pattern[0] = '\0';
            removed++;
        }
    }
    for (i = 0; i < MAX_REDIRECTS; i++) {
        if (g_redirects[i].active && g_redirects[i].uid == uid &&
            (all_tgids || g_redirects[i].owner_tgid == match_tgid)) {
            g_redirects[i].active = 0;
            g_redirects[i].owner_tgid = 0;
            g_redirects[i].from[0] = '\0';
            g_redirects[i].to[0] = '\0';
            removed++;
        }
    }
    for (i = 0; i < MAX_MAPS_RULES; i++) {
        if (g_maps_rules[i].active && g_maps_rules[i].uid == uid &&
            (all_tgids || g_maps_rules[i].owner_tgid == match_tgid)) {
            g_maps_rules[i].active = 0;
            g_maps_rules[i].owner_tgid = 0;
            g_maps_rules[i].keyword[0] = '\0';
            removed++;
        }
    }
    for (i = 0; i < MAX_POLICIES; i++) {
        if (g_policies[i].active && g_policies[i].uid == uid &&
            (all_tgids || g_policies[i].owner_tgid == match_tgid)) {
            g_policies[i].active = 0;
            g_policies[i].owner_tgid = 0;
            g_policies[i].flags = 0;
            removed++;
        }
    }
    for (i = 0; i < MAX_SC_RULES; i++) {
        if (g_sc_rules[i].active && g_sc_rules[i].uid == uid &&
            (all_tgids || g_sc_rules[i].owner_tgid == match_tgid)) {
            g_sc_rules[i].active = 0;
            g_sc_rules[i].muted = 0;
            g_sc_rules[i].rule_id = 0;
            g_sc_rules[i].owner_tgid = 0;
            g_sc_rules[i].match_str[0] = '\0';
            removed++;
        }
    }
    for (i = 0; i < MAX_EVENT_RINGS; i++) {
        if (g_event_rings[i].active && g_event_rings[i].uid == uid &&
            (all_tgids || g_event_rings[i].owner_tgid == match_tgid)) {
            if (free_bufs && g_event_rings[i].buf && free_cnt < MAX_EVENT_RINGS)
                free_bufs[free_cnt++] = g_event_rings[i].buf;
            g_event_rings[i].active = 0;
            g_event_rings[i].buf = NULL;
            g_event_rings[i].head = 0;
            g_event_rings[i].tail = 0;
            g_event_rings[i].dropped = 0;
        }
    }
    for (i = 0; i < MAX_TRACKED_FDS; i++) {
        if (g_tracked_fds[i].active && g_tracked_fds[i].uid == uid &&
            (all_tgids || g_tracked_fds[i].tgid == match_tgid)) {
            g_tracked_fds[i].active = 0;
            g_tracked_fds[i].orig_path[0] = '\0';
        }
    }
    for (i = 0; i < MAX_FD_HIDE_RULES; i++) {
        if (g_fd_hide_rules[i].active && g_fd_hide_rules[i].uid == uid &&
            (all_tgids || g_fd_hide_rules[i].owner_tgid == match_tgid)) {
            g_fd_hide_rules[i].active = 0;
            g_fd_hide_rules[i].owner_tgid = 0;
            g_fd_hide_rules[i].pattern[0] = '\0';
            removed++;
        }
    }
    for (i = 0; i < MAX_UNAME_RULES; i++) {
        if (g_uname_rules[i].active && g_uname_rules[i].uid == uid &&
            (all_tgids || g_uname_rules[i].owner_tgid == match_tgid)) {
            g_uname_rules[i].active = 0;
            g_uname_rules[i].owner_tgid = 0;
            g_uname_rules[i].mask = 0;
            removed++;
        }
    }
    splyra_hwbp_detach_uid_locked(uid, match_tgid, all_tgids, free_bps, bp_cnt_out, &hw_removed);
    removed += hw_removed;
    splyra_refresh_counts_locked();
    if (removed_out)
        *removed_out = removed;
    if (free_cnt_out)
        *free_cnt_out = free_cnt;
}

int splyra_revoke_uid_locked(
    uid_t uid,
    int *revoked_sess_out,
    int *removed_rules_out,
    struct splyra_event *free_bufs[MAX_EVENT_RINGS],
    int *free_cnt_out,
    void *free_bps[MAX_HW_WATCHES],
    int *bp_cnt_out)
{
    int revoked_sess = 0;
    int removed_rules = 0;
    int i;
    for (i = 0; i < MAX_SESSIONS; i++) {
        if (g_sessions[i].active && g_sessions[i].uid == uid) {
            g_sessions[i].active = 0;
            g_sessions[i].token = 0;
            revoked_sess++;
        }
    }
    splyra_clear_uid_rules_locked(uid, 0, 1, &removed_rules, free_bufs, free_cnt_out, free_bps, bp_cnt_out);
    if (revoked_sess_out)
        *revoked_sess_out = revoked_sess;
    if (removed_rules_out)
        *removed_rules_out = removed_rules;
    return revoked_sess + removed_rules;
}

void splyra_clear_all_state_locked(
    struct splyra_event *free_bufs[MAX_EVENT_RINGS],
    int *free_cnt_out,
    void *free_bps[MAX_HW_WATCHES],
    int *bp_cnt_out)
{
    int free_cnt = 0;
    int i;
    for (i = 0; i < MAX_SESSIONS; i++) {
        g_sessions[i].active = 0;
        g_sessions[i].token = 0;
    }
    for (i = 0; i < MAX_RULES; i++) {
        g_rules[i].active = 0;
        g_rules[i].owner_tgid = 0;
        g_rules[i].pattern[0] = '\0';
        g_rules[i].hits = 0;
    }
    for (i = 0; i < MAX_REDIRECTS; i++) {
        g_redirects[i].active = 0;
        g_redirects[i].owner_tgid = 0;
        g_redirects[i].from[0] = '\0';
        g_redirects[i].to[0] = '\0';
        g_redirects[i].hits = 0;
    }
    for (i = 0; i < MAX_MAPS_RULES; i++) {
        g_maps_rules[i].active = 0;
        g_maps_rules[i].owner_tgid = 0;
        g_maps_rules[i].keyword[0] = '\0';
        g_maps_rules[i].hits = 0;
    }
    for (i = 0; i < MAX_POLICIES; i++) {
        g_policies[i].active = 0;
        g_policies[i].owner_tgid = 0;
        g_policies[i].flags = 0;
        g_policies[i].hits = 0;
    }
    for (i = 0; i < MAX_SC_RULES; i++) {
        g_sc_rules[i].active = 0;
        g_sc_rules[i].muted = 0;
        g_sc_rules[i].rule_id = 0;
        g_sc_rules[i].owner_tgid = 0;
        g_sc_rules[i].match_str[0] = '\0';
        g_sc_rules[i].hits = 0;
    }
    for (i = 0; i < MAX_EVENT_RINGS; i++) {
        if (g_event_rings[i].active) {
            if (free_bufs && g_event_rings[i].buf && free_cnt < MAX_EVENT_RINGS)
                free_bufs[free_cnt++] = g_event_rings[i].buf;
            g_event_rings[i].active = 0;
            g_event_rings[i].buf = NULL;
            g_event_rings[i].head = 0;
            g_event_rings[i].tail = 0;
            g_event_rings[i].dropped = 0;
        }
    }
    for (i = 0; i < MAX_TRACKED_FDS; i++) {
        g_tracked_fds[i].active = 0;
        g_tracked_fds[i].orig_path[0] = '\0';
    }
    for (i = 0; i < MAX_FD_HIDE_RULES; i++) {
        g_fd_hide_rules[i].active = 0;
        g_fd_hide_rules[i].owner_tgid = 0;
        g_fd_hide_rules[i].pattern[0] = '\0';
        g_fd_hide_rules[i].hits = 0;
    }
    for (i = 0; i < MAX_UNAME_RULES; i++) {
        g_uname_rules[i].active = 0;
        g_uname_rules[i].owner_tgid = 0;
        g_uname_rules[i].mask = 0;
        g_uname_rules[i].hits = 0;
    }
    splyra_hwbp_detach_all_locked(free_bps, bp_cnt_out);
    g_total_hits = 0;
    splyra_refresh_counts_locked();
    if (free_cnt_out)
        *free_cnt_out = free_cnt;
}

int splyra_uid_has_hide_rules_locked(uid_t uid, pid_t tgid)
{
    int i;
    for (i = 0; i < MAX_RULES; i++) {
        if (g_rules[i].active && g_rules[i].uid == uid &&
            (g_rules[i].owner_tgid == 0 || g_rules[i].owner_tgid == tgid)) {
            return 1;
        }
    }
    return 0;
}

int splyra_uid_has_redirects_locked(uid_t uid, pid_t tgid)
{
    int i;
    for (i = 0; i < MAX_REDIRECTS; i++) {
        if (g_redirects[i].active && g_redirects[i].uid == uid &&
            (g_redirects[i].owner_tgid == 0 || g_redirects[i].owner_tgid == tgid)) {
            return 1;
        }
    }
    return 0;
}

int splyra_uid_has_maps_rules_locked(uid_t uid, pid_t tgid)
{
    int i;
    for (i = 0; i < MAX_MAPS_RULES; i++) {
        if (g_maps_rules[i].active && g_maps_rules[i].uid == uid &&
            (g_maps_rules[i].owner_tgid == 0 || g_maps_rules[i].owner_tgid == tgid)) {
            return 1;
        }
    }
    return 0;
}

int splyra_uid_has_fd_hide_rules_locked(uid_t uid, pid_t tgid)
{
    int i;
    for (i = 0; i < MAX_FD_HIDE_RULES; i++) {
        if (g_fd_hide_rules[i].active && g_fd_hide_rules[i].uid == uid &&
            (g_fd_hide_rules[i].owner_tgid == 0 || g_fd_hide_rules[i].owner_tgid == tgid)) {
            return 1;
        }
    }
    return 0;
}

uint32_t splyra_get_effective_policy_locked(uid_t uid, pid_t tgid)
{
    uint32_t mask = 0;
    int i;
    for (i = 0; i < MAX_POLICIES; i++) {
        if (g_policies[i].active && g_policies[i].uid == uid &&
            (g_policies[i].owner_tgid == 0 || g_policies[i].owner_tgid == tgid)) {
            mask |= g_policies[i].flags;
        }
    }
    return mask;
}

void splyra_record_policy_hit_locked(uid_t uid, pid_t tgid, uint32_t bit)
{
    int i;
    g_total_hits++;
    for (i = 0; i < MAX_POLICIES; i++) {
        if (g_policies[i].active && g_policies[i].uid == uid &&
            (g_policies[i].owner_tgid == 0 || g_policies[i].owner_tgid == tgid) &&
            (g_policies[i].flags & bit) != 0) {
            g_policies[i].hits++;
        }
    }
}

static void unhook_all_syscalls(void)
{
    uint32_t nr;
    struct splyra_event *free_bufs[MAX_EVENT_RINGS];
    int free_cnt = 0;
    void *free_bps[MAX_HW_WATCHES];
    int bp_cnt = 0;

    if (g_exit_hook_installed && g_do_exit_addr) {
        hook_unwrap(g_do_exit_addr, splyra_before_do_exit, NULL);
        g_exit_hook_installed = 0;
    }
    for (nr = 0; nr < MAX_DYN_SYSCALL_NR; nr++) {
        if (__atomic_load_n(&g_dyn_hooked[nr], __ATOMIC_ACQUIRE) == 2) {
            fp_unhook_syscalln((int)nr, splyra_before_generic_syscall, splyra_after_generic_syscall);
            __atomic_store_n(&g_dyn_hooked[nr], 0, __ATOMIC_RELEASE);
        }
    }
    bridge_lock();
    splyra_clear_all_state_locked(free_bufs, &free_cnt, free_bps, &bp_cnt);
    bridge_unlock();
    splyra_hwbp_unreg_list(free_bps, bp_cnt);
    splyra_free_detached_ring_bufs(free_bufs, free_cnt);

    if (g_hwbp_hook_mode != 0 && g_hwbp_hook_addr) {
        if (g_hwbp_hook_mode == 3)
            hook_unwrap(g_hwbp_hook_addr, splyra_before_perf_bp_event, NULL);
        else
            hook_unwrap(g_hwbp_hook_addr, splyra_before_perf_overflow, NULL);
        g_hwbp_hook_mode = 0;
        g_hwbp_hook_addr = NULL;
    }

    fp_unhook_syscalln(__NR_exit_group, splyra_before_exit_group, NULL);
    fp_unhook_syscalln(__NR_tgkill, splyra_before_tgkill, NULL);
    fp_unhook_syscalln(__NR_tkill, splyra_before_tkill, NULL);
    fp_unhook_syscalln(__NR_kill, splyra_before_kill, NULL);
    fp_unhook_syscalln(__NR_ptrace, splyra_before_ptrace, NULL);
    fp_unhook_syscalln(__NR_pread64, splyra_before_pread64, splyra_after_pread64);
    fp_unhook_syscalln(__NR_read, splyra_before_read, splyra_after_read);
    fp_unhook_syscalln(__NR_close, splyra_before_close, NULL);
    fp_unhook_syscalln(__NR_getdents64, splyra_before_getdents64, splyra_after_getdents64);
    if (g_hooked_uname) {
        fp_unhook_syscalln(__NR_uname, splyra_before_uname, splyra_after_uname);
        g_hooked_uname = 0;
    }
    if (g_hooked_inotify_add_watch) {
        fp_unhook_syscalln(__NR_inotify_add_watch, splyra_before_inotify_add_watch, NULL);
        g_hooked_inotify_add_watch = 0;
    }
    if (g_hooked_statx) {
        fp_unhook_syscalln(__NR_statx, splyra_before_statx, NULL);
        g_hooked_statx = 0;
    }
    if (g_hooked_faccessat2) {
        fp_unhook_syscalln(__NR_faccessat2, splyra_before_faccessat2, NULL);
        g_hooked_faccessat2 = 0;
    }
    if (g_hooked_openat2) {
        fp_unhook_syscalln(__NR_openat2, splyra_before_openat2, splyra_after_openat2);
        g_hooked_openat2 = 0;
    }
    fp_unhook_syscalln(__NR_readlinkat, splyra_before_readlinkat, splyra_after_readlinkat);
    fp_unhook_syscalln(__NR_newfstatat, splyra_before_newfstatat, NULL);
    fp_unhook_syscalln(__NR_faccessat, splyra_before_faccessat, NULL);
    fp_unhook_syscalln(__NR_openat, splyra_before_openat, splyra_after_openat);
    fp_unhook_syscalln(__NR_prctl, splyra_before_prctl, NULL);
}

static long splyra_init(const char *args, const char *event, void *__user reserved)
{
    hook_err_t err;
    (void)args;
    (void)event;
    (void)reserved;

    g_task_pid_nr_ns = (task_pid_nr_ns_fn)kallsyms_lookup_name("__task_pid_nr_ns");
    g_do_exit_addr = (void *)kallsyms_lookup_name("do_exit");
    g_arch_copy_from_user = (arch_copy_from_user_fn)kallsyms_lookup_name("__arch_copy_from_user");
    g_arch_copy_to_user = (arch_copy_to_user_fn)kallsyms_lookup_name("__arch_copy_to_user");
    g_vmalloc = (vmalloc_fn)kallsyms_lookup_name("vmalloc");
    if (!g_vmalloc)
        g_vmalloc = (vmalloc_fn)kallsyms_lookup_name("vmalloc_noprof");
    g_vfree = (vfree_fn)kallsyms_lookup_name("vfree");
    g_ktime_ns = (ktime_get_ns_fn)kallsyms_lookup_name("ktime_get_mono_fast_ns");
    if (!g_ktime_ns)
        g_ktime_ns = (ktime_get_ns_fn)kallsyms_lookup_name("ktime_get_ns");

    g_access_process_vm = (access_process_vm_fn)kallsyms_lookup_name("access_process_vm");
    g_access_remote_vm = (access_remote_vm_fn)kallsyms_lookup_name("access_remote_vm");
    g_get_task_mm = (get_task_mm_fn)kallsyms_lookup_name("get_task_mm");
    g_mmput = (mmput_fn)kallsyms_lookup_name("mmput");
    g_find_get_pid = (find_get_pid_fn)kallsyms_lookup_name("find_get_pid");
    g_pid_task = (pid_task_fn)kallsyms_lookup_name("pid_task");
    g_put_pid = (put_pid_fn)kallsyms_lookup_name("put_pid");
    g_rcu_read_lock = (rcu_lock_fn)kallsyms_lookup_name("__rcu_read_lock");
    g_rcu_read_unlock = (rcu_lock_fn)kallsyms_lookup_name("__rcu_read_unlock");
    g_register_user_hw_breakpoint = (register_user_hw_breakpoint_fn)kallsyms_lookup_name("register_user_hw_breakpoint");
    g_unregister_hw_breakpoint = (unregister_hw_breakpoint_fn)kallsyms_lookup_name("unregister_hw_breakpoint");

    err = fp_hook_syscalln(__NR_prctl, 5, splyra_before_prctl, NULL, NULL);
    if (err)
        goto fail;
    err = fp_hook_syscalln(__NR_openat, 4, splyra_before_openat, splyra_after_openat, NULL);
    if (err)
        goto fail_unhook_prctl;
    err = fp_hook_syscalln(__NR_faccessat, 3, splyra_before_faccessat, NULL, NULL);
    if (err)
        goto fail_unhook_openat;
    err = fp_hook_syscalln(__NR_newfstatat, 4, splyra_before_newfstatat, NULL, NULL);
    if (err)
        goto fail_unhook_faccessat;
    err = fp_hook_syscalln(__NR_readlinkat, 4, splyra_before_readlinkat, splyra_after_readlinkat, NULL);
    if (err)
        goto fail_unhook_newfstatat;
    err = fp_hook_syscalln(__NR_getdents64, 3, splyra_before_getdents64, splyra_after_getdents64, NULL);
    if (err)
        goto fail_unhook_readlinkat;
    err = fp_hook_syscalln(__NR_close, 1, splyra_before_close, NULL, NULL);
    if (err)
        goto fail_unhook_getdents64;
    err = fp_hook_syscalln(__NR_read, 3, splyra_before_read, splyra_after_read, NULL);
    if (err)
        goto fail_unhook_close;
    err = fp_hook_syscalln(__NR_pread64, 4, splyra_before_pread64, splyra_after_pread64, NULL);
    if (err)
        goto fail_unhook_read;
    err = fp_hook_syscalln(__NR_ptrace, 4, splyra_before_ptrace, NULL, NULL);
    if (err)
        goto fail_unhook_pread64;
    err = fp_hook_syscalln(__NR_kill, 2, splyra_before_kill, NULL, NULL);
    if (err)
        goto fail_unhook_ptrace;
    err = fp_hook_syscalln(__NR_tkill, 2, splyra_before_tkill, NULL, NULL);
    if (err)
        goto fail_unhook_kill;
    err = fp_hook_syscalln(__NR_tgkill, 3, splyra_before_tgkill, NULL, NULL);
    if (err)
        goto fail_unhook_tkill;
    err = fp_hook_syscalln(__NR_exit_group, 1, splyra_before_exit_group, NULL, NULL);
    if (err)
        goto fail_unhook_tgkill;

    if (fp_hook_syscalln(__NR_openat2, 4, splyra_before_openat2, splyra_after_openat2, NULL) == HOOK_NO_ERR)
        g_hooked_openat2 = 1;
    else
        pr_warn("[splyra_bridge] optional hook __NR_openat2 skipped\n");

    if (fp_hook_syscalln(__NR_faccessat2, 4, splyra_before_faccessat2, NULL, NULL) == HOOK_NO_ERR)
        g_hooked_faccessat2 = 1;
    else
        pr_warn("[splyra_bridge] optional hook __NR_faccessat2 skipped\n");

    if (fp_hook_syscalln(__NR_statx, 5, splyra_before_statx, NULL, NULL) == HOOK_NO_ERR)
        g_hooked_statx = 1;
    else
        pr_warn("[splyra_bridge] optional hook __NR_statx skipped\n");

    if (fp_hook_syscalln(__NR_inotify_add_watch, 3, splyra_before_inotify_add_watch, NULL, NULL) == HOOK_NO_ERR)
        g_hooked_inotify_add_watch = 1;
    else
        pr_warn("[splyra_bridge] optional hook __NR_inotify_add_watch skipped\n");

    if (fp_hook_syscalln(__NR_uname, 1, splyra_before_uname, splyra_after_uname, NULL) == HOOK_NO_ERR)
        g_hooked_uname = 1;
    else
        pr_warn("[splyra_bridge] optional hook __NR_uname skipped\n");

    if (g_task_pid_nr_ns && g_do_exit_addr) {
        if (hook_wrap1(g_do_exit_addr, splyra_before_do_exit, NULL, NULL) == HOOK_NO_ERR)
            g_exit_hook_installed = 1;
        else
            pr_warn("[splyra_bridge] hook do_exit failed, process auto-cleanup disabled\n");
    }

    if (g_register_user_hw_breakpoint && g_unregister_hw_breakpoint) {
        void *cand = (void *)kallsyms_lookup_name("perf_event_output_forward");
        if (cand && hook_wrap3(cand, splyra_before_perf_overflow, NULL, NULL) == HOOK_NO_ERR) {
            g_hwbp_hook_addr = cand;
            g_hwbp_hook_mode = 1;
        } else {
            cand = (void *)kallsyms_lookup_name("perf_event_output");
            if (cand && hook_wrap3(cand, splyra_before_perf_overflow, NULL, NULL) == HOOK_NO_ERR) {
                g_hwbp_hook_addr = cand;
                g_hwbp_hook_mode = 2;
            } else {
                cand = (void *)kallsyms_lookup_name("perf_bp_event");
                if (cand && hook_wrap2(cand, splyra_before_perf_bp_event, NULL, NULL) == HOOK_NO_ERR) {
                    g_hwbp_hook_addr = cand;
                    g_hwbp_hook_mode = 3;
                } else {
                    pr_warn("[splyra_bridge] hook perf overflow/bp failed, hwbp disabled\n");
                }
            }
        }
    }

    pr_info("[splyra_bridge] v%s loaded! kpver=0x%x magic=0x%lx exit_hook=%d buf_ops=%d mem_ops=%d hwbp_ops=%d hwbp_mode=%d\n",
            SPLYRA_KPM_VER, kpver, SPLYRA_PRCTL_MAGIC, g_exit_hook_installed,
            (g_arch_copy_from_user && g_vmalloc && g_vfree) ? 1 : 0,
            (g_access_process_vm && g_vmalloc && g_vfree) ? 1 : 0,
            (g_hwbp_hook_mode != 0) ? 1 : 0, g_hwbp_hook_mode);
    {
        char init_diag[SPLYRA_DIAG_LINE_LEN];
        snprintf(init_diag, sizeof(init_diag),
                 "init v%s kp=0x%x exit=%d mem=%d hwbp=%d(%d) uname=%d statx=%d",
                 SPLYRA_KPM_VER, kpver, g_exit_hook_installed,
                 (g_access_process_vm && g_vmalloc && g_vfree) ? 1 : 0,
                 (g_hwbp_hook_mode != 0) ? 1 : 0, g_hwbp_hook_mode,
                 g_hooked_uname, g_hooked_statx);
        splyra_diag_log(init_diag);
    }
    return 0;

fail_unhook_tgkill:
    fp_unhook_syscalln(__NR_tgkill, splyra_before_tgkill, NULL);
fail_unhook_tkill:
    fp_unhook_syscalln(__NR_tkill, splyra_before_tkill, NULL);
fail_unhook_kill:
    fp_unhook_syscalln(__NR_kill, splyra_before_kill, NULL);
fail_unhook_ptrace:
    fp_unhook_syscalln(__NR_ptrace, splyra_before_ptrace, NULL);
fail_unhook_pread64:
    fp_unhook_syscalln(__NR_pread64, splyra_before_pread64, splyra_after_pread64);
fail_unhook_read:
    fp_unhook_syscalln(__NR_read, splyra_before_read, splyra_after_read);
fail_unhook_close:
    fp_unhook_syscalln(__NR_close, splyra_before_close, NULL);
fail_unhook_getdents64:
    fp_unhook_syscalln(__NR_getdents64, splyra_before_getdents64, splyra_after_getdents64);
fail_unhook_readlinkat:
    fp_unhook_syscalln(__NR_readlinkat, splyra_before_readlinkat, splyra_after_readlinkat);
fail_unhook_newfstatat:
    fp_unhook_syscalln(__NR_newfstatat, splyra_before_newfstatat, NULL);
fail_unhook_faccessat:
    fp_unhook_syscalln(__NR_faccessat, splyra_before_faccessat, NULL);
fail_unhook_openat:
    fp_unhook_syscalln(__NR_openat, splyra_before_openat, splyra_after_openat);
fail_unhook_prctl:
    fp_unhook_syscalln(__NR_prctl, splyra_before_prctl, NULL);
fail:
    pr_err("[splyra_bridge] init hook failed: %d\n", err);
    return -1;
}

static long splyra_exit(void *__user reserved)
{
    (void)reserved;
    unhook_all_syscalls();
    pr_info("[splyra_bridge] v%s unloaded! total_hits=%llu\n",
            SPLYRA_KPM_VER, (unsigned long long)g_total_hits);
    return 0;
}

KPM_INIT(splyra_init);
KPM_CTL0(splyra_ctl0);
KPM_EXIT(splyra_exit);

#include <asm/current.h>
#include <common.h>
#include <compiler.h>
#include <hook.h>
#include <kallsyms.h>
#include <kpmodule.h>
#include <kputils.h>
#include <linux/kernel.h>
#include <linux/pid.h>
#include <linux/printk.h>
#include <linux/string.h>
#include <linux/uaccess.h>
#include <syscall.h>

#ifndef __NR_close
#define __NR_close 57
#endif
#ifndef __NR_getdents64
#define __NR_getdents64 61
#endif
#ifndef __NR_read
#define __NR_read 63
#endif
#ifndef __NR_pread64
#define __NR_pread64 67
#endif
#ifndef __NR_readlinkat
#define __NR_readlinkat 78
#endif
#ifndef __NR_newfstatat
#ifdef __NR3264_fstatat
#define __NR_newfstatat __NR3264_fstatat
#else
#define __NR_newfstatat 79
#endif
#endif
#ifndef __NR_exit_group
#define __NR_exit_group 94
#endif
#ifndef __NR_ptrace
#define __NR_ptrace 117
#endif
#ifndef __NR_kill
#define __NR_kill 129
#endif
#ifndef __NR_tkill
#define __NR_tkill 130
#endif
#ifndef __NR_tgkill
#define __NR_tgkill 131
#endif
#ifndef __NR_openat2
#define __NR_openat2 437
#endif
#ifndef __NR_faccessat2
#define __NR_faccessat2 439
#endif

#define SPLYRA_KPM_VER "0.3.0"

KPM_NAME("splyra-bridge");
KPM_VERSION(SPLYRA_KPM_VER);
KPM_LICENSE("GPL v2");
KPM_AUTHOR("Splyra");
KPM_DESCRIPTION("Splyra KernelPatch Bridge: scoped prctl IPC, anti-detection, proc filter, anti-debug");

#define SPLYRA_PRCTL_MAGIC         0x53504C59UL
#define SPLYRA_CMD_PING            1UL
#define SPLYRA_CMD_HIDE_ADD        2UL
#define SPLYRA_CMD_HIDE_DEL        3UL
#define SPLYRA_CMD_CLEAR           4UL
#define SPLYRA_CMD_LIST            5UL
#define SPLYRA_CMD_REDIRECT_ADD    6UL
#define SPLYRA_CMD_REDIRECT_DEL    7UL
#define SPLYRA_CMD_MAPS_ADD        8UL
#define SPLYRA_CMD_MAPS_DEL        9UL
#define SPLYRA_CMD_POLICY_SET      10UL
#define SPLYRA_CMD_POLICY_GET      11UL

#define SPLYRA_CMD_ADMIN_STATUS    0x100UL
#define SPLYRA_CMD_ADMIN_GRANT     0x101UL
#define SPLYRA_CMD_ADMIN_REVOKE    0x102UL
#define SPLYRA_CMD_ADMIN_CLEAR_ALL 0x103UL

#define SPLYRA_RULE_PERSIST_UID    1UL
#define SPLYRA_POLICY_ENABLE_BIT   0x100UL

#define SPLYRA_POLICY_HIDE_TRACER_PID (1U << 0)
#define SPLYRA_POLICY_BLOCK_PTRACE    (1U << 1)
#define SPLYRA_POLICY_BLOCK_SELF_KILL (1U << 2)
#define SPLYRA_POLICY_BLOCK_EXIT_GRP  (1U << 3)
#define SPLYRA_POLICY_VALID_MASK      (SPLYRA_POLICY_HIDE_TRACER_PID | \
                                       SPLYRA_POLICY_BLOCK_PTRACE | \
                                       SPLYRA_POLICY_BLOCK_SELF_KILL | \
                                       SPLYRA_POLICY_BLOCK_EXIT_GRP)

#define SPLYRA_OUT_MAX    512
#define MAX_SESSIONS      16
#define MAX_RULES         64
#define MAX_REDIRECTS     32
#define MAX_MAPS_RULES    32
#define MAX_POLICIES      32
#define MAX_TRACKED_FDS   64
#define MAX_PATTERN_LEN   64
#define MAX_REDIRECT_TO   192
#define MAX_FILTER_BUF    (256UL * 1024UL)

#define FD_KIND_NONE      0
#define FD_KIND_MAPS      1
#define FD_KIND_STATUS    2

#define PTRACE_TRACEME    0UL
#define PTRACE_ATTACH     16UL
#define PTRACE_SEIZE      0x4206UL

struct splyra_dirent64 {
    uint64_t d_ino;
    int64_t d_off;
    uint16_t d_reclen;
    uint8_t d_type;
    char d_name[1];
};

struct splyra_session {
    int active;
    uid_t uid;
    uint64_t token;
};

struct splyra_rule {
    int active;
    uid_t uid;
    pid_t owner_tgid;
    char pattern[MAX_PATTERN_LEN];
    uint64_t hits;
};

struct splyra_redirect {
    int active;
    uid_t uid;
    pid_t owner_tgid;
    char from[MAX_PATTERN_LEN];
    char to[MAX_REDIRECT_TO];
    uint64_t hits;
};

struct splyra_maps_rule {
    int active;
    uid_t uid;
    pid_t owner_tgid;
    char keyword[MAX_PATTERN_LEN];
    uint64_t hits;
};

struct splyra_policy {
    int active;
    uid_t uid;
    pid_t owner_tgid;
    uint32_t flags;
    uint64_t hits;
};

struct splyra_tracked_fd {
    int active;
    uid_t uid;
    pid_t tgid;
    int fd;
    int kind;
    uint64_t seq;
};

typedef pid_t (*task_pid_nr_ns_fn)(struct task_struct *task, enum pid_type type, struct pid_namespace *ns);
typedef unsigned long (*arch_copy_from_user_fn)(void *to, const void __user *from, unsigned long n);
typedef unsigned long (*arch_copy_to_user_fn)(void __user *to, const void *from, unsigned long n);
typedef void *(*vmalloc_fn)(unsigned long size);
typedef void (*vfree_fn)(const void *addr);

static volatile int g_lock = 0;
static volatile int g_active_rules = 0;
static volatile int g_active_redirects = 0;
static volatile int g_active_maps_rules = 0;
static volatile int g_active_policies = 0;
static volatile int g_active_tracked_fds = 0;

static struct splyra_session g_sessions[MAX_SESSIONS];
static struct splyra_rule g_rules[MAX_RULES];
static struct splyra_redirect g_redirects[MAX_REDIRECTS];
static struct splyra_maps_rule g_maps_rules[MAX_MAPS_RULES];
static struct splyra_policy g_policies[MAX_POLICIES];
static struct splyra_tracked_fd g_tracked_fds[MAX_TRACKED_FDS];
static uint64_t g_total_hits = 0;
static uint64_t g_fd_seq = 0;

static task_pid_nr_ns_fn g_task_pid_nr_ns = NULL;
static arch_copy_from_user_fn g_arch_copy_from_user = NULL;
static arch_copy_to_user_fn g_arch_copy_to_user = NULL;
static vmalloc_fn g_vmalloc = NULL;
static vfree_fn g_vfree = NULL;

static void *g_do_exit_addr = NULL;
static int g_exit_hook_installed = 0;
static int g_hooked_openat2 = 0;
static int g_hooked_faccessat2 = 0;

static inline void bridge_lock(void)
{
    while (__atomic_test_and_set(&g_lock, __ATOMIC_ACQUIRE)) {
        asm volatile("yield" ::: "memory");
    }
}

static inline void bridge_unlock(void)
{
    __atomic_clear(&g_lock, __ATOMIC_RELEASE);
}

static pid_t get_current_tgid(void)
{
    if (!g_task_pid_nr_ns)
        return 0;
    return g_task_pid_nr_ns(current, PIDTYPE_TGID, NULL);
}

static pid_t get_current_pid(void)
{
    if (!g_task_pid_nr_ns)
        return 0;
    return g_task_pid_nr_ns(current, PIDTYPE_PID, NULL);
}

static int valid_user_stack_ptr(const void *p)
{
    uintptr_t u = (uintptr_t)p;
    return p != NULL && u > 0x1000UL && u < 0x0001000000000000UL;
}

static int safe_copy_from_user(void *dst, const void __user *src, size_t n)
{
    unsigned long rem;
    if (!dst || !src || n == 0)
        return -1;
    if (!g_arch_copy_from_user)
        return -1;
    rem = g_arch_copy_from_user(dst, src, (unsigned long)n);
    return (rem == 0) ? 0 : -1;
}

static int safe_copy_to_user(void __user *dst, const void *src, size_t n)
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

static void copy_str_safe(char *dst, const char *src, size_t cap)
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

static int parse_u64_hex_str(const char *s, uint64_t *out)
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

static int parse_u32_dec_str(const char *s, uid_t *out, const char **rest)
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

static uint64_t generate_nonzero_token(void)
{
    uint64_t token = get_random_u64();
    if (token == 0)
        token = 0x53504C5952413031ULL;
    return token;
}

static void refresh_counts_locked(void)
{
    int rules = 0;
    int redirs = 0;
    int maps = 0;
    int pols = 0;
    int fds = 0;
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

    __atomic_store_n(&g_active_rules, rules, __ATOMIC_RELEASE);
    __atomic_store_n(&g_active_redirects, redirs, __ATOMIC_RELEASE);
    __atomic_store_n(&g_active_maps_rules, maps, __ATOMIC_RELEASE);
    __atomic_store_n(&g_active_policies, pols, __ATOMIC_RELEASE);
    __atomic_store_n(&g_active_tracked_fds, fds, __ATOMIC_RELEASE);
}

static int is_authorized_locked(uid_t uid, uint64_t token)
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

static int upsert_session_locked(uid_t uid, uint64_t token)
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

static void clear_uid_rules_locked(uid_t uid, pid_t match_tgid, int all_tgids, int *removed_out)
{
    int removed = 0;
    int i;

    for (i = 0; i < MAX_RULES; i++) {
        if (g_rules[i].active && g_rules[i].uid == uid &&
            (all_tgids || g_rules[i].owner_tgid == 0 || g_rules[i].owner_tgid == match_tgid)) {
            g_rules[i].active = 0;
            g_rules[i].owner_tgid = 0;
            g_rules[i].pattern[0] = '\0';
            removed++;
        }
    }
    for (i = 0; i < MAX_REDIRECTS; i++) {
        if (g_redirects[i].active && g_redirects[i].uid == uid &&
            (all_tgids || g_redirects[i].owner_tgid == 0 || g_redirects[i].owner_tgid == match_tgid)) {
            g_redirects[i].active = 0;
            g_redirects[i].owner_tgid = 0;
            g_redirects[i].from[0] = '\0';
            g_redirects[i].to[0] = '\0';
            removed++;
        }
    }
    for (i = 0; i < MAX_MAPS_RULES; i++) {
        if (g_maps_rules[i].active && g_maps_rules[i].uid == uid &&
            (all_tgids || g_maps_rules[i].owner_tgid == 0 || g_maps_rules[i].owner_tgid == match_tgid)) {
            g_maps_rules[i].active = 0;
            g_maps_rules[i].owner_tgid = 0;
            g_maps_rules[i].keyword[0] = '\0';
            removed++;
        }
    }
    for (i = 0; i < MAX_POLICIES; i++) {
        if (g_policies[i].active && g_policies[i].uid == uid &&
            (all_tgids || g_policies[i].owner_tgid == 0 || g_policies[i].owner_tgid == match_tgid)) {
            g_policies[i].active = 0;
            g_policies[i].owner_tgid = 0;
            g_policies[i].flags = 0;
            removed++;
        }
    }
    for (i = 0; i < MAX_TRACKED_FDS; i++) {
        if (g_tracked_fds[i].active && g_tracked_fds[i].uid == uid &&
            (all_tgids || g_tracked_fds[i].tgid == match_tgid)) {
            g_tracked_fds[i].active = 0;
        }
    }
    refresh_counts_locked();
    if (removed_out)
        *removed_out = removed;
}

static int revoke_uid_locked(uid_t uid, int *revoked_sess_out, int *removed_rules_out)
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
    clear_uid_rules_locked(uid, 0, 1, &removed_rules);
    if (revoked_sess_out)
        *revoked_sess_out = revoked_sess;
    if (removed_rules_out)
        *removed_rules_out = removed_rules;
    return revoked_sess + removed_rules;
}

static void clear_all_state_locked(void)
{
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
    for (i = 0; i < MAX_TRACKED_FDS; i++) {
        g_tracked_fds[i].active = 0;
    }
    g_total_hits = 0;
    refresh_counts_locked();
}

static int uid_has_hide_rules_locked(uid_t uid, pid_t tgid)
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

static int uid_has_redirects_locked(uid_t uid, pid_t tgid)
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

static int uid_has_maps_rules_locked(uid_t uid, pid_t tgid)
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

static uint32_t get_effective_policy_locked(uid_t uid, pid_t tgid)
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

static void record_policy_hit_locked(uid_t uid, pid_t tgid, uint32_t bit)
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

static int classify_proc_path(const char *path)
{
    const char *p;
    if (!path || strncmp(path, "/proc/", 6) != 0)
        return FD_KIND_NONE;
    p = path + 6;
    if (strncmp(p, "self/", 5) == 0) {
        p += 5;
    } else if (strncmp(p, "thread-self/", 12) == 0) {
        p += 12;
    } else {
        size_t digits = 0;
        while (p[digits] >= '0' && p[digits] <= '9')
            digits++;
        if (digits == 0 || p[digits] != '/')
            return FD_KIND_NONE;
        p += digits + 1;
    }

    if (strcmp(p, "maps") == 0 || strcmp(p, "smaps") == 0)
        return FD_KIND_MAPS;
    if (strcmp(p, "status") == 0)
        return FD_KIND_STATUS;
    if (strncmp(p, "task/", 5) == 0) {
        const char *slash = strchr(p + 5, '/');
        if (slash && strcmp(slash + 1, "status") == 0)
            return FD_KIND_STATUS;
    }
    return FD_KIND_NONE;
}

static void track_fd(uid_t uid, pid_t tgid, int fd, int kind)
{
    int slot = -1;
    int oldest = 0;
    uint64_t min_seq = ~0ULL;
    int i;

    if (fd < 0 || kind == FD_KIND_NONE)
        return;

    bridge_lock();
    for (i = 0; i < MAX_TRACKED_FDS; i++) {
        if (g_tracked_fds[i].active && g_tracked_fds[i].tgid == tgid && g_tracked_fds[i].fd == fd) {
            slot = i;
            break;
        }
    }
    if (slot < 0) {
        for (i = 0; i < MAX_TRACKED_FDS; i++) {
            if (!g_tracked_fds[i].active) {
                slot = i;
                break;
            }
            if (g_tracked_fds[i].seq < min_seq) {
                min_seq = g_tracked_fds[i].seq;
                oldest = i;
            }
        }
        if (slot < 0)
            slot = oldest;
    }
    g_tracked_fds[slot].active = 1;
    g_tracked_fds[slot].uid = uid;
    g_tracked_fds[slot].tgid = tgid;
    g_tracked_fds[slot].fd = fd;
    g_tracked_fds[slot].kind = kind;
    g_tracked_fds[slot].seq = ++g_fd_seq;
    refresh_counts_locked();
    bridge_unlock();
}

static void untrack_fd(pid_t tgid, int fd)
{
    int i;
    int changed = 0;
    if (fd < 0 || __atomic_load_n(&g_active_tracked_fds, __ATOMIC_RELAXED) <= 0)
        return;
    bridge_lock();
    for (i = 0; i < MAX_TRACKED_FDS; i++) {
        if (g_tracked_fds[i].active && g_tracked_fds[i].tgid == tgid && g_tracked_fds[i].fd == fd) {
            g_tracked_fds[i].active = 0;
            changed = 1;
        }
    }
    if (changed)
        refresh_counts_locked();
    bridge_unlock();
}

static int find_tracked_fd(uid_t uid, pid_t tgid, int fd)
{
    int i;
    int kind = FD_KIND_NONE;
    if (fd < 0 || __atomic_load_n(&g_active_tracked_fds, __ATOMIC_RELAXED) <= 0)
        return FD_KIND_NONE;
    bridge_lock();
    for (i = 0; i < MAX_TRACKED_FDS; i++) {
        if (g_tracked_fds[i].active &&
            g_tracked_fds[i].uid == uid &&
            g_tracked_fds[i].tgid == tgid &&
            g_tracked_fds[i].fd == fd) {
            kind = g_tracked_fds[i].kind;
            break;
        }
    }
    bridge_unlock();
    return kind;
}

static void handle_path_syscall(hook_fargs4_t *args, const char *tag, int is_open)
{
    const char __user *filename;
    char path[256];
    char redir_to[MAX_REDIRECT_TO];
    uid_t uid;
    pid_t tgid;
    int has_hide;
    int has_redir;
    int has_maps;
    uint32_t pol;
    long n;
    int i;

    if (is_open)
        args->local.data0 = FD_KIND_NONE;

    if (__atomic_load_n(&g_active_rules, __ATOMIC_RELAXED) <= 0 &&
        __atomic_load_n(&g_active_redirects, __ATOMIC_RELAXED) <= 0 &&
        (!is_open || (__atomic_load_n(&g_active_maps_rules, __ATOMIC_RELAXED) <= 0 &&
                      __atomic_load_n(&g_active_policies, __ATOMIC_RELAXED) <= 0))) {
        return;
    }

    filename = (const char __user *)syscall_argn(args, 1);
    if (!filename)
        return;

    uid = current_uid();
    tgid = get_current_tgid();

    bridge_lock();
    has_hide = uid_has_hide_rules_locked(uid, tgid);
    has_redir = uid_has_redirects_locked(uid, tgid);
    has_maps = is_open ? uid_has_maps_rules_locked(uid, tgid) : 0;
    pol = is_open ? get_effective_policy_locked(uid, tgid) : 0;
    bridge_unlock();

    if (!has_hide && !has_redir && !has_maps && (pol & SPLYRA_POLICY_HIDE_TRACER_PID) == 0)
        return;

    n = compat_strncpy_from_user(path, filename, sizeof(path) - 1);
    if (n <= 0)
        return;
    path[sizeof(path) - 1] = '\0';

    if (has_hide) {
        bridge_lock();
        for (i = 0; i < MAX_RULES; i++) {
            if (g_rules[i].active && g_rules[i].uid == uid &&
                (g_rules[i].owner_tgid == 0 || g_rules[i].owner_tgid == tgid) &&
                g_rules[i].pattern[0] != '\0' &&
                strstr(path, g_rules[i].pattern) != NULL) {
                g_rules[i].hits++;
                g_total_hits++;
                bridge_unlock();
                pr_info("[splyra_bridge] %s blocked uid=%u tgid=%d path=%s\n", tag, uid, tgid, path);
                args->skip_origin = 1;
                args->ret = (uint64_t)-ENOENT;
                return;
            }
        }
        bridge_unlock();
    }

    if (has_redir) {
        int matched = 0;
        redir_to[0] = '\0';
        bridge_lock();
        for (i = 0; i < MAX_REDIRECTS; i++) {
            if (g_redirects[i].active && g_redirects[i].uid == uid &&
                (g_redirects[i].owner_tgid == 0 || g_redirects[i].owner_tgid == tgid) &&
                g_redirects[i].from[0] != '\0' &&
                strstr(path, g_redirects[i].from) != NULL &&
                strcmp(path, g_redirects[i].to) != 0) {
                g_redirects[i].hits++;
                g_total_hits++;
                copy_str_safe(redir_to, g_redirects[i].to, sizeof(redir_to));
                matched = 1;
                break;
            }
        }
        bridge_unlock();

        if (matched && redir_to[0] != '\0') {
            int rlen = (int)strlen(redir_to) + 1;
            void *__user user_dst = copy_to_user_stack(redir_to, rlen);
            if (valid_user_stack_ptr(user_dst)) {
                set_syscall_argn(args, 1, (uint64_t)user_dst);
                pr_info("[splyra_bridge] %s redirect uid=%u %s -> %s\n", tag, uid, path, redir_to);
                copy_str_safe(path, redir_to, sizeof(path));
            }
        }
    }

    if (is_open && (has_maps || (pol & SPLYRA_POLICY_HIDE_TRACER_PID) != 0)) {
        int kind = classify_proc_path(path);
        if ((kind == FD_KIND_MAPS && has_maps) ||
            (kind == FD_KIND_STATUS && (pol & SPLYRA_POLICY_HIDE_TRACER_PID) != 0)) {
            args->local.data0 = (uint64_t)kind;
            args->local.data1 = (uint64_t)uid;
            args->local.data2 = (uint64_t)tgid;
        }
    }
}

static void after_open_common(hook_fargs4_t *args)
{
    int kind = (int)args->local.data0;
    long fd_ret = (long)args->ret;
    if (kind == FD_KIND_NONE || fd_ret < 0)
        return;
    track_fd((uid_t)args->local.data1, (pid_t)args->local.data2, (int)fd_ret, kind);
}

static void before_openat(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    handle_path_syscall(args, "openat", 1);
}

static void after_openat(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    after_open_common(args);
}

static void before_openat2(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    handle_path_syscall(args, "openat2", 1);
}

static void after_openat2(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    after_open_common(args);
}

static void before_faccessat(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    handle_path_syscall(args, "faccessat", 0);
}

static void before_faccessat2(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    handle_path_syscall(args, "faccessat2", 0);
}

static void before_newfstatat(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    handle_path_syscall(args, "newfstatat", 0);
}

static void before_readlinkat(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    handle_path_syscall(args, "readlinkat", 0);
}

static void before_getdents64(hook_fargs3_t *args, void *udata)
{
    uid_t uid;
    pid_t tgid;
    int has_hide;
    void __user *dirp;

    (void)udata;
    args->local.data3 = 0;
    if (__atomic_load_n(&g_active_rules, __ATOMIC_RELAXED) <= 0)
        return;
    if (!g_arch_copy_from_user || !g_vmalloc || !g_vfree)
        return;

    dirp = (void __user *)syscall_argn(args, 1);
    if (!dirp)
        return;

    uid = current_uid();
    tgid = get_current_tgid();
    bridge_lock();
    has_hide = uid_has_hide_rules_locked(uid, tgid);
    bridge_unlock();
    if (!has_hide)
        return;

    args->local.data0 = (uint64_t)dirp;
    args->local.data1 = (uint64_t)uid;
    args->local.data2 = (uint64_t)tgid;
    args->local.data3 = 1;
}

static void after_getdents64(hook_fargs3_t *args, void *udata)
{
    long total;
    void __user *dirp;
    uid_t uid;
    pid_t tgid;
    uint8_t *kbuf;
    size_t pos = 0;
    size_t out_pos = 0;
    int modified = 0;
    int i;

    (void)udata;
    if (args->local.data3 == 0)
        return;

    total = (long)args->ret;
    if (total <= 0 || (unsigned long)total > MAX_FILTER_BUF)
        return;

    dirp = (void __user *)args->local.data0;
    uid = (uid_t)args->local.data1;
    tgid = (pid_t)args->local.data2;

    kbuf = (uint8_t *)g_vmalloc((unsigned long)total);
    if (!kbuf)
        return;

    if (safe_copy_from_user(kbuf, dirp, (size_t)total) != 0) {
        g_vfree(kbuf);
        return;
    }

    while (pos + offsetof(struct splyra_dirent64, d_name) < (size_t)total) {
        struct splyra_dirent64 *d = (struct splyra_dirent64 *)(kbuf + pos);
        uint16_t reclen = d->d_reclen;
        size_t name_cap;
        char name_buf[256];
        size_t nlen = 0;
        int hidden = 0;

        if (reclen < offsetof(struct splyra_dirent64, d_name) || pos + reclen > (size_t)total)
            break;

        name_cap = reclen - offsetof(struct splyra_dirent64, d_name);
        if (name_cap >= sizeof(name_buf))
            name_cap = sizeof(name_buf) - 1;
        while (nlen < name_cap && d->d_name[nlen] != '\0') {
            name_buf[nlen] = d->d_name[nlen];
            nlen++;
        }
        name_buf[nlen] = '\0';

        if (nlen > 0) {
            bridge_lock();
            for (i = 0; i < MAX_RULES; i++) {
                if (g_rules[i].active && g_rules[i].uid == uid &&
                    (g_rules[i].owner_tgid == 0 || g_rules[i].owner_tgid == tgid) &&
                    g_rules[i].pattern[0] != '\0' &&
                    strstr(name_buf, g_rules[i].pattern) != NULL) {
                    g_rules[i].hits++;
                    g_total_hits++;
                    hidden = 1;
                    break;
                }
            }
            bridge_unlock();
        }

        if (hidden) {
            modified = 1;
        } else {
            if (out_pos != pos)
                memmove(kbuf + out_pos, kbuf + pos, reclen);
            out_pos += reclen;
        }
        pos += reclen;
    }

    if (modified && pos == (size_t)total) {
        if (out_pos == 0 || safe_copy_to_user(dirp, kbuf, out_pos) == 0) {
            args->ret = (uint64_t)out_pos;
        }
    }

    g_vfree(kbuf);
}

static void before_close(hook_fargs1_t *args, void *udata)
{
    int fd;
    (void)udata;
    if (__atomic_load_n(&g_active_tracked_fds, __ATOMIC_RELAXED) <= 0)
        return;
    fd = (int)syscall_argn(args, 0);
    untrack_fd(get_current_tgid(), fd);
}

static void before_read_common(hook_fargs4_t *args)
{
    int fd;
    void __user *ubuf;
    uid_t uid;
    pid_t tgid;
    int kind;

    args->local.data0 = FD_KIND_NONE;
    if (__atomic_load_n(&g_active_tracked_fds, __ATOMIC_RELAXED) <= 0)
        return;
    if (!g_arch_copy_from_user || !g_vmalloc || !g_vfree)
        return;

    fd = (int)syscall_argn(args, 0);
    ubuf = (void __user *)syscall_argn(args, 1);
    if (!ubuf || fd < 0)
        return;

    uid = current_uid();
    tgid = get_current_tgid();
    kind = find_tracked_fd(uid, tgid, fd);
    if (kind == FD_KIND_NONE)
        return;

    args->local.data0 = (uint64_t)kind;
    args->local.data1 = (uint64_t)ubuf;
    args->local.data2 = (uint64_t)uid;
    args->local.data3 = (uint64_t)tgid;
}

static int filter_status_buf(char *kbuf, size_t *len_io, uid_t uid, pid_t tgid)
{
    size_t len = *len_io;
    size_t pos = 0;
    int modified = 0;

    while (pos < len) {
        size_t line_start = pos;
        size_t line_end = pos;
        while (line_end < len && kbuf[line_end] != '\n')
            line_end++;

        if (line_end - line_start >= 10 && strncmp(kbuf + line_start, "TracerPid:", 10) == 0) {
            size_t p = line_start + 10;
            size_t d_start;
            size_t d_end;
            while (p < line_end && (kbuf[p] == ' ' || kbuf[p] == '\t'))
                p++;
            d_start = p;
            d_end = p;
            while (d_end < line_end && kbuf[d_end] >= '0' && kbuf[d_end] <= '9')
                d_end++;

            if (d_end > d_start && !(d_end - d_start == 1 && kbuf[d_start] == '0')) {
                size_t drop = (d_end - d_start) - 1;
                kbuf[d_start] = '0';
                if (drop > 0) {
                    memmove(kbuf + d_start + 1, kbuf + d_end, (len - d_end) + 1);
                    len -= drop;
                }
                modified = 1;
                bridge_lock();
                record_policy_hit_locked(uid, tgid, SPLYRA_POLICY_HIDE_TRACER_PID);
                bridge_unlock();
            }
            break;
        }
        pos = (line_end < len) ? (line_end + 1) : len;
    }

    *len_io = len;
    return modified;
}

static int filter_maps_buf(char *kbuf, size_t *len_io, uid_t uid, pid_t tgid)
{
    size_t len = *len_io;
    size_t pos = 0;
    size_t out_pos = 0;
    int modified = 0;
    int i;

    while (pos < len) {
        size_t line_start = pos;
        size_t line_end = pos;
        size_t chunk_len;
        char saved;
        int drop = 0;

        while (line_end < len && kbuf[line_end] != '\n')
            line_end++;
        chunk_len = (line_end < len) ? (line_end - line_start + 1) : (line_end - line_start);

        saved = kbuf[line_end];
        kbuf[line_end] = '\0';
        bridge_lock();
        for (i = 0; i < MAX_MAPS_RULES; i++) {
            if (g_maps_rules[i].active && g_maps_rules[i].uid == uid &&
                (g_maps_rules[i].owner_tgid == 0 || g_maps_rules[i].owner_tgid == tgid) &&
                g_maps_rules[i].keyword[0] != '\0' &&
                strstr(kbuf + line_start, g_maps_rules[i].keyword) != NULL) {
                g_maps_rules[i].hits++;
                g_total_hits++;
                drop = 1;
                break;
            }
        }
        bridge_unlock();
        kbuf[line_end] = saved;

        if (drop) {
            modified = 1;
        } else {
            if (out_pos != line_start)
                memmove(kbuf + out_pos, kbuf + line_start, chunk_len);
            out_pos += chunk_len;
        }
        pos = line_start + chunk_len;
    }

    if (modified && out_pos == 0) {
        kbuf[0] = '\n';
        out_pos = 1;
    }
    *len_io = out_pos;
    return modified;
}

static void after_read_common(hook_fargs4_t *args)
{
    int kind = (int)args->local.data0;
    long orig_len = (long)args->ret;
    void __user *ubuf;
    uid_t uid;
    pid_t tgid;
    char *kbuf;
    size_t cur_len;
    int modified = 0;

    if (kind == FD_KIND_NONE || orig_len <= 0 || (unsigned long)orig_len > MAX_FILTER_BUF)
        return;

    ubuf = (void __user *)args->local.data1;
    uid = (uid_t)args->local.data2;
    tgid = (pid_t)args->local.data3;

    kbuf = (char *)g_vmalloc((unsigned long)orig_len + 1);
    if (!kbuf)
        return;

    if (safe_copy_from_user(kbuf, ubuf, (size_t)orig_len) != 0) {
        g_vfree(kbuf);
        return;
    }
    kbuf[orig_len] = '\0';
    cur_len = (size_t)orig_len;

    if (kind == FD_KIND_STATUS) {
        uint32_t pol;
        bridge_lock();
        pol = get_effective_policy_locked(uid, tgid);
        bridge_unlock();
        if ((pol & SPLYRA_POLICY_HIDE_TRACER_PID) != 0)
            modified = filter_status_buf(kbuf, &cur_len, uid, tgid);
    } else if (kind == FD_KIND_MAPS) {
        modified = filter_maps_buf(kbuf, &cur_len, uid, tgid);
    }

    if (modified && cur_len > 0) {
        if (safe_copy_to_user(ubuf, kbuf, cur_len) == 0)
            args->ret = (uint64_t)cur_len;
    }

    g_vfree(kbuf);
}

static void before_read(hook_fargs3_t *args, void *udata)
{
    (void)udata;
    before_read_common((hook_fargs4_t *)args);
}

static void after_read(hook_fargs3_t *args, void *udata)
{
    (void)udata;
    after_read_common((hook_fargs4_t *)args);
}

static void before_pread64(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    before_read_common(args);
}

static void after_pread64(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    after_read_common(args);
}

static void before_ptrace(hook_fargs4_t *args, void *udata)
{
    unsigned long req;
    uid_t uid;
    pid_t tgid;
    uint32_t pol;

    (void)udata;
    if (__atomic_load_n(&g_active_policies, __ATOMIC_RELAXED) <= 0)
        return;

    uid = current_uid();
    tgid = get_current_tgid();
    bridge_lock();
    pol = get_effective_policy_locked(uid, tgid);
    bridge_unlock();
    if ((pol & SPLYRA_POLICY_BLOCK_PTRACE) == 0)
        return;

    req = (unsigned long)syscall_argn(args, 0);
    if (req == PTRACE_TRACEME) {
        bridge_lock();
        record_policy_hit_locked(uid, tgid, SPLYRA_POLICY_BLOCK_PTRACE);
        bridge_unlock();
        args->skip_origin = 1;
        args->ret = 0;
        pr_info("[splyra_bridge] blocked PTRACE_TRACEME uid=%u tgid=%d\n", uid, tgid);
    } else if (req == PTRACE_ATTACH || req == PTRACE_SEIZE) {
        bridge_lock();
        record_policy_hit_locked(uid, tgid, SPLYRA_POLICY_BLOCK_PTRACE);
        bridge_unlock();
        args->skip_origin = 1;
        args->ret = (uint64_t)-EPERM;
        pr_info("[splyra_bridge] blocked ptrace req=0x%lx uid=%u tgid=%d\n", req, uid, tgid);
    }
}

static int is_fatal_signal(int sig)
{
    switch (sig) {
    case 4:  /* SIGILL */
    case 5:  /* SIGTRAP */
    case 6:  /* SIGABRT */
    case 7:  /* SIGBUS */
    case 8:  /* SIGFPE */
    case 9:  /* SIGKILL */
    case 11: /* SIGSEGV */
    case 15: /* SIGTERM */
    case 31: /* SIGSYS */
        return 1;
    default:
        return 0;
    }
}

static void before_kill(hook_fargs2_t *args, void *udata)
{
    pid_t target_pid;
    int sig;
    uid_t uid;
    pid_t tgid;
    uint32_t pol;

    (void)udata;
    if (__atomic_load_n(&g_active_policies, __ATOMIC_RELAXED) <= 0)
        return;

    sig = (int)syscall_argn(args, 1);
    if (!is_fatal_signal(sig))
        return;

    uid = current_uid();
    tgid = get_current_tgid();
    target_pid = (pid_t)syscall_argn(args, 0);
    if (target_pid != tgid && target_pid != 0 && target_pid != -tgid)
        return;

    bridge_lock();
    pol = get_effective_policy_locked(uid, tgid);
    if ((pol & SPLYRA_POLICY_BLOCK_SELF_KILL) != 0) {
        record_policy_hit_locked(uid, tgid, SPLYRA_POLICY_BLOCK_SELF_KILL);
        bridge_unlock();
        args->skip_origin = 1;
        args->ret = 0;
        pr_info("[splyra_bridge] blocked self kill(pid=%d, sig=%d) uid=%u tgid=%d\n",
                target_pid, sig, uid, tgid);
        return;
    }
    bridge_unlock();
}

static void before_tkill(hook_fargs2_t *args, void *udata)
{
    pid_t tid;
    int sig;
    uid_t uid;
    pid_t tgid;
    uint32_t pol;

    (void)udata;
    if (__atomic_load_n(&g_active_policies, __ATOMIC_RELAXED) <= 0)
        return;

    tid = (pid_t)syscall_argn(args, 0);
    sig = (int)syscall_argn(args, 1);
    if (tid <= 0 || !is_fatal_signal(sig))
        return;

    uid = current_uid();
    tgid = get_current_tgid();
    bridge_lock();
    pol = get_effective_policy_locked(uid, tgid);
    if ((pol & SPLYRA_POLICY_BLOCK_SELF_KILL) != 0) {
        record_policy_hit_locked(uid, tgid, SPLYRA_POLICY_BLOCK_SELF_KILL);
        bridge_unlock();
        args->skip_origin = 1;
        args->ret = 0;
        pr_info("[splyra_bridge] blocked tkill(tid=%d, sig=%d) uid=%u tgid=%d\n",
                tid, sig, uid, tgid);
        return;
    }
    bridge_unlock();
}

static void before_tgkill(hook_fargs3_t *args, void *udata)
{
    pid_t target_tgid;
    int sig;
    uid_t uid;
    pid_t tgid;
    uint32_t pol;

    (void)udata;
    if (__atomic_load_n(&g_active_policies, __ATOMIC_RELAXED) <= 0)
        return;

    target_tgid = (pid_t)syscall_argn(args, 0);
    sig = (int)syscall_argn(args, 2);
    if (!is_fatal_signal(sig))
        return;

    uid = current_uid();
    tgid = get_current_tgid();
    if (target_tgid != tgid)
        return;

    bridge_lock();
    pol = get_effective_policy_locked(uid, tgid);
    if ((pol & SPLYRA_POLICY_BLOCK_SELF_KILL) != 0) {
        record_policy_hit_locked(uid, tgid, SPLYRA_POLICY_BLOCK_SELF_KILL);
        bridge_unlock();
        args->skip_origin = 1;
        args->ret = 0;
        pr_info("[splyra_bridge] blocked self tgkill(tgid=%d, sig=%d) uid=%u\n",
                target_tgid, sig, uid);
        return;
    }
    bridge_unlock();
}

static void before_exit_group(hook_fargs1_t *args, void *udata)
{
    int status;
    uid_t uid;
    pid_t tgid;
    uint32_t pol;

    (void)udata;
    if (__atomic_load_n(&g_active_policies, __ATOMIC_RELAXED) <= 0)
        return;

    status = (int)syscall_argn(args, 0);
    uid = current_uid();
    tgid = get_current_tgid();

    bridge_lock();
    pol = get_effective_policy_locked(uid, tgid);
    if ((pol & SPLYRA_POLICY_BLOCK_EXIT_GRP) != 0 ||
        ((pol & SPLYRA_POLICY_BLOCK_SELF_KILL) != 0 && status != 0)) {
        record_policy_hit_locked(uid, tgid,
                                 (pol & SPLYRA_POLICY_BLOCK_EXIT_GRP) ? SPLYRA_POLICY_BLOCK_EXIT_GRP : SPLYRA_POLICY_BLOCK_SELF_KILL);
        bridge_unlock();
        args->skip_origin = 1;
        args->ret = 0;
        pr_info("[splyra_bridge] blocked exit_group(%d) uid=%u tgid=%d\n", status, uid, tgid);
        return;
    }
    bridge_unlock();
}

static void before_do_exit(hook_fargs1_t *args, void *udata)
{
    pid_t pid;
    pid_t tgid;
    int removed = 0;
    int i;

    (void)args;
    (void)udata;
    if (__atomic_load_n(&g_active_rules, __ATOMIC_RELAXED) <= 0 &&
        __atomic_load_n(&g_active_redirects, __ATOMIC_RELAXED) <= 0 &&
        __atomic_load_n(&g_active_maps_rules, __ATOMIC_RELAXED) <= 0 &&
        __atomic_load_n(&g_active_policies, __ATOMIC_RELAXED) <= 0 &&
        __atomic_load_n(&g_active_tracked_fds, __ATOMIC_RELAXED) <= 0) {
        return;
    }

    pid = get_current_pid();
    tgid = get_current_tgid();
    if (tgid <= 0 || pid != tgid)
        return;

    bridge_lock();
    for (i = 0; i < MAX_RULES; i++) {
        if (g_rules[i].active && g_rules[i].owner_tgid == tgid) {
            g_rules[i].active = 0;
            g_rules[i].owner_tgid = 0;
            g_rules[i].pattern[0] = '\0';
            removed++;
        }
    }
    for (i = 0; i < MAX_REDIRECTS; i++) {
        if (g_redirects[i].active && g_redirects[i].owner_tgid == tgid) {
            g_redirects[i].active = 0;
            g_redirects[i].owner_tgid = 0;
            g_redirects[i].from[0] = '\0';
            g_redirects[i].to[0] = '\0';
            removed++;
        }
    }
    for (i = 0; i < MAX_MAPS_RULES; i++) {
        if (g_maps_rules[i].active && g_maps_rules[i].owner_tgid == tgid) {
            g_maps_rules[i].active = 0;
            g_maps_rules[i].owner_tgid = 0;
            g_maps_rules[i].keyword[0] = '\0';
            removed++;
        }
    }
    for (i = 0; i < MAX_POLICIES; i++) {
        if (g_policies[i].active && g_policies[i].owner_tgid == tgid) {
            g_policies[i].active = 0;
            g_policies[i].owner_tgid = 0;
            g_policies[i].flags = 0;
            removed++;
        }
    }
    for (i = 0; i < MAX_TRACKED_FDS; i++) {
        if (g_tracked_fds[i].active && g_tracked_fds[i].tgid == tgid) {
            g_tracked_fds[i].active = 0;
        }
    }
    refresh_counts_locked();
    bridge_unlock();

    if (removed > 0)
        pr_info("[splyra_bridge] auto-cleaned %d rule(s) on process exit tgid=%d\n", removed, tgid);
}

static long handle_admin_prctl(unsigned long cmd, uint64_t arg2, const char __user *in_user, char __user *out_user)
{
    char resp[SPLYRA_OUT_MAX];
    char hex_in[32];
    int i;

    switch (cmd) {
    case SPLYRA_CMD_ADMIN_STATUS: {
        int sessions = 0;
        int rules = 0;
        uint64_t hits;
        int len;

        bridge_lock();
        for (i = 0; i < MAX_SESSIONS; i++) {
            if (g_sessions[i].active)
                sessions++;
        }
        rules = __atomic_load_n(&g_active_rules, __ATOMIC_RELAXED) +
                __atomic_load_n(&g_active_redirects, __ATOMIC_RELAXED) +
                __atomic_load_n(&g_active_maps_rules, __ATOMIC_RELAXED) +
                __atomic_load_n(&g_active_policies, __ATOMIC_RELAXED);
        hits = g_total_hits;
        bridge_unlock();

        len = snprintf(resp, sizeof(resp),
                       "splyra-bridge %s kpver=0x%x sessions=%d rules=%d hits=%llu exit_hook=%d",
                       SPLYRA_KPM_VER, kpver, sessions, rules,
                       (unsigned long long)hits, g_exit_hook_installed);
        if (len < 0)
            len = 0;
        if (len >= (int)sizeof(resp))
            len = (int)sizeof(resp) - 1;
        resp[len] = '\0';
        if (out_user)
            (void)compat_copy_to_user(out_user, resp, len + 1);
        return 0;
    }
    case SPLYRA_CMD_ADMIN_GRANT: {
        uid_t target_uid = (uid_t)arg2;
        uint64_t token = 0;
        int slot;
        int len;

        if (target_uid == 0)
            return -EINVAL;

        if (in_user) {
            long n = compat_strncpy_from_user(hex_in, in_user, sizeof(hex_in) - 1);
            if (n <= 0)
                return -EINVAL;
            hex_in[sizeof(hex_in) - 1] = '\0';
            if (parse_u64_hex_str(hex_in, &token) != 0 || token == 0)
                return -EINVAL;
        } else {
            token = generate_nonzero_token();
        }

        bridge_lock();
        slot = upsert_session_locked(target_uid, token);
        bridge_unlock();

        if (slot < 0)
            return -ENOSPC;

        len = snprintf(resp, sizeof(resp), "%016llx", (unsigned long long)token);
        if (len < 0)
            len = 0;
        if (len >= (int)sizeof(resp))
            len = (int)sizeof(resp) - 1;
        resp[len] = '\0';
        if (out_user)
            (void)compat_copy_to_user(out_user, resp, len + 1);
        pr_info("[splyra_bridge] admin granted uid=%u slot=%d\n", target_uid, slot);
        return 0;
    }
    case SPLYRA_CMD_ADMIN_REVOKE: {
        uid_t target_uid = (uid_t)arg2;
        int revoked_sess = 0;
        int removed_rules = 0;
        int len;

        bridge_lock();
        (void)revoke_uid_locked(target_uid, &revoked_sess, &removed_rules);
        bridge_unlock();

        len = snprintf(resp, sizeof(resp), "revoked uid=%u sessions=%d rules=%d",
                       target_uid, revoked_sess, removed_rules);
        if (len < 0)
            len = 0;
        if (len >= (int)sizeof(resp))
            len = (int)sizeof(resp) - 1;
        resp[len] = '\0';
        if (out_user)
            (void)compat_copy_to_user(out_user, resp, len + 1);
        pr_info("[splyra_bridge] admin revoked uid=%u sessions=%d rules=%d\n",
                target_uid, revoked_sess, removed_rules);
        return 0;
    }
    case SPLYRA_CMD_ADMIN_CLEAR_ALL: {
        int len;
        bridge_lock();
        clear_all_state_locked();
        bridge_unlock();

        len = snprintf(resp, sizeof(resp), "cleared");
        if (len < 0)
            len = 0;
        if (len >= (int)sizeof(resp))
            len = (int)sizeof(resp) - 1;
        resp[len] = '\0';
        if (out_user)
            (void)compat_copy_to_user(out_user, resp, len + 1);
        pr_info("[splyra_bridge] admin cleared all sessions and rules\n");
        return 0;
    }
    default:
        return -EINVAL;
    }
}

static void before_prctl(hook_fargs5_t *args, void *udata)
{
    unsigned long magic = (unsigned long)syscall_argn(args, 0);
    unsigned long cmd;
    uint64_t token;
    const char __user *in_user;
    char __user *out_user;
    uid_t uid;
    pid_t tgid;
    int authorized;
    long rc = -EINVAL;
    char pat[MAX_PATTERN_LEN];
    char redir_in[MAX_PATTERN_LEN + MAX_REDIRECT_TO + 4];
    char resp[SPLYRA_OUT_MAX];
    int i;

    (void)udata;
    if (magic != SPLYRA_PRCTL_MAGIC)
        return;

    cmd = (unsigned long)syscall_argn(args, 1);
    token = (uint64_t)syscall_argn(args, 2);
    in_user = (const char __user *)syscall_argn(args, 3);
    out_user = (char __user *)syscall_argn(args, 4);
    uid = current_uid();

    if (cmd >= 0x100UL) {
        if (uid != 0)
            return;
        rc = handle_admin_prctl(cmd, token, in_user, out_user);
        args->skip_origin = 1;
        args->ret = (uint64_t)rc;
        return;
    }

    bridge_lock();
    authorized = is_authorized_locked(uid, token);
    bridge_unlock();

    if (!authorized)
        return;

    tgid = get_current_tgid();

    switch (cmd) {
    case SPLYRA_CMD_PING: {
        int len = snprintf(resp, sizeof(resp), "splyra-bridge %s kpver=0x%x uid=%u tgid=%d",
                           SPLYRA_KPM_VER, kpver, uid, tgid);
        if (len < 0)
            len = 0;
        if (len >= (int)sizeof(resp))
            len = (int)sizeof(resp) - 1;
        resp[len] = '\0';
        if (out_user)
            (void)compat_copy_to_user(out_user, resp, len + 1);
        rc = 0;
        break;
    }
    case SPLYRA_CMD_HIDE_ADD: {
        unsigned long flags = (unsigned long)out_user;
        pid_t rule_tgid = (flags & SPLYRA_RULE_PERSIST_UID) ? 0 : tgid;
        long n;
        int slot = -1;
        if (!in_user) {
            rc = -EINVAL;
            break;
        }
        n = compat_strncpy_from_user(pat, in_user, sizeof(pat) - 1);
        if (n <= 0) {
            rc = -EINVAL;
            break;
        }
        pat[sizeof(pat) - 1] = '\0';
        if (pat[0] == '\0') {
            rc = -EINVAL;
            break;
        }
        bridge_lock();
        if (!is_authorized_locked(uid, token)) {
            bridge_unlock();
            return;
        }
        for (i = 0; i < MAX_RULES; i++) {
            if (g_rules[i].active && g_rules[i].uid == uid &&
                g_rules[i].owner_tgid == rule_tgid &&
                strcmp(g_rules[i].pattern, pat) == 0) {
                slot = i;
                break;
            }
        }
        if (slot < 0) {
            for (i = 0; i < MAX_RULES; i++) {
                if (!g_rules[i].active) {
                    g_rules[i].active = 1;
                    g_rules[i].uid = uid;
                    g_rules[i].owner_tgid = rule_tgid;
                    copy_str_safe(g_rules[i].pattern, pat, sizeof(g_rules[i].pattern));
                    g_rules[i].hits = 0;
                    slot = i;
                    break;
                }
            }
            refresh_counts_locked();
        }
        bridge_unlock();
        rc = (slot >= 0) ? slot : -ENOSPC;
        break;
    }
    case SPLYRA_CMD_HIDE_DEL: {
        long n;
        int removed = 0;
        if (!in_user) {
            rc = -EINVAL;
            break;
        }
        n = compat_strncpy_from_user(pat, in_user, sizeof(pat) - 1);
        if (n <= 0) {
            rc = -EINVAL;
            break;
        }
        pat[sizeof(pat) - 1] = '\0';
        bridge_lock();
        for (i = 0; i < MAX_RULES; i++) {
            if (g_rules[i].active && g_rules[i].uid == uid &&
                (g_rules[i].owner_tgid == 0 || g_rules[i].owner_tgid == tgid) &&
                strcmp(g_rules[i].pattern, pat) == 0) {
                g_rules[i].active = 0;
                g_rules[i].owner_tgid = 0;
                g_rules[i].pattern[0] = '\0';
                removed++;
            }
        }
        if (removed > 0)
            refresh_counts_locked();
        bridge_unlock();
        rc = removed;
        break;
    }
    case SPLYRA_CMD_REDIRECT_ADD: {
        unsigned long flags = (unsigned long)out_user;
        pid_t rule_tgid = (flags & SPLYRA_RULE_PERSIST_UID) ? 0 : tgid;
        char *tab;
        const char *to_ptr;
        long n;
        int slot = -1;

        if (!in_user) {
            rc = -EINVAL;
            break;
        }
        n = compat_strncpy_from_user(redir_in, in_user, sizeof(redir_in) - 1);
        if (n <= 0) {
            rc = -EINVAL;
            break;
        }
        redir_in[sizeof(redir_in) - 1] = '\0';
        tab = strchr(redir_in, '\t');
        if (!tab || tab == redir_in || (size_t)(tab - redir_in) >= MAX_PATTERN_LEN) {
            rc = -EINVAL;
            break;
        }
        *tab = '\0';
        to_ptr = tab + 1;
        if (to_ptr[0] == '\0' || strlen(to_ptr) >= MAX_REDIRECT_TO) {
            rc = -EINVAL;
            break;
        }

        bridge_lock();
        if (!is_authorized_locked(uid, token)) {
            bridge_unlock();
            return;
        }
        for (i = 0; i < MAX_REDIRECTS; i++) {
            if (g_redirects[i].active && g_redirects[i].uid == uid &&
                g_redirects[i].owner_tgid == rule_tgid &&
                strcmp(g_redirects[i].from, redir_in) == 0) {
                copy_str_safe(g_redirects[i].to, to_ptr, sizeof(g_redirects[i].to));
                slot = i;
                break;
            }
        }
        if (slot < 0) {
            for (i = 0; i < MAX_REDIRECTS; i++) {
                if (!g_redirects[i].active) {
                    g_redirects[i].active = 1;
                    g_redirects[i].uid = uid;
                    g_redirects[i].owner_tgid = rule_tgid;
                    copy_str_safe(g_redirects[i].from, redir_in, sizeof(g_redirects[i].from));
                    copy_str_safe(g_redirects[i].to, to_ptr, sizeof(g_redirects[i].to));
                    g_redirects[i].hits = 0;
                    slot = i;
                    break;
                }
            }
            refresh_counts_locked();
        }
        bridge_unlock();
        rc = (slot >= 0) ? slot : -ENOSPC;
        break;
    }
    case SPLYRA_CMD_REDIRECT_DEL: {
        long n;
        int removed = 0;
        if (!in_user) {
            rc = -EINVAL;
            break;
        }
        n = compat_strncpy_from_user(pat, in_user, sizeof(pat) - 1);
        if (n <= 0) {
            rc = -EINVAL;
            break;
        }
        pat[sizeof(pat) - 1] = '\0';
        bridge_lock();
        for (i = 0; i < MAX_REDIRECTS; i++) {
            if (g_redirects[i].active && g_redirects[i].uid == uid &&
                (g_redirects[i].owner_tgid == 0 || g_redirects[i].owner_tgid == tgid) &&
                strcmp(g_redirects[i].from, pat) == 0) {
                g_redirects[i].active = 0;
                g_redirects[i].owner_tgid = 0;
                g_redirects[i].from[0] = '\0';
                g_redirects[i].to[0] = '\0';
                removed++;
            }
        }
        if (removed > 0)
            refresh_counts_locked();
        bridge_unlock();
        rc = removed;
        break;
    }
    case SPLYRA_CMD_MAPS_ADD: {
        unsigned long flags = (unsigned long)out_user;
        pid_t rule_tgid = (flags & SPLYRA_RULE_PERSIST_UID) ? 0 : tgid;
        long n;
        int slot = -1;
        if (!in_user) {
            rc = -EINVAL;
            break;
        }
        n = compat_strncpy_from_user(pat, in_user, sizeof(pat) - 1);
        if (n <= 0) {
            rc = -EINVAL;
            break;
        }
        pat[sizeof(pat) - 1] = '\0';
        if (pat[0] == '\0') {
            rc = -EINVAL;
            break;
        }
        bridge_lock();
        if (!is_authorized_locked(uid, token)) {
            bridge_unlock();
            return;
        }
        for (i = 0; i < MAX_MAPS_RULES; i++) {
            if (g_maps_rules[i].active && g_maps_rules[i].uid == uid &&
                g_maps_rules[i].owner_tgid == rule_tgid &&
                strcmp(g_maps_rules[i].keyword, pat) == 0) {
                slot = i;
                break;
            }
        }
        if (slot < 0) {
            for (i = 0; i < MAX_MAPS_RULES; i++) {
                if (!g_maps_rules[i].active) {
                    g_maps_rules[i].active = 1;
                    g_maps_rules[i].uid = uid;
                    g_maps_rules[i].owner_tgid = rule_tgid;
                    copy_str_safe(g_maps_rules[i].keyword, pat, sizeof(g_maps_rules[i].keyword));
                    g_maps_rules[i].hits = 0;
                    slot = i;
                    break;
                }
            }
            refresh_counts_locked();
        }
        bridge_unlock();
        rc = (slot >= 0) ? slot : -ENOSPC;
        break;
    }
    case SPLYRA_CMD_MAPS_DEL: {
        long n;
        int removed = 0;
        if (!in_user) {
            rc = -EINVAL;
            break;
        }
        n = compat_strncpy_from_user(pat, in_user, sizeof(pat) - 1);
        if (n <= 0) {
            rc = -EINVAL;
            break;
        }
        pat[sizeof(pat) - 1] = '\0';
        bridge_lock();
        for (i = 0; i < MAX_MAPS_RULES; i++) {
            if (g_maps_rules[i].active && g_maps_rules[i].uid == uid &&
                (g_maps_rules[i].owner_tgid == 0 || g_maps_rules[i].owner_tgid == tgid) &&
                strcmp(g_maps_rules[i].keyword, pat) == 0) {
                g_maps_rules[i].active = 0;
                g_maps_rules[i].owner_tgid = 0;
                g_maps_rules[i].keyword[0] = '\0';
                removed++;
            }
        }
        if (removed > 0)
            refresh_counts_locked();
        bridge_unlock();
        rc = removed;
        break;
    }
    case SPLYRA_CMD_POLICY_SET: {
        uint32_t bits = (uint32_t)((unsigned long)in_user & SPLYRA_POLICY_VALID_MASK);
        unsigned long opt = (unsigned long)out_user;
        pid_t rule_tgid = (opt & SPLYRA_RULE_PERSIST_UID) ? 0 : tgid;
        int enable = (opt & SPLYRA_POLICY_ENABLE_BIT) != 0;
        int slot = -1;
        uint32_t eff;

        if (bits == 0) {
            rc = -EINVAL;
            break;
        }

        bridge_lock();
        if (!is_authorized_locked(uid, token)) {
            bridge_unlock();
            return;
        }
        for (i = 0; i < MAX_POLICIES; i++) {
            if (g_policies[i].active && g_policies[i].uid == uid && g_policies[i].owner_tgid == rule_tgid) {
                slot = i;
                break;
            }
        }
        if (slot < 0 && enable) {
            for (i = 0; i < MAX_POLICIES; i++) {
                if (!g_policies[i].active) {
                    g_policies[i].active = 1;
                    g_policies[i].uid = uid;
                    g_policies[i].owner_tgid = rule_tgid;
                    g_policies[i].flags = 0;
                    g_policies[i].hits = 0;
                    slot = i;
                    break;
                }
            }
            if (slot < 0) {
                bridge_unlock();
                rc = -ENOSPC;
                break;
            }
        }
        if (slot >= 0) {
            if (enable)
                g_policies[slot].flags |= bits;
            else
                g_policies[slot].flags &= ~bits;
            if (g_policies[slot].flags == 0) {
                g_policies[slot].active = 0;
                g_policies[slot].owner_tgid = 0;
            }
        }
        if (!enable && rule_tgid != 0) {
            /* Also clear from uid-persistent slot when explicitly disabling without persist flag if present? No, keep scoped. */
        }
        refresh_counts_locked();
        eff = get_effective_policy_locked(uid, tgid);
        bridge_unlock();
        rc = (long)eff;
        break;
    }
    case SPLYRA_CMD_POLICY_GET: {
        uint32_t eff;
        bridge_lock();
        eff = get_effective_policy_locked(uid, tgid);
        bridge_unlock();
        rc = (long)eff;
        break;
    }
    case SPLYRA_CMD_CLEAR: {
        int removed = 0;
        bridge_lock();
        clear_uid_rules_locked(uid, tgid, 0, &removed);
        bridge_unlock();
        rc = removed;
        break;
    }
    case SPLYRA_CMD_LIST: {
        int pos = 0;
        uint32_t eff;

        bridge_lock();
        for (i = 0; i < MAX_RULES; i++) {
            if (g_rules[i].active && g_rules[i].uid == uid &&
                (g_rules[i].owner_tgid == 0 || g_rules[i].owner_tgid == tgid)) {
                int w = snprintf(resp + pos, sizeof(resp) - (size_t)pos,
                                 "hide[%d]:%s (tgid=%d hits=%llu)\n",
                                 i, g_rules[i].pattern, g_rules[i].owner_tgid,
                                 (unsigned long long)g_rules[i].hits);
                if (w > 0) {
                    if (pos + w >= (int)sizeof(resp)) {
                        pos = (int)sizeof(resp) - 1;
                        goto list_done;
                    }
                    pos += w;
                }
            }
        }
        for (i = 0; i < MAX_REDIRECTS; i++) {
            if (g_redirects[i].active && g_redirects[i].uid == uid &&
                (g_redirects[i].owner_tgid == 0 || g_redirects[i].owner_tgid == tgid)) {
                int w = snprintf(resp + pos, sizeof(resp) - (size_t)pos,
                                 "redir[%d]:%s->%s (tgid=%d hits=%llu)\n",
                                 i, g_redirects[i].from, g_redirects[i].to,
                                 g_redirects[i].owner_tgid,
                                 (unsigned long long)g_redirects[i].hits);
                if (w > 0) {
                    if (pos + w >= (int)sizeof(resp)) {
                        pos = (int)sizeof(resp) - 1;
                        goto list_done;
                    }
                    pos += w;
                }
            }
        }
        for (i = 0; i < MAX_MAPS_RULES; i++) {
            if (g_maps_rules[i].active && g_maps_rules[i].uid == uid &&
                (g_maps_rules[i].owner_tgid == 0 || g_maps_rules[i].owner_tgid == tgid)) {
                int w = snprintf(resp + pos, sizeof(resp) - (size_t)pos,
                                 "maps[%d]:%s (tgid=%d hits=%llu)\n",
                                 i, g_maps_rules[i].keyword, g_maps_rules[i].owner_tgid,
                                 (unsigned long long)g_maps_rules[i].hits);
                if (w > 0) {
                    if (pos + w >= (int)sizeof(resp)) {
                        pos = (int)sizeof(resp) - 1;
                        goto list_done;
                    }
                    pos += w;
                }
            }
        }
        eff = get_effective_policy_locked(uid, tgid);
        if (eff != 0) {
            int w = snprintf(resp + pos, sizeof(resp) - (size_t)pos,
                             "policy:0x%x (tracer=%d ptrace=%d selfkill=%d exitgrp=%d)\n",
                             eff,
                             (eff & SPLYRA_POLICY_HIDE_TRACER_PID) ? 1 : 0,
                             (eff & SPLYRA_POLICY_BLOCK_PTRACE) ? 1 : 0,
                             (eff & SPLYRA_POLICY_BLOCK_SELF_KILL) ? 1 : 0,
                             (eff & SPLYRA_POLICY_BLOCK_EXIT_GRP) ? 1 : 0);
            if (w > 0) {
                if (pos + w >= (int)sizeof(resp))
                    pos = (int)sizeof(resp) - 1;
                else
                    pos += w;
            }
        }
list_done:
        bridge_unlock();
        resp[pos] = '\0';
        if (out_user)
            (void)compat_copy_to_user(out_user, resp, pos + 1);
        rc = pos;
        break;
    }
    default:
        rc = -EINVAL;
        break;
    }

    args->skip_origin = 1;
    args->ret = (uint64_t)rc;
}

static long splyra_ctl0(const char *args, char *__user out_msg, int outlen)
{
    char resp[SPLYRA_OUT_MAX];
    int i;

    if (!args || strcmp(args, "status") == 0) {
        int sessions = 0;
        int rules = 0;
        uint64_t hits;
        bridge_lock();
        for (i = 0; i < MAX_SESSIONS; i++) {
            if (g_sessions[i].active)
                sessions++;
        }
        rules = __atomic_load_n(&g_active_rules, __ATOMIC_RELAXED) +
                __atomic_load_n(&g_active_redirects, __ATOMIC_RELAXED) +
                __atomic_load_n(&g_active_maps_rules, __ATOMIC_RELAXED) +
                __atomic_load_n(&g_active_policies, __ATOMIC_RELAXED);
        hits = g_total_hits;
        bridge_unlock();
        snprintf(resp, sizeof(resp),
                 "splyra-bridge %s kpver=0x%x sessions=%d rules=%d hits=%llu exit_hook=%d",
                 SPLYRA_KPM_VER, kpver, sessions, rules,
                 (unsigned long long)hits, g_exit_hook_installed);
    } else if (strncmp(args, "grant ", 6) == 0) {
        uid_t uid = 0;
        const char *rest = NULL;
        uint64_t token = 0;
        int slot = -1;

        if (parse_u32_dec_str(args + 6, &uid, &rest) != 0) {
            snprintf(resp, sizeof(resp), "usage: grant <uid> [hex_token]");
        } else {
            while (*rest == ' ' || *rest == '\t')
                rest++;
            if (*rest != '\0') {
                if (parse_u64_hex_str(rest, &token) != 0 || token == 0) {
                    snprintf(resp, sizeof(resp), "error: invalid non-zero hex token");
                    goto out_copy;
                }
            } else {
                token = generate_nonzero_token();
            }

            bridge_lock();
            slot = upsert_session_locked(uid, token);
            bridge_unlock();

            if (slot < 0) {
                snprintf(resp, sizeof(resp), "error: max sessions (%d) reached", MAX_SESSIONS);
            } else {
                snprintf(resp, sizeof(resp), "ok uid=%u token=%016llx", uid, (unsigned long long)token);
            }
        }
    } else if (strncmp(args, "revoke ", 7) == 0) {
        uid_t uid = 0;
        int revoked_sess = 0;
        int removed_rules = 0;
        if (parse_u32_dec_str(args + 7, &uid, NULL) != 0) {
            snprintf(resp, sizeof(resp), "usage: revoke <uid>");
        } else {
            bridge_lock();
            (void)revoke_uid_locked(uid, &revoked_sess, &removed_rules);
            bridge_unlock();
            snprintf(resp, sizeof(resp), "ok revoked uid=%u sessions=%d rules=%d",
                     uid, revoked_sess, removed_rules);
        }
    } else if (strcmp(args, "clear") == 0) {
        bridge_lock();
        clear_all_state_locked();
        bridge_unlock();
        snprintf(resp, sizeof(resp), "ok cleared");
    } else if (strcmp(args, "rules") == 0) {
        int pos = 0;
        bridge_lock();
        for (i = 0; i < MAX_RULES; i++) {
            if (g_rules[i].active) {
                int w = snprintf(resp + pos, sizeof(resp) - (size_t)pos, "H:%u/%d:%s ",
                                 g_rules[i].uid, g_rules[i].owner_tgid, g_rules[i].pattern);
                if (w > 0 && pos + w < (int)sizeof(resp))
                    pos += w;
            }
        }
        for (i = 0; i < MAX_REDIRECTS; i++) {
            if (g_redirects[i].active) {
                int w = snprintf(resp + pos, sizeof(resp) - (size_t)pos, "R:%u/%d:%s->%s ",
                                 g_redirects[i].uid, g_redirects[i].owner_tgid,
                                 g_redirects[i].from, g_redirects[i].to);
                if (w > 0 && pos + w < (int)sizeof(resp))
                    pos += w;
            }
        }
        for (i = 0; i < MAX_MAPS_RULES; i++) {
            if (g_maps_rules[i].active) {
                int w = snprintf(resp + pos, sizeof(resp) - (size_t)pos, "M:%u/%d:%s ",
                                 g_maps_rules[i].uid, g_maps_rules[i].owner_tgid, g_maps_rules[i].keyword);
                if (w > 0 && pos + w < (int)sizeof(resp))
                    pos += w;
            }
        }
        for (i = 0; i < MAX_POLICIES; i++) {
            if (g_policies[i].active && g_policies[i].flags != 0) {
                int w = snprintf(resp + pos, sizeof(resp) - (size_t)pos, "P:%u/%d:0x%x ",
                                 g_policies[i].uid, g_policies[i].owner_tgid, g_policies[i].flags);
                if (w > 0 && pos + w < (int)sizeof(resp))
                    pos += w;
            }
        }
        bridge_unlock();
        if (pos == 0)
            copy_str_safe(resp, "(none)", sizeof(resp));
        else
            resp[pos] = '\0';
    } else {
        copy_str_safe(resp, "usage: status | grant <uid> [hex_token] | revoke <uid> | rules | clear", sizeof(resp));
    }

out_copy:
    resp[sizeof(resp) - 1] = '\0';
    if (out_msg && outlen > 0) {
        int len = (int)strlen(resp) + 1;
        if (len > outlen)
            len = outlen;
        (void)compat_copy_to_user(out_msg, resp, len);
    }
    return 0;
}

static void unhook_all_syscalls(void)
{
    if (g_exit_hook_installed && g_do_exit_addr) {
        hook_unwrap(g_do_exit_addr, before_do_exit, NULL);
        g_exit_hook_installed = 0;
    }
    fp_unhook_syscalln(__NR_exit_group, before_exit_group, NULL);
    fp_unhook_syscalln(__NR_tgkill, before_tgkill, NULL);
    fp_unhook_syscalln(__NR_tkill, before_tkill, NULL);
    fp_unhook_syscalln(__NR_kill, before_kill, NULL);
    fp_unhook_syscalln(__NR_ptrace, before_ptrace, NULL);
    fp_unhook_syscalln(__NR_pread64, before_pread64, after_pread64);
    fp_unhook_syscalln(__NR_read, before_read, after_read);
    fp_unhook_syscalln(__NR_close, before_close, NULL);
    fp_unhook_syscalln(__NR_getdents64, before_getdents64, after_getdents64);
    if (g_hooked_faccessat2) {
        fp_unhook_syscalln(__NR_faccessat2, before_faccessat2, NULL);
        g_hooked_faccessat2 = 0;
    }
    if (g_hooked_openat2) {
        fp_unhook_syscalln(__NR_openat2, before_openat2, after_openat2);
        g_hooked_openat2 = 0;
    }
    fp_unhook_syscalln(__NR_readlinkat, before_readlinkat, NULL);
    fp_unhook_syscalln(__NR_newfstatat, before_newfstatat, NULL);
    fp_unhook_syscalln(__NR_faccessat, before_faccessat, NULL);
    fp_unhook_syscalln(__NR_openat, before_openat, after_openat);
    fp_unhook_syscalln(__NR_prctl, before_prctl, NULL);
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

    err = fp_hook_syscalln(__NR_prctl, 5, before_prctl, NULL, NULL);
    if (err)
        goto fail;
    err = fp_hook_syscalln(__NR_openat, 4, before_openat, after_openat, NULL);
    if (err)
        goto fail_unhook_prctl;
    err = fp_hook_syscalln(__NR_faccessat, 3, before_faccessat, NULL, NULL);
    if (err)
        goto fail_unhook_openat;
    err = fp_hook_syscalln(__NR_newfstatat, 4, before_newfstatat, NULL, NULL);
    if (err)
        goto fail_unhook_faccessat;
    err = fp_hook_syscalln(__NR_readlinkat, 4, before_readlinkat, NULL, NULL);
    if (err)
        goto fail_unhook_newfstatat;
    err = fp_hook_syscalln(__NR_getdents64, 3, before_getdents64, after_getdents64, NULL);
    if (err)
        goto fail_unhook_readlinkat;
    err = fp_hook_syscalln(__NR_close, 1, before_close, NULL, NULL);
    if (err)
        goto fail_unhook_getdents64;
    err = fp_hook_syscalln(__NR_read, 3, before_read, after_read, NULL);
    if (err)
        goto fail_unhook_close;
    err = fp_hook_syscalln(__NR_pread64, 4, before_pread64, after_pread64, NULL);
    if (err)
        goto fail_unhook_read;
    err = fp_hook_syscalln(__NR_ptrace, 4, before_ptrace, NULL, NULL);
    if (err)
        goto fail_unhook_pread64;
    err = fp_hook_syscalln(__NR_kill, 2, before_kill, NULL, NULL);
    if (err)
        goto fail_unhook_ptrace;
    err = fp_hook_syscalln(__NR_tkill, 2, before_tkill, NULL, NULL);
    if (err)
        goto fail_unhook_kill;
    err = fp_hook_syscalln(__NR_tgkill, 3, before_tgkill, NULL, NULL);
    if (err)
        goto fail_unhook_tkill;
    err = fp_hook_syscalln(__NR_exit_group, 1, before_exit_group, NULL, NULL);
    if (err)
        goto fail_unhook_tgkill;

    if (fp_hook_syscalln(__NR_openat2, 4, before_openat2, after_openat2, NULL) == HOOK_NO_ERR)
        g_hooked_openat2 = 1;
    else
        pr_warn("[splyra_bridge] optional hook __NR_openat2 skipped\n");

    if (fp_hook_syscalln(__NR_faccessat2, 4, before_faccessat2, NULL, NULL) == HOOK_NO_ERR)
        g_hooked_faccessat2 = 1;
    else
        pr_warn("[splyra_bridge] optional hook __NR_faccessat2 skipped\n");

    if (g_task_pid_nr_ns && g_do_exit_addr) {
        if (hook_wrap1(g_do_exit_addr, before_do_exit, NULL, NULL) == HOOK_NO_ERR)
            g_exit_hook_installed = 1;
        else
            pr_warn("[splyra_bridge] hook do_exit failed, process auto-cleanup disabled\n");
    }

    pr_info("[splyra_bridge] v%s loaded! kpver=0x%x magic=0x%lx exit_hook=%d buf_ops=%d\n",
            SPLYRA_KPM_VER, kpver, SPLYRA_PRCTL_MAGIC, g_exit_hook_installed,
            (g_arch_copy_from_user && g_vmalloc && g_vfree) ? 1 : 0);
    return 0;

fail_unhook_tgkill:
    fp_unhook_syscalln(__NR_tgkill, before_tgkill, NULL);
fail_unhook_tkill:
    fp_unhook_syscalln(__NR_tkill, before_tkill, NULL);
fail_unhook_kill:
    fp_unhook_syscalln(__NR_kill, before_kill, NULL);
fail_unhook_ptrace:
    fp_unhook_syscalln(__NR_ptrace, before_ptrace, NULL);
fail_unhook_pread64:
    fp_unhook_syscalln(__NR_pread64, before_pread64, after_pread64);
fail_unhook_read:
    fp_unhook_syscalln(__NR_read, before_read, after_read);
fail_unhook_close:
    fp_unhook_syscalln(__NR_close, before_close, NULL);
fail_unhook_getdents64:
    fp_unhook_syscalln(__NR_getdents64, before_getdents64, after_getdents64);
fail_unhook_readlinkat:
    fp_unhook_syscalln(__NR_readlinkat, before_readlinkat, NULL);
fail_unhook_newfstatat:
    fp_unhook_syscalln(__NR_newfstatat, before_newfstatat, NULL);
fail_unhook_faccessat:
    fp_unhook_syscalln(__NR_faccessat, before_faccessat, NULL);
fail_unhook_openat:
    fp_unhook_syscalln(__NR_openat, before_openat, after_openat);
fail_unhook_prctl:
    fp_unhook_syscalln(__NR_prctl, before_prctl, NULL);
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

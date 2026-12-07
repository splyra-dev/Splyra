#include <compiler.h>
#include <kpmodule.h>
#include <common.h>
#include <kputils.h>
#include <linux/kernel.h>
#include <linux/printk.h>
#include <linux/string.h>
#include <linux/uaccess.h>
#include <syscall.h>

#ifndef __NR_newfstatat
#ifdef __NR3264_fstatat
#define __NR_newfstatat __NR3264_fstatat
#else
#define __NR_newfstatat 79
#endif
#endif

KPM_NAME("splyra-bridge");
KPM_VERSION("0.1.0");
KPM_LICENSE("GPL v2");
KPM_AUTHOR("Splyra");
KPM_DESCRIPTION("Splyra KernelPatch Bridge PoC: scoped prctl IPC + syscall path hide");

#define SPLYRA_PRCTL_MAGIC 0x53504C59UL
#define SPLYRA_CMD_PING     1UL
#define SPLYRA_CMD_HIDE_ADD 2UL
#define SPLYRA_CMD_HIDE_DEL 3UL
#define SPLYRA_CMD_CLEAR    4UL
#define SPLYRA_CMD_LIST     5UL

#define SPLYRA_OUT_MAX  512
#define MAX_SESSIONS    16
#define MAX_RULES       32
#define MAX_PATTERN_LEN 64

struct splyra_session {
    int active;
    uid_t uid;
    uint64_t token;
};

struct splyra_rule {
    int active;
    uid_t uid;
    char pattern[MAX_PATTERN_LEN];
    uint64_t hits;
};

static volatile int g_lock = 0;
static volatile int g_active_rules = 0;
static struct splyra_session g_sessions[MAX_SESSIONS];
static struct splyra_rule g_rules[MAX_RULES];
static uint64_t g_total_hits = 0;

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
    if (digits == 0)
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

static void refresh_active_rules_locked(void)
{
    int cnt = 0;
    int i;
    for (i = 0; i < MAX_RULES; i++) {
        if (g_rules[i].active)
            cnt++;
    }
    __atomic_store_n(&g_active_rules, cnt, __ATOMIC_RELEASE);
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

static int uid_has_rules_locked(uid_t uid)
{
    int i;
    for (i = 0; i < MAX_RULES; i++) {
        if (g_rules[i].active && g_rules[i].uid == uid)
            return 1;
    }
    return 0;
}

static int check_should_hide(const char __user *filename, const char *tag)
{
    char path[256];
    uid_t uid;
    long n;
    int has_any;
    int i;

    if (__atomic_load_n(&g_active_rules, __ATOMIC_RELAXED) <= 0 || !filename)
        return 0;

    uid = current_uid();
    bridge_lock();
    has_any = uid_has_rules_locked(uid);
    bridge_unlock();
    if (!has_any)
        return 0;

    n = compat_strncpy_from_user(path, filename, sizeof(path) - 1);
    if (n <= 0)
        return 0;
    path[sizeof(path) - 1] = '\0';

    bridge_lock();
    for (i = 0; i < MAX_RULES; i++) {
        if (g_rules[i].active && g_rules[i].uid == uid && g_rules[i].pattern[0] != '\0') {
            if (strstr(path, g_rules[i].pattern) != NULL) {
                g_rules[i].hits++;
                g_total_hits++;
                bridge_unlock();
                pr_info("[splyra_bridge] %s blocked uid=%u path=%s\n", tag, uid, path);
                return 1;
            }
        }
    }
    bridge_unlock();
    return 0;
}

static void before_openat(hook_fargs4_t *args, void *udata)
{
    const char __user *filename = (const char __user *)syscall_argn(args, 1);
    (void)udata;
    if (check_should_hide(filename, "openat")) {
        args->skip_origin = 1;
        args->ret = (uint64_t)-ENOENT;
    }
}

static void before_faccessat(hook_fargs3_t *args, void *udata)
{
    const char __user *filename = (const char __user *)syscall_argn(args, 1);
    (void)udata;
    if (check_should_hide(filename, "faccessat")) {
        args->skip_origin = 1;
        args->ret = (uint64_t)-ENOENT;
    }
}

static void before_newfstatat(hook_fargs4_t *args, void *udata)
{
    const char __user *filename = (const char __user *)syscall_argn(args, 1);
    (void)udata;
    if (check_should_hide(filename, "newfstatat")) {
        args->skip_origin = 1;
        args->ret = (uint64_t)-ENOENT;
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
    int authorized;
    long rc = -EINVAL;
    char pat[MAX_PATTERN_LEN];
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

    bridge_lock();
    authorized = is_authorized_locked(uid, token);
    bridge_unlock();

    /* Stealth: unauthorized callers fall through to real sys_prctl (-EINVAL) */
    if (!authorized)
        return;

    switch (cmd) {
    case SPLYRA_CMD_PING: {
        int len = snprintf(resp, sizeof(resp), "splyra-bridge 0.1.0 kpver=0x%x uid=%u", kpver, uid);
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
            if (g_rules[i].active && g_rules[i].uid == uid && strcmp(g_rules[i].pattern, pat) == 0) {
                slot = i;
                break;
            }
        }
        if (slot < 0) {
            for (i = 0; i < MAX_RULES; i++) {
                if (!g_rules[i].active) {
                    g_rules[i].active = 1;
                    g_rules[i].uid = uid;
                    copy_str_safe(g_rules[i].pattern, pat, sizeof(g_rules[i].pattern));
                    g_rules[i].hits = 0;
                    slot = i;
                    break;
                }
            }
            refresh_active_rules_locked();
        }
        bridge_unlock();
        rc = (slot >= 0) ? slot : -ENOSPC;
        if (slot >= 0)
            pr_info("[splyra_bridge] add rule slot=%d uid=%u pat=%s\n", slot, uid, pat);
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
            if (g_rules[i].active && g_rules[i].uid == uid && strcmp(g_rules[i].pattern, pat) == 0) {
                g_rules[i].active = 0;
                g_rules[i].pattern[0] = '\0';
                removed++;
            }
        }
        if (removed > 0)
            refresh_active_rules_locked();
        bridge_unlock();
        rc = removed;
        break;
    }
    case SPLYRA_CMD_CLEAR: {
        int removed = 0;
        bridge_lock();
        for (i = 0; i < MAX_RULES; i++) {
            if (g_rules[i].active && g_rules[i].uid == uid) {
                g_rules[i].active = 0;
                g_rules[i].pattern[0] = '\0';
                removed++;
            }
        }
        if (removed > 0)
            refresh_active_rules_locked();
        bridge_unlock();
        rc = removed;
        break;
    }
    case SPLYRA_CMD_LIST: {
        int pos = 0;
        bridge_lock();
        for (i = 0; i < MAX_RULES; i++) {
            if (g_rules[i].active && g_rules[i].uid == uid) {
                int w = snprintf(resp + pos, sizeof(resp) - (size_t)pos, "%d:%s (hits=%llu)\n",
                                 i, g_rules[i].pattern, (unsigned long long)g_rules[i].hits);
                if (w > 0) {
                    if (pos + w >= (int)sizeof(resp)) {
                        pos = (int)sizeof(resp) - 1;
                        break;
                    }
                    pos += w;
                }
            }
        }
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
        for (i = 0; i < MAX_RULES; i++) {
            if (g_rules[i].active)
                rules++;
        }
        hits = g_total_hits;
        bridge_unlock();
        snprintf(resp, sizeof(resp), "splyra-bridge 0.1.0 kpver=0x%x sessions=%d rules=%d hits=%llu",
                 kpver, sessions, rules, (unsigned long long)hits);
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
                token = get_random_u64();
                if (token == 0)
                    token = 0x53504C5952413031ULL;
            }

            bridge_lock();
            for (i = 0; i < MAX_SESSIONS; i++) {
                if (g_sessions[i].active && g_sessions[i].uid == uid) {
                    g_sessions[i].token = token;
                    slot = i;
                    break;
                }
            }
            if (slot < 0) {
                for (i = 0; i < MAX_SESSIONS; i++) {
                    if (!g_sessions[i].active) {
                        g_sessions[i].active = 1;
                        g_sessions[i].uid = uid;
                        g_sessions[i].token = token;
                        slot = i;
                        break;
                    }
                }
            }
            bridge_unlock();

            if (slot < 0) {
                snprintf(resp, sizeof(resp), "error: max sessions (%d) reached", MAX_SESSIONS);
            } else {
                snprintf(resp, sizeof(resp), "ok uid=%u token=%016llx", uid, (unsigned long long)token);
                pr_info("[splyra_bridge] granted uid=%u slot=%d\n", uid, slot);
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
            for (i = 0; i < MAX_SESSIONS; i++) {
                if (g_sessions[i].active && g_sessions[i].uid == uid) {
                    g_sessions[i].active = 0;
                    g_sessions[i].token = 0;
                    revoked_sess++;
                }
            }
            for (i = 0; i < MAX_RULES; i++) {
                if (g_rules[i].active && g_rules[i].uid == uid) {
                    g_rules[i].active = 0;
                    g_rules[i].pattern[0] = '\0';
                    removed_rules++;
                }
            }
            if (removed_rules > 0)
                refresh_active_rules_locked();
            bridge_unlock();
            snprintf(resp, sizeof(resp), "ok revoked uid=%u sessions=%d rules=%d",
                     uid, revoked_sess, removed_rules);
        }
    } else if (strcmp(args, "clear") == 0) {
        bridge_lock();
        for (i = 0; i < MAX_SESSIONS; i++) {
            g_sessions[i].active = 0;
            g_sessions[i].token = 0;
        }
        for (i = 0; i < MAX_RULES; i++) {
            g_rules[i].active = 0;
            g_rules[i].pattern[0] = '\0';
            g_rules[i].hits = 0;
        }
        g_total_hits = 0;
        refresh_active_rules_locked();
        bridge_unlock();
        snprintf(resp, sizeof(resp), "ok cleared");
    } else if (strcmp(args, "rules") == 0) {
        int pos = 0;
        bridge_lock();
        for (i = 0; i < MAX_RULES; i++) {
            if (g_rules[i].active) {
                int w = snprintf(resp + pos, sizeof(resp) - (size_t)pos, "%u:%s(%llu) ",
                                 g_rules[i].uid, g_rules[i].pattern, (unsigned long long)g_rules[i].hits);
                if (w > 0) {
                    if (pos + w >= (int)sizeof(resp)) {
                        pos = (int)sizeof(resp) - 1;
                        break;
                    }
                    pos += w;
                }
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

static long splyra_init(const char *args, const char *event, void *__user reserved)
{
    hook_err_t err;
    (void)args;
    (void)event;
    (void)reserved;

    err = fp_hook_syscalln(__NR_prctl, 5, before_prctl, NULL, NULL);
    if (err) {
        pr_err("[splyra_bridge] hook __NR_prctl failed: %d\n", err);
        return -1;
    }
    err = fp_hook_syscalln(__NR_openat, 4, before_openat, NULL, NULL);
    if (err) {
        pr_err("[splyra_bridge] hook __NR_openat failed: %d\n", err);
        fp_unhook_syscalln(__NR_prctl, before_prctl, NULL);
        return -1;
    }
    err = fp_hook_syscalln(__NR_faccessat, 3, before_faccessat, NULL, NULL);
    if (err) {
        pr_err("[splyra_bridge] hook __NR_faccessat failed: %d\n", err);
        fp_unhook_syscalln(__NR_openat, before_openat, NULL);
        fp_unhook_syscalln(__NR_prctl, before_prctl, NULL);
        return -1;
    }
    err = fp_hook_syscalln(__NR_newfstatat, 4, before_newfstatat, NULL, NULL);
    if (err) {
        pr_err("[splyra_bridge] hook __NR_newfstatat failed: %d\n", err);
        fp_unhook_syscalln(__NR_faccessat, before_faccessat, NULL);
        fp_unhook_syscalln(__NR_openat, before_openat, NULL);
        fp_unhook_syscalln(__NR_prctl, before_prctl, NULL);
        return -1;
    }

    pr_info("[splyra_bridge] loaded! kpver=0x%x magic=0x%lx\n", kpver, SPLYRA_PRCTL_MAGIC);
    return 0;
}

static long splyra_exit(void *__user reserved)
{
    (void)reserved;
    fp_unhook_syscalln(__NR_newfstatat, before_newfstatat, NULL);
    fp_unhook_syscalln(__NR_faccessat, before_faccessat, NULL);
    fp_unhook_syscalln(__NR_openat, before_openat, NULL);
    fp_unhook_syscalln(__NR_prctl, before_prctl, NULL);
    pr_info("[splyra_bridge] unloaded! total_hits=%llu\n", (unsigned long long)g_total_hits);
    return 0;
}

KPM_INIT(splyra_init);
KPM_CTL0(splyra_ctl0);
KPM_EXIT(splyra_exit);

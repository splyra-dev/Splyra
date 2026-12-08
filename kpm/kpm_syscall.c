#include "splyra_bridge.h"

/*
 * Generic syscall engine (dynamic trace & intercept).
 * Strictly uses args->local.data4 .. args->local.data7 only so hooks from kpm_fs.c
 * (e.g. openat/read using data0..data3) never collide on the same syscall number.
 */

struct sc_after_item {
    uint32_t rule_id;
    uint32_t flags;
    int32_t str_arg_idx;
};

static int arg_value_matches(uint64_t actual, uint64_t expected)
{
    int64_t exp_signed = (int64_t)expected;
    if (actual == expected)
        return 1;
    /* ARM64 libc wrappers zero-extend 32-bit int args (e.g. AT_FDCWD = 0xffffff9cULL) */
    if (exp_signed < 0 && exp_signed >= -2147483648LL) {
        if ((actual & 0xFFFFFFFF00000000ULL) == 0 &&
            (uint32_t)actual == (uint32_t)(int32_t)exp_signed) {
            return 1;
        }
    }
    if ((expected & 0xFFFFFFFF00000000ULL) == 0 &&
        (int32_t)(uint32_t)expected < 0 &&
        actual == (uint64_t)(int64_t)(int32_t)(uint32_t)expected) {
        return 1;
    }
    return 0;
}

static __attribute__((noinline)) void read_user_str_arg(uint64_t ptr_val, char dst[SPLYRA_EV_STR_LEN])
{
    const char __user *ustr = (const char __user *)ptr_val;
    char tmp[512];
    dst[0] = '\0';
    if (ustr) {
        long n = compat_strncpy_from_user(tmp, ustr, sizeof(tmp) - 1);
        if (n < 0) {
            dst[0] = '\0';
        } else {
            size_t len;
            tmp[sizeof(tmp) - 1] = '\0';
            len = strlen(tmp);
            if (len < SPLYRA_EV_STR_LEN) {
                splyra_copy_str_safe(dst, tmp, SPLYRA_EV_STR_LEN);
            } else {
                size_t tail_keep = SPLYRA_EV_STR_LEN - 4U;
                dst[0] = '.';
                dst[1] = '.';
                dst[2] = '.';
                splyra_copy_str_safe(dst + 3, tmp + (len - tail_keep), SPLYRA_EV_STR_LEN - 3U);
            }
        }
    }
}

static void read_syscall_pt_regs(
    hook_fargs6_t *args,
    uint64_t *pc_out,
    uint64_t *lr_out,
    uint64_t *sp_out)
{
    *pc_out = 0;
    *lr_out = 0;
    *sp_out = 0;
    if (has_syscall_wrapper) {
        const struct splyra_user_pt_regs *uregs =
            (const struct splyra_user_pt_regs *)(uintptr_t)((hook_fargs0_t *)args)->args[0];
        if (uregs) {
            *pc_out = uregs->pc;
            *lr_out = uregs->regs[30];
            *sp_out = uregs->sp;
        }
    }
}

int splyra_ensure_dyn_syscall_hooked(uint32_t nr)
{
    int expected = 0;
    int state;
    hook_err_t err;

    if (nr >= MAX_DYN_SYSCALL_NR || nr == __NR_rt_sigreturn)
        return -EINVAL;
    if (syscalln_addr((int)nr, 0) == 0)
        return -ENOENT;

    state = __atomic_load_n(&g_dyn_hooked[nr], __ATOMIC_ACQUIRE);
    if (state == 2)
        return 0;

    if (!__atomic_compare_exchange_n(&g_dyn_hooked[nr], &expected, 1, 0,
                                     __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        int spins = 0;
        while ((state = __atomic_load_n(&g_dyn_hooked[nr], __ATOMIC_ACQUIRE)) == 1 && spins < 10000) {
            asm volatile("yield" ::: "memory");
            spins++;
        }
        return (state == 2) ? 0 : -EAGAIN;
    }

    err = fp_hook_syscalln((int)nr, 6, splyra_before_generic_syscall, splyra_after_generic_syscall, (void *)(uintptr_t)nr);
    if (err != HOOK_NO_ERR) {
        char dmsg[SPLYRA_DIAG_LINE_LEN];
        __atomic_store_n(&g_dyn_hooked[nr], 0, __ATOMIC_RELEASE);
        pr_warn("[splyra_bridge] dynamic hook nr=%u failed: %d\n", nr, err);
        snprintf(dmsg, sizeof(dmsg), "dyn hook nr=%u FAIL %d", nr, err);
        splyra_diag_log(dmsg);
        return -EOPNOTSUPP;
    }

    __atomic_store_n(&g_dyn_hooked[nr], 2, __ATOMIC_RELEASE);
    pr_info("[splyra_bridge] dynamic syscall hook installed nr=%u\n", nr);
    {
        char dmsg[SPLYRA_DIAG_LINE_LEN];
        snprintf(dmsg, sizeof(dmsg), "dyn hook nr=%u ok", nr);
        splyra_diag_log(dmsg);
    }
    return 0;
}

void splyra_before_generic_syscall(hook_fargs6_t *args, void *udata)
{
    uint32_t nr = (uint32_t)(uintptr_t)udata;
    uid_t uid;
    pid_t tgid;
    pid_t tid;
    int has_any = 0;
    uint32_t need_str_mask = 0;
    char str_cache[6][SPLYRA_EV_STR_LEN];
    uint64_t raw_args[6];
    uint64_t matched_mask = 0;
    int skip_triggered = 0;
    int64_t skip_ret = 0;
    int has_set_ret = 0;
    int has_trace = 0;
    int i;

    args->local.data4 = 0;
    if (__atomic_load_n(&g_active_sc_rules, __ATOMIC_RELAXED) <= 0)
        return;

    /* Never recurse into our own prctl channel */
    if (nr == __NR_prctl && (unsigned long)syscall_argn(args, 0) == SPLYRA_PRCTL_MAGIC)
        return;

    uid = current_uid();
    tgid = splyra_get_current_tgid();

    bridge_lock();
    for (i = 0; i < MAX_SC_RULES; i++) {
        if (g_sc_rules[i].active && !g_sc_rules[i].muted && g_sc_rules[i].uid == uid &&
            g_sc_rules[i].nr == nr &&
            (g_sc_rules[i].owner_tgid == 0 || g_sc_rules[i].owner_tgid == tgid)) {
            has_any = 1;
            if (g_sc_rules[i].str_arg_idx >= 0 && g_sc_rules[i].str_arg_idx < 6)
                need_str_mask |= (1U << g_sc_rules[i].str_arg_idx);
        }
    }
    bridge_unlock();
    if (!has_any)
        return;

    for (i = 0; i < 6; i++) {
        raw_args[i] = syscall_argn(args, i);
        str_cache[i][0] = '\0';
        if ((need_str_mask & (1U << i)) != 0)
            read_user_str_arg(raw_args[i], str_cache[i]);
    }

    tid = splyra_get_current_pid();

    bridge_lock();
    for (i = 0; i < MAX_SC_RULES; i++) {
        struct splyra_sc_rule *r = &g_sc_rules[i];
        const char *sarg = "";
        if (!r->active || r->muted || r->uid != uid || r->nr != nr ||
            (r->owner_tgid != 0 && r->owner_tgid != tgid)) {
            continue;
        }
        if ((r->flags & SPLYRA_SC_FLAG_MATCH_ARG) != 0) {
            if (r->match_arg_idx < 0 || r->match_arg_idx >= 6 ||
                !arg_value_matches(raw_args[r->match_arg_idx], r->match_arg_val)) {
                continue;
            }
        }
        if (r->str_arg_idx >= 0 && r->str_arg_idx < 6)
            sarg = str_cache[r->str_arg_idx];
        if ((r->flags & SPLYRA_SC_FLAG_MATCH_STR) != 0) {
            if (r->str_arg_idx < 0 || r->str_arg_idx >= 6 ||
                r->match_str[0] == '\0' || sarg[0] == '\0' || strstr(sarg, r->match_str) == NULL) {
                continue;
            }
        }

        r->hits++;
        g_total_hits++;
        matched_mask |= (1ULL << i);

        if ((r->flags & SPLYRA_SC_FLAG_SKIP) != 0) {
            skip_triggered = 1;
            skip_ret = r->ret_val;
        }
        if ((r->flags & SPLYRA_SC_FLAG_SET_RET) != 0)
            has_set_ret = 1;
        if ((r->flags & SPLYRA_SC_FLAG_TRACE) != 0)
            has_trace = 1;
    }

    if (matched_mask == 0) {
        bridge_unlock();
        return;
    }

    if (skip_triggered) {
        uint64_t ev_pc = 0, ev_lr = 0, ev_sp = 0;
        read_syscall_pt_regs(args, &ev_pc, &ev_lr, &ev_sp);
        args->skip_origin = 1;
        args->ret = (uint64_t)skip_ret;
        for (i = 0; i < MAX_SC_RULES; i++) {
            struct splyra_sc_rule *r = &g_sc_rules[i];
            struct splyra_event ev;
            int k;
            if ((matched_mask & (1ULL << i)) == 0 || (r->flags & SPLYRA_SC_FLAG_TRACE) == 0)
                continue;
            memset(&ev, 0, sizeof(ev));
            ev.seq = ++g_ev_seq;
            ev.ts_ns = splyra_get_ktime_ns();
            ev.rule_id = r->rule_id;
            ev.kind = ((r->flags & SPLYRA_SC_FLAG_SKIP) != 0) ? 2U : 1U;
            ev.nr = nr;
            ev.uid = uid;
            ev.tgid = tgid;
            ev.tid = tid;
            for (k = 0; k < 6; k++)
                ev.args[k] = raw_args[k];
            ev.ret = skip_ret;
            ev.pc = ev_pc;
            ev.lr = ev_lr;
            ev.sp = ev_sp;
            ev.str_arg_idx = r->str_arg_idx;
            ev.flags = SPLYRA_EV_FLAG_SKIPPED | SPLYRA_EV_FLAG_HAS_RET;
            if (r->str_arg_idx >= 0 && r->str_arg_idx < 6)
                splyra_copy_str_safe(ev.str, str_cache[r->str_arg_idx], sizeof(ev.str));
            splyra_push_event_locked(uid, tgid, &ev);
        }
        bridge_unlock();
        return;
    }

    if (nr == __NR_execve && has_trace) {
        uint64_t ev_pc = 0, ev_lr = 0, ev_sp = 0;
        read_syscall_pt_regs(args, &ev_pc, &ev_lr, &ev_sp);
        for (i = 0; i < MAX_SC_RULES; i++) {
            struct splyra_sc_rule *r = &g_sc_rules[i];
            struct splyra_event ev;
            int k;
            if ((matched_mask & (1ULL << i)) == 0 || (r->flags & SPLYRA_SC_FLAG_TRACE) == 0)
                continue;
            memset(&ev, 0, sizeof(ev));
            ev.seq = ++g_ev_seq;
            ev.ts_ns = splyra_get_ktime_ns();
            ev.rule_id = r->rule_id;
            ev.kind = 1;
            ev.nr = nr;
            ev.uid = uid;
            ev.tgid = tgid;
            ev.tid = tid;
            for (k = 0; k < 6; k++)
                ev.args[k] = raw_args[k];
            ev.ret = 0;
            ev.pc = ev_pc;
            ev.lr = ev_lr;
            ev.sp = ev_sp;
            ev.str_arg_idx = r->str_arg_idx;
            ev.flags = 0;
            if (r->str_arg_idx >= 0 && r->str_arg_idx < 6)
                splyra_copy_str_safe(ev.str, str_cache[r->str_arg_idx], sizeof(ev.str));
            splyra_push_event_locked(uid, tgid, &ev);
        }
        if (!has_set_ret) {
            bridge_unlock();
            return;
        }
    }

    if (has_trace || has_set_ret) {
        args->local.data4 = matched_mask;
        args->local.data5 = ((uint64_t)uid << 32) | (uint32_t)tgid;
        args->local.data6 = raw_args[0];
        args->local.data7 = (uint64_t)(uint32_t)tid;
    }
    bridge_unlock();
}

void splyra_after_generic_syscall(hook_fargs6_t *args, void *udata)
{
    uint64_t matched_mask = args->local.data4;
    uid_t uid;
    pid_t tgid;
    pid_t tid;
    uint32_t nr;
    uint64_t orig_arg0;
    struct sc_after_item items[MAX_SC_RULES];
    int item_cnt = 0;
    int has_set_ret = 0;
    int64_t forced_ret = 0;
    uint32_t need_str_mask = 0;
    char str_cache[6][SPLYRA_EV_STR_LEN];
    uint64_t cur_args[6];
    uint64_t ev_pc = 0;
    uint64_t ev_lr = 0;
    uint64_t ev_sp = 0;
    int i;
    int k;

    if (matched_mask == 0)
        return;

    nr = (uint32_t)(uintptr_t)udata;
    uid = (uid_t)(args->local.data5 >> 32);
    tgid = (pid_t)(uint32_t)(args->local.data5 & 0xFFFFFFFFU);
    orig_arg0 = args->local.data6;
    tid = (pid_t)(uint32_t)args->local.data7;

    bridge_lock();
    for (i = 0; i < MAX_SC_RULES; i++) {
        struct splyra_sc_rule *r = &g_sc_rules[i];
        if ((matched_mask & (1ULL << i)) == 0)
            continue;
        if (!r->active || r->muted || r->uid != uid || r->nr != nr ||
            (r->owner_tgid != 0 && r->owner_tgid != tgid)) {
            continue;
        }
        if ((r->flags & SPLYRA_SC_FLAG_SET_RET) != 0) {
            has_set_ret = 1;
            forced_ret = r->ret_val;
        }
        if ((r->flags & SPLYRA_SC_FLAG_TRACE) != 0) {
            if (nr == __NR_execve)
                continue; /* Already traced on entry */
            items[item_cnt].rule_id = r->rule_id;
            items[item_cnt].flags = r->flags;
            items[item_cnt].str_arg_idx = r->str_arg_idx;
            item_cnt++;
            if (r->str_arg_idx >= 0 && r->str_arg_idx < 6)
                need_str_mask |= (1U << r->str_arg_idx);
        }
    }
    bridge_unlock();

    if (has_set_ret)
        args->ret = (uint64_t)forced_ret;

    if (item_cnt == 0)
        return;

    read_syscall_pt_regs(args, &ev_pc, &ev_lr, &ev_sp);
    cur_args[0] = orig_arg0;
    for (k = 1; k < 6; k++)
        cur_args[k] = syscall_argn(args, k);

    for (k = 0; k < 6; k++) {
        str_cache[k][0] = '\0';
        if ((need_str_mask & (1U << k)) != 0)
            read_user_str_arg(cur_args[k], str_cache[k]);
    }

    bridge_lock();
    for (i = 0; i < item_cnt; i++) {
        struct splyra_event ev;
        int32_t sidx = items[i].str_arg_idx;
        memset(&ev, 0, sizeof(ev));
        ev.seq = ++g_ev_seq;
        ev.ts_ns = splyra_get_ktime_ns();
        ev.rule_id = items[i].rule_id;
        ev.kind = ((items[i].flags & SPLYRA_SC_FLAG_SET_RET) != 0) ? 2U : 1U;
        ev.nr = nr;
        ev.uid = uid;
        ev.tgid = tgid;
        ev.tid = tid;
        for (k = 0; k < 6; k++)
            ev.args[k] = cur_args[k];
        ev.ret = (int64_t)args->ret;
        ev.pc = ev_pc;
        ev.lr = ev_lr;
        ev.sp = ev_sp;
        ev.str_arg_idx = sidx;
        ev.flags = SPLYRA_EV_FLAG_HAS_RET;
        if (sidx >= 0 && sidx < 6)
            splyra_copy_str_safe(ev.str, str_cache[sidx], sizeof(ev.str));
        splyra_push_event_locked(uid, tgid, &ev);
    }
    bridge_unlock();
}

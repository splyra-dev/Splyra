#include "splyra_bridge.h"

void splyra_before_ptrace(hook_fargs4_t *args, void *udata)
{
    unsigned long req;
    uid_t uid;
    pid_t tgid;
    uint32_t pol;

    (void)udata;
    if (__atomic_load_n(&g_active_policies, __ATOMIC_RELAXED) <= 0)
        return;

    uid = current_uid();
    tgid = splyra_get_current_tgid();
    bridge_lock();
    pol = splyra_get_effective_policy_locked(uid, tgid);
    bridge_unlock();
    if ((pol & SPLYRA_POLICY_BLOCK_PTRACE) == 0)
        return;

    req = (unsigned long)syscall_argn(args, 0);
    if (req == PTRACE_TRACEME) {
        bridge_lock();
        splyra_record_policy_hit_locked(uid, tgid, SPLYRA_POLICY_BLOCK_PTRACE);
        bridge_unlock();
        args->skip_origin = 1;
        args->ret = 0;
        pr_info("[splyra_bridge] blocked PTRACE_TRACEME uid=%u tgid=%d\n", uid, tgid);
    } else if (req == PTRACE_ATTACH || req == PTRACE_SEIZE) {
        bridge_lock();
        splyra_record_policy_hit_locked(uid, tgid, SPLYRA_POLICY_BLOCK_PTRACE);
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

void splyra_before_kill(hook_fargs2_t *args, void *udata)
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
    tgid = splyra_get_current_tgid();
    target_pid = (pid_t)syscall_argn(args, 0);
    if (target_pid != tgid && target_pid != 0 && target_pid != -tgid)
        return;

    bridge_lock();
    pol = splyra_get_effective_policy_locked(uid, tgid);
    if ((pol & SPLYRA_POLICY_BLOCK_SELF_KILL) != 0) {
        splyra_record_policy_hit_locked(uid, tgid, SPLYRA_POLICY_BLOCK_SELF_KILL);
        bridge_unlock();
        args->skip_origin = 1;
        args->ret = 0;
        pr_info("[splyra_bridge] blocked self kill(pid=%d, sig=%d) uid=%u tgid=%d\n",
                target_pid, sig, uid, tgid);
        return;
    }
    bridge_unlock();
}

void splyra_before_tkill(hook_fargs2_t *args, void *udata)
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
    tgid = splyra_get_current_tgid();
    bridge_lock();
    pol = splyra_get_effective_policy_locked(uid, tgid);
    if ((pol & SPLYRA_POLICY_BLOCK_SELF_KILL) != 0) {
        splyra_record_policy_hit_locked(uid, tgid, SPLYRA_POLICY_BLOCK_SELF_KILL);
        bridge_unlock();
        args->skip_origin = 1;
        args->ret = 0;
        pr_info("[splyra_bridge] blocked tkill(tid=%d, sig=%d) uid=%u tgid=%d\n",
                tid, sig, uid, tgid);
        return;
    }
    bridge_unlock();
}

void splyra_before_tgkill(hook_fargs3_t *args, void *udata)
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
    tgid = splyra_get_current_tgid();
    if (target_tgid != tgid)
        return;

    bridge_lock();
    pol = splyra_get_effective_policy_locked(uid, tgid);
    if ((pol & SPLYRA_POLICY_BLOCK_SELF_KILL) != 0) {
        splyra_record_policy_hit_locked(uid, tgid, SPLYRA_POLICY_BLOCK_SELF_KILL);
        bridge_unlock();
        args->skip_origin = 1;
        args->ret = 0;
        pr_info("[splyra_bridge] blocked self tgkill(tgid=%d, sig=%d) uid=%u\n",
                target_tgid, sig, uid);
        return;
    }
    bridge_unlock();
}

void splyra_before_exit_group(hook_fargs1_t *args, void *udata)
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
    tgid = splyra_get_current_tgid();

    bridge_lock();
    pol = splyra_get_effective_policy_locked(uid, tgid);
    if ((pol & SPLYRA_POLICY_BLOCK_EXIT_GRP) != 0 ||
        ((pol & SPLYRA_POLICY_BLOCK_SELF_KILL) != 0 && status != 0)) {
        splyra_record_policy_hit_locked(
            uid, tgid,
            (pol & SPLYRA_POLICY_BLOCK_EXIT_GRP) ? SPLYRA_POLICY_BLOCK_EXIT_GRP : SPLYRA_POLICY_BLOCK_SELF_KILL);
        bridge_unlock();
        args->skip_origin = 1;
        args->ret = 0;
        pr_info("[splyra_bridge] blocked exit_group(%d) uid=%u tgid=%d\n", status, uid, tgid);
        return;
    }
    bridge_unlock();
}

void splyra_before_do_exit(hook_fargs1_t *args, void *udata)
{
    pid_t pid;
    pid_t tgid;
    int removed = 0;
    int hw_removed = 0;
    struct splyra_event *free_bufs[MAX_EVENT_RINGS];
    int free_cnt = 0;
    void *free_bps[MAX_HW_WATCHES];
    int bp_cnt = 0;
    int i;

    (void)args;
    (void)udata;
    if (__atomic_load_n(&g_active_rules, __ATOMIC_RELAXED) <= 0 &&
        __atomic_load_n(&g_active_redirects, __ATOMIC_RELAXED) <= 0 &&
        __atomic_load_n(&g_active_maps_rules, __ATOMIC_RELAXED) <= 0 &&
        __atomic_load_n(&g_active_policies, __ATOMIC_RELAXED) <= 0 &&
        __atomic_load_n(&g_active_tracked_fds, __ATOMIC_RELAXED) <= 0 &&
        __atomic_load_n(&g_active_sc_rules, __ATOMIC_RELAXED) <= 0 &&
        __atomic_load_n(&g_active_hw_watches, __ATOMIC_RELAXED) <= 0 &&
        __atomic_load_n(&g_active_fd_hide_rules, __ATOMIC_RELAXED) <= 0 &&
        __atomic_load_n(&g_active_uname_rules, __ATOMIC_RELAXED) <= 0) {
        return;
    }

    pid = splyra_get_current_pid();
    tgid = splyra_get_current_tgid();
    if (tgid <= 0)
        return;

    if (pid != tgid) {
        if (__atomic_load_n(&g_active_hw_watches, __ATOMIC_RELAXED) <= 0)
            return;
        bridge_lock();
        splyra_hwbp_detach_exit_locked(pid, tgid, 0, free_bps, &bp_cnt, &hw_removed);
        if (hw_removed > 0)
            splyra_refresh_counts_locked();
        bridge_unlock();
        splyra_hwbp_unreg_list(free_bps, bp_cnt);
        return;
    }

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
    for (i = 0; i < MAX_SC_RULES; i++) {
        if (g_sc_rules[i].active && g_sc_rules[i].owner_tgid == tgid) {
            g_sc_rules[i].active = 0;
            g_sc_rules[i].muted = 0;
            g_sc_rules[i].rule_id = 0;
            g_sc_rules[i].owner_tgid = 0;
            g_sc_rules[i].match_str[0] = '\0';
            removed++;
        }
    }
    for (i = 0; i < MAX_EVENT_RINGS; i++) {
        if (g_event_rings[i].active && g_event_rings[i].owner_tgid == tgid) {
            if (g_event_rings[i].buf && free_cnt < MAX_EVENT_RINGS)
                free_bufs[free_cnt++] = g_event_rings[i].buf;
            g_event_rings[i].active = 0;
            g_event_rings[i].buf = NULL;
            g_event_rings[i].head = 0;
            g_event_rings[i].tail = 0;
            g_event_rings[i].dropped = 0;
        }
    }
    for (i = 0; i < MAX_TRACKED_FDS; i++) {
        if (g_tracked_fds[i].active && g_tracked_fds[i].tgid == tgid) {
            g_tracked_fds[i].active = 0;
            g_tracked_fds[i].orig_path[0] = '\0';
        }
    }
    for (i = 0; i < MAX_FD_HIDE_RULES; i++) {
        if (g_fd_hide_rules[i].active && g_fd_hide_rules[i].owner_tgid == tgid) {
            g_fd_hide_rules[i].active = 0;
            g_fd_hide_rules[i].owner_tgid = 0;
            g_fd_hide_rules[i].pattern[0] = '\0';
            removed++;
        }
    }
    for (i = 0; i < MAX_UNAME_RULES; i++) {
        if (g_uname_rules[i].active && g_uname_rules[i].owner_tgid == tgid) {
            g_uname_rules[i].active = 0;
            g_uname_rules[i].owner_tgid = 0;
            g_uname_rules[i].mask = 0;
            removed++;
        }
    }
    splyra_hwbp_detach_exit_locked(pid, tgid, 1, free_bps, &bp_cnt, &hw_removed);
    removed += hw_removed;
    splyra_refresh_counts_locked();
    bridge_unlock();

    splyra_hwbp_unreg_list(free_bps, bp_cnt);
    splyra_free_detached_ring_bufs(free_bufs, free_cnt);

    if (removed > 0)
        pr_info("[splyra_bridge] auto-cleaned %d rule(s) on process exit tgid=%d\n", removed, tgid);
}

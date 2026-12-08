#include "splyra_bridge.h"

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
                __atomic_load_n(&g_active_policies, __ATOMIC_RELAXED) +
                __atomic_load_n(&g_active_sc_rules, __ATOMIC_RELAXED) +
                __atomic_load_n(&g_active_hw_watches, __ATOMIC_RELAXED);
        hits = g_total_hits;
        bridge_unlock();

        len = snprintf(resp, sizeof(resp),
                       "splyra-bridge %s kpver=0x%x sessions=%d rules=%d hits=%llu exit_hook=%d mem_ops=%d hwbp_ops=%d hwbp_mode=%d",
                       SPLYRA_KPM_VER, kpver, sessions, rules,
                       (unsigned long long)hits, g_exit_hook_installed,
                       (g_access_process_vm && g_vmalloc && g_vfree) ? 1 : 0,
                       (g_hwbp_hook_mode != 0) ? 1 : 0, g_hwbp_hook_mode);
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
            if (splyra_parse_u64_hex_str(hex_in, &token) != 0 || token == 0)
                return -EINVAL;
        } else {
            token = splyra_generate_nonzero_token();
        }

        bridge_lock();
        slot = splyra_upsert_session_locked(target_uid, token);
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
        struct splyra_event *free_bufs[MAX_EVENT_RINGS];
        int free_cnt = 0;
        void *free_bps[MAX_HW_WATCHES];
        int bp_cnt = 0;
        int len;

        bridge_lock();
        (void)splyra_revoke_uid_locked(target_uid, &revoked_sess, &removed_rules, free_bufs, &free_cnt, free_bps, &bp_cnt);
        bridge_unlock();
        splyra_hwbp_unreg_list(free_bps, bp_cnt);
        splyra_free_detached_ring_bufs(free_bufs, free_cnt);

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
        struct splyra_event *free_bufs[MAX_EVENT_RINGS];
        int free_cnt = 0;
        void *free_bps[MAX_HW_WATCHES];
        int bp_cnt = 0;
        int len;
        bridge_lock();
        splyra_clear_all_state_locked(free_bufs, &free_cnt, free_bps, &bp_cnt);
        bridge_unlock();
        splyra_hwbp_unreg_list(free_bps, bp_cnt);
        splyra_free_detached_ring_bufs(free_bufs, free_cnt);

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

void splyra_before_prctl(hook_fargs5_t *args, void *udata)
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
    authorized = splyra_is_authorized_locked(uid, token);
    bridge_unlock();

    if (!authorized)
        return;

    tgid = splyra_get_current_tgid();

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
        if (!splyra_is_authorized_locked(uid, token)) {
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
                    splyra_copy_str_safe(g_rules[i].pattern, pat, sizeof(g_rules[i].pattern));
                    g_rules[i].hits = 0;
                    slot = i;
                    break;
                }
            }
            splyra_refresh_counts_locked();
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
            splyra_refresh_counts_locked();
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
        if (!splyra_is_authorized_locked(uid, token)) {
            bridge_unlock();
            return;
        }
        for (i = 0; i < MAX_REDIRECTS; i++) {
            if (g_redirects[i].active && g_redirects[i].uid == uid &&
                g_redirects[i].owner_tgid == rule_tgid &&
                strcmp(g_redirects[i].from, redir_in) == 0) {
                splyra_copy_str_safe(g_redirects[i].to, to_ptr, sizeof(g_redirects[i].to));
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
                    splyra_copy_str_safe(g_redirects[i].from, redir_in, sizeof(g_redirects[i].from));
                    splyra_copy_str_safe(g_redirects[i].to, to_ptr, sizeof(g_redirects[i].to));
                    g_redirects[i].hits = 0;
                    slot = i;
                    break;
                }
            }
            splyra_refresh_counts_locked();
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
            splyra_refresh_counts_locked();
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
        if (!splyra_is_authorized_locked(uid, token)) {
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
                    splyra_copy_str_safe(g_maps_rules[i].keyword, pat, sizeof(g_maps_rules[i].keyword));
                    g_maps_rules[i].hits = 0;
                    slot = i;
                    break;
                }
            }
            splyra_refresh_counts_locked();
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
            splyra_refresh_counts_locked();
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
        if (!splyra_is_authorized_locked(uid, token)) {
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
        splyra_refresh_counts_locked();
        eff = splyra_get_effective_policy_locked(uid, tgid);
        bridge_unlock();
        rc = (long)eff;
        break;
    }
    case SPLYRA_CMD_POLICY_GET: {
        uint32_t eff;
        bridge_lock();
        eff = splyra_get_effective_policy_locked(uid, tgid);
        bridge_unlock();
        rc = (long)eff;
        break;
    }
    case SPLYRA_CMD_SC_RULE_ADD: {
        struct splyra_sc_rule_req req;
        pid_t rule_tgid;
        int rule_slot = -1;
        uint32_t new_id = 0;
        int hook_rc;

        if (!in_user) {
            rc = -EINVAL;
            break;
        }
        memset(&req, 0, sizeof(req));
        if (splyra_safe_copy_from_user(&req, in_user, sizeof(req)) != 0) {
            rc = -EFAULT;
            break;
        }
        req.match_str[sizeof(req.match_str) - 1] = '\0';
        if (req.nr >= MAX_DYN_SYSCALL_NR || req.nr == __NR_rt_sigreturn) {
            rc = -EINVAL;
            break;
        }
        if ((req.flags & (SPLYRA_SC_FLAG_TRACE | SPLYRA_SC_FLAG_SKIP | SPLYRA_SC_FLAG_SET_RET)) == 0) {
            rc = -EINVAL;
            break;
        }
        if ((req.flags & SPLYRA_SC_FLAG_MATCH_STR) != 0 &&
            (req.str_arg_idx < 0 || req.str_arg_idx >= 6 || req.match_str[0] == '\0')) {
            rc = -EINVAL;
            break;
        }
        if ((req.flags & SPLYRA_SC_FLAG_MATCH_ARG) != 0 &&
            (req.match_arg_idx < 0 || req.match_arg_idx >= 6)) {
            rc = -EINVAL;
            break;
        }

        rule_tgid = (req.flags & SPLYRA_SC_FLAG_PERSIST_UID) ? 0 : tgid;
        if ((req.flags & SPLYRA_SC_FLAG_TRACE) != 0) {
            int ring_rc = splyra_ensure_event_ring(uid, rule_tgid, token);
            if (ring_rc != 0) {
                rc = (long)ring_rc;
                break;
            }
        }

        hook_rc = splyra_ensure_dyn_syscall_hooked(req.nr);
        if (hook_rc != 0) {
            rc = hook_rc;
            break;
        }

        bridge_lock();
        if (!splyra_is_authorized_locked(uid, token)) {
            bridge_unlock();
            return;
        }
        for (i = 0; i < MAX_SC_RULES; i++) {
            if (!g_sc_rules[i].active) {
                rule_slot = i;
                break;
            }
        }
        if (rule_slot >= 0) {
            new_id = g_next_rule_id++;
            if (new_id == 0)
                new_id = g_next_rule_id++;
            g_sc_rules[rule_slot].active = 1;
            g_sc_rules[rule_slot].muted = 0;
            g_sc_rules[rule_slot].rule_id = new_id;
            g_sc_rules[rule_slot].uid = uid;
            g_sc_rules[rule_slot].owner_tgid = rule_tgid;
            g_sc_rules[rule_slot].nr = req.nr;
            g_sc_rules[rule_slot].flags = req.flags;
            g_sc_rules[rule_slot].str_arg_idx = req.str_arg_idx;
            g_sc_rules[rule_slot].match_arg_idx = req.match_arg_idx;
            g_sc_rules[rule_slot].match_arg_val = req.match_arg_val;
            g_sc_rules[rule_slot].ret_val = req.ret_val;
            splyra_copy_str_safe(g_sc_rules[rule_slot].match_str, req.match_str, sizeof(g_sc_rules[rule_slot].match_str));
            g_sc_rules[rule_slot].hits = 0;
            splyra_refresh_counts_locked();
        }
        bridge_unlock();

        rc = (rule_slot >= 0) ? (long)new_id : -ENOSPC;
        break;
    }
    case SPLYRA_CMD_SC_RULE_DEL: {
        uint32_t target_id = (uint32_t)(unsigned long)in_user;
        int removed = 0;
        if (target_id == 0) {
            rc = -EINVAL;
            break;
        }
        bridge_lock();
        for (i = 0; i < MAX_SC_RULES; i++) {
            if (g_sc_rules[i].active && g_sc_rules[i].uid == uid &&
                g_sc_rules[i].rule_id == target_id &&
                (g_sc_rules[i].owner_tgid == 0 || g_sc_rules[i].owner_tgid == tgid)) {
                g_sc_rules[i].active = 0;
                g_sc_rules[i].muted = 0;
                g_sc_rules[i].rule_id = 0;
                g_sc_rules[i].owner_tgid = 0;
                g_sc_rules[i].match_str[0] = '\0';
                removed++;
            }
        }
        if (removed > 0)
            splyra_refresh_counts_locked();
        bridge_unlock();
        rc = removed;
        break;
    }
    case SPLYRA_CMD_POLL_EVENTS: {
        unsigned long want = (unsigned long)in_user;
        struct splyra_event *batch = NULL;
        uint32_t copied = 0;

        if (!out_user || want == 0) {
            rc = -EINVAL;
            break;
        }
        if (want > MAX_POLL_BATCH)
            want = MAX_POLL_BATCH;
        if (!g_vmalloc || !g_vfree) {
            rc = -EOPNOTSUPP;
            break;
        }
        batch = (struct splyra_event *)g_vmalloc(want * sizeof(struct splyra_event));
        if (!batch) {
            rc = -ENOMEM;
            break;
        }

        bridge_lock();
        for (i = 0; i < MAX_EVENT_RINGS && copied < (uint32_t)want; i++) {
            if (g_event_rings[i].active && g_event_rings[i].uid == uid &&
                g_event_rings[i].owner_tgid == tgid && g_event_rings[i].buf != NULL) {
                while (copied < (uint32_t)want && g_event_rings[i].tail != g_event_rings[i].head) {
                    uint32_t idx = g_event_rings[i].tail & (SPLYRA_RING_CAP - 1U);
                    memcpy(&batch[copied], &g_event_rings[i].buf[idx], sizeof(struct splyra_event));
                    g_event_rings[i].tail++;
                    copied++;
                }
            }
        }
        for (i = 0; i < MAX_EVENT_RINGS && copied < (uint32_t)want; i++) {
            if (g_event_rings[i].active && g_event_rings[i].uid == uid &&
                g_event_rings[i].owner_tgid == 0 && g_event_rings[i].buf != NULL) {
                while (copied < (uint32_t)want && g_event_rings[i].tail != g_event_rings[i].head) {
                    uint32_t idx = g_event_rings[i].tail & (SPLYRA_RING_CAP - 1U);
                    memcpy(&batch[copied], &g_event_rings[i].buf[idx], sizeof(struct splyra_event));
                    g_event_rings[i].tail++;
                    copied++;
                }
            }
        }
        bridge_unlock();

        if (copied > 0) {
            if (splyra_safe_copy_to_user(out_user, batch, (size_t)copied * sizeof(struct splyra_event)) != 0)
                rc = -EFAULT;
            else
                rc = (long)copied;
        } else {
            rc = 0;
        }
        g_vfree(batch);
        splyra_hwbp_sweep_muted(uid, tgid);
        break;
    }
    case SPLYRA_CMD_RING_STATS: {
        struct splyra_ring_stats stats;
        if (!out_user) {
            rc = -EINVAL;
            break;
        }
        memset(&stats, 0, sizeof(stats));
        stats.capacity = SPLYRA_RING_CAP;
        bridge_lock();
        for (i = 0; i < MAX_EVENT_RINGS; i++) {
            if (g_event_rings[i].active && g_event_rings[i].uid == uid &&
                (g_event_rings[i].owner_tgid == tgid || g_event_rings[i].owner_tgid == 0)) {
                stats.dropped += g_event_rings[i].dropped;
                stats.pending += (g_event_rings[i].head - g_event_rings[i].tail);
            }
        }
        bridge_unlock();
        if (splyra_safe_copy_to_user(out_user, &stats, sizeof(stats)) != 0)
            rc = -EFAULT;
        else
            rc = 0;
        break;
    }
    case SPLYRA_CMD_MEM_READ:
        rc = splyra_cmd_mem_read(uid, tgid, in_user);
        break;
    case SPLYRA_CMD_MEM_WRITE:
        rc = splyra_cmd_mem_write(uid, tgid, in_user);
        break;
    case SPLYRA_CMD_HWBP_ADD:
        rc = splyra_cmd_hwbp_add(uid, tgid, token, in_user);
        break;
    case SPLYRA_CMD_HWBP_DEL:
        rc = splyra_cmd_hwbp_del(uid, tgid, (uint32_t)(unsigned long)in_user);
        break;
    case SPLYRA_CMD_RULE_SET_ENABLED: {
        uint32_t target_id = (uint32_t)(unsigned long)in_user;
        int enable = ((unsigned long)out_user != 0) ? 1 : 0;
        int updated = 0;
        if (target_id == 0) {
            rc = -EINVAL;
            break;
        }
        bridge_lock();
        for (i = 0; i < MAX_SC_RULES; i++) {
            if (g_sc_rules[i].active && g_sc_rules[i].uid == uid &&
                g_sc_rules[i].rule_id == target_id &&
                (g_sc_rules[i].owner_tgid == 0 || g_sc_rules[i].owner_tgid == tgid)) {
                g_sc_rules[i].muted = enable ? 0 : 1;
                updated++;
            }
        }
        for (i = 0; i < MAX_HW_WATCHES; i++) {
            if (g_hw_watches[i].active && g_hw_watches[i].uid == uid &&
                g_hw_watches[i].owner_tgid == tgid &&
                g_hw_watches[i].rule_id == target_id) {
                g_hw_watches[i].user_disabled = enable ? 0 : 1;
                updated++;
            }
        }
        if (updated > 0)
            splyra_refresh_counts_locked();
        bridge_unlock();
        rc = (updated > 0) ? (long)updated : -ENOENT;
        break;
    }
    case SPLYRA_CMD_DIAG: {
        struct splyra_diag_info *diag;
        uint64_t dfr0 = 0;
        uint64_t mdscr = 0;
        uint32_t sess_cnt = 0;
        uint32_t rule_cnt = 0;
        uint32_t total_logs;
        uint32_t lcount;
        uint32_t lstart;
        uint32_t k;
        int lpos = 0;

        if (!out_user) {
            rc = -EINVAL;
            break;
        }
        if (!g_vmalloc || !g_vfree) {
            rc = -EOPNOTSUPP;
            break;
        }
        diag = (struct splyra_diag_info *)g_vmalloc(sizeof(*diag));
        if (!diag) {
            rc = -ENOMEM;
            break;
        }
        memset(diag, 0, sizeof(*diag));
        splyra_copy_str_safe(diag->version, SPLYRA_KPM_VER, sizeof(diag->version));
        diag->kpver = kpver;
        if (g_exit_hook_installed)
            diag->flags |= SPLYRA_DIAG_FLAG_EXIT_HOOK;
        if (g_arch_copy_from_user && g_vmalloc && g_vfree)
            diag->flags |= SPLYRA_DIAG_FLAG_BUF_OPS;
        if (g_access_process_vm && g_vmalloc && g_vfree)
            diag->flags |= SPLYRA_DIAG_FLAG_MEM_OPS;
        if (g_hwbp_hook_mode != 0)
            diag->flags |= SPLYRA_DIAG_FLAG_HWBP_OPS;
        if (g_hooked_openat2)
            diag->flags |= SPLYRA_DIAG_FLAG_OPENAT2;
        if (g_hooked_faccessat2)
            diag->flags |= SPLYRA_DIAG_FLAG_FACCESSAT2;
        if (g_hooked_statx)
            diag->flags |= SPLYRA_DIAG_FLAG_STATX;
        if (g_hooked_inotify_add_watch)
            diag->flags |= SPLYRA_DIAG_FLAG_INOTIFY;
        if (g_hooked_uname)
            diag->flags |= SPLYRA_DIAG_FLAG_UNAME;

        diag->hwbp_mode = g_hwbp_hook_mode;
        diag->ring_cap = SPLYRA_RING_CAP;

        asm volatile(
            "mrs %0, id_aa64dfr0_el1\n\t"
            "mrs %1, mdscr_el1\n\t"
            : "=r"(dfr0), "=r"(mdscr)
        );
        diag->brp_slots = (uint32_t)(((dfr0 >> 12) & 0xFULL) + 1ULL);
        diag->wrp_slots = (uint32_t)(((dfr0 >> 20) & 0xFULL) + 1ULL);
        diag->mdscr_el1 = mdscr;

        bridge_lock();
        for (i = 0; i < MAX_SESSIONS; i++) {
            if (g_sessions[i].active)
                sess_cnt++;
        }
        for (i = 0; i < MAX_RULES; i++) {
            if (g_rules[i].active)
                rule_cnt++;
        }
        for (i = 0; i < MAX_REDIRECTS; i++) {
            if (g_redirects[i].active)
                rule_cnt++;
        }
        for (i = 0; i < MAX_MAPS_RULES; i++) {
            if (g_maps_rules[i].active)
                rule_cnt++;
        }
        for (i = 0; i < MAX_POLICIES; i++) {
            if (g_policies[i].active && g_policies[i].flags != 0)
                rule_cnt++;
        }
        for (i = 0; i < MAX_SC_RULES; i++) {
            if (g_sc_rules[i].active)
                rule_cnt++;
        }
        for (i = 0; i < MAX_HW_WATCHES; i++) {
            if (g_hw_watches[i].active)
                rule_cnt++;
        }
        for (i = 0; i < MAX_FD_HIDE_RULES; i++) {
            if (g_fd_hide_rules[i].active)
                rule_cnt++;
        }
        for (i = 0; i < MAX_UNAME_RULES; i++) {
            if (g_uname_rules[i].active)
                rule_cnt++;
        }
        diag->sessions = sess_cnt;
        diag->active_rules = rule_cnt;
        diag->total_hits = g_total_hits;

        total_logs = g_diag_head;
        lcount = (total_logs < SPLYRA_DIAG_LOG_CAP) ? total_logs : SPLYRA_DIAG_LOG_CAP;
        lstart = total_logs - lcount;
        diag->log_seq = total_logs;
        for (k = 0; k < lcount; k++) {
            const char *line = g_diag_lines[(lstart + k) % SPLYRA_DIAG_LOG_CAP];
            int w;
            if (line[0] == '\0')
                continue;
            w = snprintf(diag->logs + lpos, (size_t)SPLYRA_DIAG_TEXT_MAX - (size_t)lpos, "%s\n", line);
            if (w <= 0 || lpos + w >= SPLYRA_DIAG_TEXT_MAX)
                break;
            lpos += w;
            diag->log_count++;
        }
        bridge_unlock();

        rc = (splyra_safe_copy_to_user(out_user, diag, sizeof(*diag)) == 0) ? 0L : -EFAULT;
        g_vfree(diag);
        break;
    }
    case SPLYRA_CMD_FD_HIDE_ADD: {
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
        if (!splyra_is_authorized_locked(uid, token)) {
            bridge_unlock();
            return;
        }
        for (i = 0; i < MAX_FD_HIDE_RULES; i++) {
            if (g_fd_hide_rules[i].active && g_fd_hide_rules[i].uid == uid &&
                g_fd_hide_rules[i].owner_tgid == rule_tgid &&
                strcmp(g_fd_hide_rules[i].pattern, pat) == 0) {
                slot = i;
                break;
            }
        }
        if (slot < 0) {
            for (i = 0; i < MAX_FD_HIDE_RULES; i++) {
                if (!g_fd_hide_rules[i].active) {
                    g_fd_hide_rules[i].active = 1;
                    g_fd_hide_rules[i].uid = uid;
                    g_fd_hide_rules[i].owner_tgid = rule_tgid;
                    splyra_copy_str_safe(g_fd_hide_rules[i].pattern, pat, sizeof(g_fd_hide_rules[i].pattern));
                    g_fd_hide_rules[i].hits = 0;
                    slot = i;
                    break;
                }
            }
            splyra_refresh_counts_locked();
        }
        bridge_unlock();
        rc = (slot >= 0) ? slot : -ENOSPC;
        break;
    }
    case SPLYRA_CMD_FD_HIDE_DEL: {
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
        for (i = 0; i < MAX_FD_HIDE_RULES; i++) {
            if (g_fd_hide_rules[i].active && g_fd_hide_rules[i].uid == uid &&
                (g_fd_hide_rules[i].owner_tgid == 0 || g_fd_hide_rules[i].owner_tgid == tgid) &&
                strcmp(g_fd_hide_rules[i].pattern, pat) == 0) {
                g_fd_hide_rules[i].active = 0;
                g_fd_hide_rules[i].owner_tgid = 0;
                g_fd_hide_rules[i].pattern[0] = '\0';
                removed++;
            }
        }
        if (removed > 0)
            splyra_refresh_counts_locked();
        bridge_unlock();
        rc = removed;
        break;
    }
    case SPLYRA_CMD_UNAME_SET: {
        struct splyra_uname_req ureq;
        unsigned long flags = (unsigned long)out_user;
        pid_t rule_tgid = (flags & SPLYRA_RULE_PERSIST_UID) ? 0 : tgid;
        int slot = -1;
        if (!in_user) {
            rc = -EINVAL;
            break;
        }
        memset(&ureq, 0, sizeof(ureq));
        if (splyra_safe_copy_from_user(&ureq, in_user, sizeof(ureq)) != 0) {
            rc = -EFAULT;
            break;
        }
        ureq.mask &= 0x1FU;
        if (ureq.mask == 0) {
            rc = -EINVAL;
            break;
        }
        ureq.sysname[SPLYRA_UNAME_FIELD_LEN - 1] = '\0';
        ureq.nodename[SPLYRA_UNAME_FIELD_LEN - 1] = '\0';
        ureq.release[SPLYRA_UNAME_FIELD_LEN - 1] = '\0';
        ureq.version[SPLYRA_UNAME_FIELD_LEN - 1] = '\0';
        ureq.machine[SPLYRA_UNAME_FIELD_LEN - 1] = '\0';

        bridge_lock();
        if (!splyra_is_authorized_locked(uid, token)) {
            bridge_unlock();
            return;
        }
        for (i = 0; i < MAX_UNAME_RULES; i++) {
            if (g_uname_rules[i].active && g_uname_rules[i].uid == uid &&
                g_uname_rules[i].owner_tgid == rule_tgid) {
                slot = i;
                break;
            }
        }
        if (slot < 0) {
            for (i = 0; i < MAX_UNAME_RULES; i++) {
                if (!g_uname_rules[i].active) {
                    slot = i;
                    g_uname_rules[i].hits = 0;
                    break;
                }
            }
        }
        if (slot >= 0) {
            g_uname_rules[slot].active = 1;
            g_uname_rules[slot].uid = uid;
            g_uname_rules[slot].owner_tgid = rule_tgid;
            g_uname_rules[slot].mask = ureq.mask;
            splyra_copy_str_safe(g_uname_rules[slot].sysname, ureq.sysname, SPLYRA_UNAME_FIELD_LEN);
            splyra_copy_str_safe(g_uname_rules[slot].nodename, ureq.nodename, SPLYRA_UNAME_FIELD_LEN);
            splyra_copy_str_safe(g_uname_rules[slot].release, ureq.release, SPLYRA_UNAME_FIELD_LEN);
            splyra_copy_str_safe(g_uname_rules[slot].version, ureq.version, SPLYRA_UNAME_FIELD_LEN);
            splyra_copy_str_safe(g_uname_rules[slot].machine, ureq.machine, SPLYRA_UNAME_FIELD_LEN);
            splyra_refresh_counts_locked();
        }
        bridge_unlock();
        rc = (slot >= 0) ? slot : -ENOSPC;
        break;
    }
    case SPLYRA_CMD_UNAME_CLEAR: {
        int removed = 0;
        bridge_lock();
        for (i = 0; i < MAX_UNAME_RULES; i++) {
            if (g_uname_rules[i].active && g_uname_rules[i].uid == uid &&
                (g_uname_rules[i].owner_tgid == 0 || g_uname_rules[i].owner_tgid == tgid)) {
                g_uname_rules[i].active = 0;
                g_uname_rules[i].owner_tgid = 0;
                g_uname_rules[i].mask = 0;
                removed++;
            }
        }
        if (removed > 0)
            splyra_refresh_counts_locked();
        bridge_unlock();
        rc = removed;
        break;
    }
    case SPLYRA_CMD_CLEAR: {
        int all_uid = ((unsigned long)in_user != 0) ? 1 : 0;
        int removed = 0;
        struct splyra_event *free_bufs[MAX_EVENT_RINGS];
        int free_cnt = 0;
        void *free_bps[MAX_HW_WATCHES];
        int bp_cnt = 0;
        bridge_lock();
        splyra_clear_uid_rules_locked(uid, tgid, all_uid, &removed, free_bufs, &free_cnt, free_bps, &bp_cnt);
        bridge_unlock();
        splyra_hwbp_unreg_list(free_bps, bp_cnt);
        splyra_free_detached_ring_bufs(free_bufs, free_cnt);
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
        eff = splyra_get_effective_policy_locked(uid, tgid);
        if (eff != 0) {
            int w = snprintf(resp + pos, sizeof(resp) - (size_t)pos,
                             "policy:0x%x (tracer=%d ptrace=%d selfkill=%d exitgrp=%d)\n",
                             eff,
                             (eff & SPLYRA_POLICY_HIDE_TRACER_PID) ? 1 : 0,
                             (eff & SPLYRA_POLICY_BLOCK_PTRACE) ? 1 : 0,
                             (eff & SPLYRA_POLICY_BLOCK_SELF_KILL) ? 1 : 0,
                             (eff & SPLYRA_POLICY_BLOCK_EXIT_GRP) ? 1 : 0);
            if (w > 0) {
                if (pos + w >= (int)sizeof(resp)) {
                    pos = (int)sizeof(resp) - 1;
                    goto list_done;
                }
                pos += w;
            }
        }
        for (i = 0; i < MAX_SC_RULES; i++) {
            if (g_sc_rules[i].active && g_sc_rules[i].uid == uid &&
                (g_sc_rules[i].owner_tgid == 0 || g_sc_rules[i].owner_tgid == tgid)) {
                int w = snprintf(resp + pos, sizeof(resp) - (size_t)pos,
                                 "sc[%u]:nr=%u flags=0x%x en=%d (tgid=%d hits=%llu)\n",
                                 g_sc_rules[i].rule_id, g_sc_rules[i].nr, g_sc_rules[i].flags,
                                 g_sc_rules[i].muted ? 0 : 1,
                                 g_sc_rules[i].owner_tgid, (unsigned long long)g_sc_rules[i].hits);
                if (w > 0) {
                    if (pos + w >= (int)sizeof(resp)) {
                        pos = (int)sizeof(resp) - 1;
                        goto list_done;
                    }
                    pos += w;
                }
            }
        }
        for (i = 0; i < MAX_HW_WATCHES; i++) {
            if (g_hw_watches[i].active && g_hw_watches[i].uid == uid &&
                g_hw_watches[i].owner_tgid == tgid) {
                int w = snprintf(resp + pos, sizeof(resp) - (size_t)pos,
                                 "hwbp[%u]:tid=%d type=%u len=%u en=%d addr=0x%llx (hits=%llu)\n",
                                 g_hw_watches[i].rule_id, g_hw_watches[i].target_tid,
                                 g_hw_watches[i].bp_type, g_hw_watches[i].bp_len,
                                 g_hw_watches[i].user_disabled ? 0 : 1,
                                 (unsigned long long)g_hw_watches[i].addr,
                                 (unsigned long long)g_hw_watches[i].hits);
                if (w > 0) {
                    if (pos + w >= (int)sizeof(resp)) {
                        pos = (int)sizeof(resp) - 1;
                        goto list_done;
                    }
                    pos += w;
                }
            }
        }
        for (i = 0; i < MAX_FD_HIDE_RULES; i++) {
            if (g_fd_hide_rules[i].active && g_fd_hide_rules[i].uid == uid &&
                (g_fd_hide_rules[i].owner_tgid == 0 || g_fd_hide_rules[i].owner_tgid == tgid)) {
                int w = snprintf(resp + pos, sizeof(resp) - (size_t)pos,
                                 "fdhide[%d]:%s (tgid=%d hits=%llu)\n",
                                 i, g_fd_hide_rules[i].pattern, g_fd_hide_rules[i].owner_tgid,
                                 (unsigned long long)g_fd_hide_rules[i].hits);
                if (w > 0) {
                    if (pos + w >= (int)sizeof(resp)) {
                        pos = (int)sizeof(resp) - 1;
                        goto list_done;
                    }
                    pos += w;
                }
            }
        }
        for (i = 0; i < MAX_UNAME_RULES; i++) {
            if (g_uname_rules[i].active && g_uname_rules[i].uid == uid &&
                (g_uname_rules[i].owner_tgid == 0 || g_uname_rules[i].owner_tgid == tgid)) {
                int w = snprintf(resp + pos, sizeof(resp) - (size_t)pos,
                                 "uname[%d]:mask=0x%x rel=%s (tgid=%d hits=%llu)\n",
                                 i, g_uname_rules[i].mask, g_uname_rules[i].release,
                                 g_uname_rules[i].owner_tgid,
                                 (unsigned long long)g_uname_rules[i].hits);
                if (w > 0) {
                    if (pos + w >= (int)sizeof(resp)) {
                        pos = (int)sizeof(resp) - 1;
                        goto list_done;
                    }
                    pos += w;
                }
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

long splyra_ctl0(const char *args, char *__user out_msg, int outlen)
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
                __atomic_load_n(&g_active_policies, __ATOMIC_RELAXED) +
                __atomic_load_n(&g_active_sc_rules, __ATOMIC_RELAXED) +
                __atomic_load_n(&g_active_hw_watches, __ATOMIC_RELAXED);
        hits = g_total_hits;
        bridge_unlock();
        snprintf(resp, sizeof(resp),
                 "splyra-bridge %s kpver=0x%x sessions=%d rules=%d hits=%llu exit_hook=%d mem_ops=%d hwbp_ops=%d hwbp_mode=%d",
                 SPLYRA_KPM_VER, kpver, sessions, rules,
                 (unsigned long long)hits, g_exit_hook_installed,
                 (g_access_process_vm && g_vmalloc && g_vfree) ? 1 : 0,
                 (g_hwbp_hook_mode != 0) ? 1 : 0, g_hwbp_hook_mode);
    } else if (strncmp(args, "grant ", 6) == 0) {
        uid_t uid = 0;
        const char *rest = NULL;
        uint64_t token = 0;
        int slot = -1;

        if (splyra_parse_u32_dec_str(args + 6, &uid, &rest) != 0) {
            snprintf(resp, sizeof(resp), "usage: grant <uid> [hex_token]");
        } else {
            while (*rest == ' ' || *rest == '\t')
                rest++;
            if (*rest != '\0') {
                if (splyra_parse_u64_hex_str(rest, &token) != 0 || token == 0) {
                    snprintf(resp, sizeof(resp), "error: invalid non-zero hex token");
                    goto out_copy;
                }
            } else {
                token = splyra_generate_nonzero_token();
            }

            bridge_lock();
            slot = splyra_upsert_session_locked(uid, token);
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
        struct splyra_event *free_bufs[MAX_EVENT_RINGS];
        int free_cnt = 0;
        void *free_bps[MAX_HW_WATCHES];
        int bp_cnt = 0;
        if (splyra_parse_u32_dec_str(args + 7, &uid, NULL) != 0) {
            snprintf(resp, sizeof(resp), "usage: revoke <uid>");
        } else {
            bridge_lock();
            (void)splyra_revoke_uid_locked(uid, &revoked_sess, &removed_rules, free_bufs, &free_cnt, free_bps, &bp_cnt);
            bridge_unlock();
            splyra_hwbp_unreg_list(free_bps, bp_cnt);
            splyra_free_detached_ring_bufs(free_bufs, free_cnt);
            snprintf(resp, sizeof(resp), "ok revoked uid=%u sessions=%d rules=%d",
                     uid, revoked_sess, removed_rules);
        }
    } else if (strcmp(args, "clear") == 0) {
        struct splyra_event *free_bufs[MAX_EVENT_RINGS];
        int free_cnt = 0;
        void *free_bps[MAX_HW_WATCHES];
        int bp_cnt = 0;
        bridge_lock();
        splyra_clear_all_state_locked(free_bufs, &free_cnt, free_bps, &bp_cnt);
        bridge_unlock();
        splyra_hwbp_unreg_list(free_bps, bp_cnt);
        splyra_free_detached_ring_bufs(free_bufs, free_cnt);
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
        for (i = 0; i < MAX_SC_RULES; i++) {
            if (g_sc_rules[i].active) {
                int w = snprintf(resp + pos, sizeof(resp) - (size_t)pos, "S%u:%u/%d:nr=%u ",
                                 g_sc_rules[i].rule_id, g_sc_rules[i].uid,
                                 g_sc_rules[i].owner_tgid, g_sc_rules[i].nr);
                if (w > 0 && pos + w < (int)sizeof(resp))
                    pos += w;
            }
        }
        for (i = 0; i < MAX_HW_WATCHES; i++) {
            if (g_hw_watches[i].active) {
                int w = snprintf(resp + pos, sizeof(resp) - (size_t)pos, "HW%u:%u/%d:tid=%d:0x%llx ",
                                 g_hw_watches[i].rule_id, g_hw_watches[i].uid,
                                 g_hw_watches[i].owner_tgid, g_hw_watches[i].target_tid,
                                 (unsigned long long)g_hw_watches[i].addr);
                if (w > 0 && pos + w < (int)sizeof(resp))
                    pos += w;
            }
        }
        bridge_unlock();
        if (pos == 0)
            splyra_copy_str_safe(resp, "(none)", sizeof(resp));
        else
            resp[pos] = '\0';
    } else {
        splyra_copy_str_safe(resp, "usage: status | grant <uid> [hex_token] | revoke <uid> | rules | clear", sizeof(resp));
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

#include "splyra_bridge.h"

/*
 * ARM64 Hardware Breakpoint & Watchpoint Engine via KernelPatch hook on perf_bp_event.
 *
 * Notice how clean this is:
 *  - register_user_hw_breakpoint() is called with triggered = NULL so the kernel uses
 *    its default overflow handler (is_default_overflow_handler(bp) == true).
 *  - Thus arch/arm64/kernel/hw_breakpoint.c automatically handles PSTATE.SS single-stepping
 *    and reinstall_suspended_bps() after each hit without SIGTRAP or infinite re-entry loops!
 *  - Hooking perf_bp_event(struct perf_event *bp, struct pt_regs *regs) gives us live CPU
 *    registers BEFORE execution (for X/W/R/RW), lets us log into the lockless RingBuffer,
 *    and lets us modify regs->regs[0..30] on entry.
 *  - unregister_hw_breakpoint() may sleep and MUST strictly run outside bridge_lock().
 */

#define PERF_TYPE_BREAKPOINT_CONST 5U
#define PERF_ATTR_SIZE_VER5_CONST  112U
#define PERF_FLAG_PINNED           (1ULL << 2)
#define PERF_FLAG_EXCLUDE_KERNEL   (1ULL << 5)
#define PERF_FLAG_EXCLUDE_HV       (1ULL << 6)

struct splyra_perf_event_attr {
    uint32_t type;
    uint32_t size;
    uint64_t config;
    uint64_t sample_period;
    uint64_t sample_type;
    uint64_t read_format;
    uint64_t flags;
    uint32_t wakeup_events;
    uint32_t bp_type;
    uint64_t bp_addr;
    uint64_t bp_len;
    uint64_t branch_sample_type;
    uint64_t sample_regs_user;
    uint32_t sample_stack_user;
    int32_t clockid;
    uint64_t sample_regs_intr;
    uint32_t aux_watermark;
    uint16_t sample_max_stack;
    uint16_t __reserved_2;
    uint8_t _pad[144];
};

static int is_err_ptr(const void *ptr)
{
    uintptr_t u = (uintptr_t)ptr;
    return ptr == NULL || u >= (uintptr_t)(-(uintptr_t)4095);
}

static long err_ptr_val(const void *ptr)
{
    if (!ptr)
        return -ENOMEM;
    return (long)(int64_t)(uintptr_t)ptr;
}

static void init_hwbp_attr(struct splyra_perf_event_attr *attr, const struct splyra_hwbp_req *req)
{
    memset(attr, 0, sizeof(*attr));
    attr->type = PERF_TYPE_BREAKPOINT_CONST;
    attr->size = PERF_ATTR_SIZE_VER5_CONST;
    attr->sample_period = 1ULL;
    attr->flags = PERF_FLAG_PINNED | PERF_FLAG_EXCLUDE_KERNEL | PERF_FLAG_EXCLUDE_HV;
    attr->wakeup_events = 1U;
    attr->bp_type = req->bp_type;
    attr->bp_addr = req->addr;
    attr->bp_len = req->bp_len;
}

void splyra_hwbp_unreg_list(void *bps[], int count)
{
    int i;
    if (!g_unregister_hw_breakpoint)
        return;
    for (i = 0; i < count; i++) {
        if (bps[i])
            g_unregister_hw_breakpoint((struct perf_event *)bps[i]);
    }
}

void splyra_hwbp_detach_uid_locked(
    uid_t uid,
    pid_t match_tgid,
    int all_tgids,
    void *bps[MAX_HW_WATCHES],
    int *cnt_out,
    int *removed_out)
{
    int cnt = (cnt_out) ? *cnt_out : 0;
    int removed = 0;
    int i;

    for (i = 0; i < MAX_HW_WATCHES; i++) {
        if (g_hw_watches[i].active && g_hw_watches[i].uid == uid &&
            (all_tgids || g_hw_watches[i].owner_tgid == match_tgid)) {
            if (bps && g_hw_watches[i].bp && cnt < MAX_HW_WATCHES)
                bps[cnt++] = g_hw_watches[i].bp;
            g_hw_watches[i].active = 0;
            g_hw_watches[i].muted = 0;
            g_hw_watches[i].user_disabled = 0;
            g_hw_watches[i].rule_id = 0;
            g_hw_watches[i].bp = NULL;
            g_hw_watches[i].hits = 0;
            removed++;
        }
    }
    if (cnt_out)
        *cnt_out = cnt;
    if (removed_out)
        *removed_out = removed;
}

void splyra_hwbp_detach_all_locked(void *bps[MAX_HW_WATCHES], int *cnt_out)
{
    int cnt = (cnt_out) ? *cnt_out : 0;
    int i;

    for (i = 0; i < MAX_HW_WATCHES; i++) {
        if (g_hw_watches[i].active) {
            if (bps && g_hw_watches[i].bp && cnt < MAX_HW_WATCHES)
                bps[cnt++] = g_hw_watches[i].bp;
            g_hw_watches[i].active = 0;
            g_hw_watches[i].muted = 0;
            g_hw_watches[i].user_disabled = 0;
            g_hw_watches[i].rule_id = 0;
            g_hw_watches[i].bp = NULL;
            g_hw_watches[i].hits = 0;
        }
    }
    if (cnt_out)
        *cnt_out = cnt;
}

void splyra_hwbp_detach_exit_locked(
    pid_t pid,
    pid_t tgid,
    int is_leader,
    void *bps[MAX_HW_WATCHES],
    int *cnt_out,
    int *removed_out)
{
    int cnt = (cnt_out) ? *cnt_out : 0;
    int removed = 0;
    int i;

    for (i = 0; i < MAX_HW_WATCHES; i++) {
        if (!g_hw_watches[i].active)
            continue;
        if (g_hw_watches[i].target_tid == pid || (is_leader && g_hw_watches[i].owner_tgid == tgid)) {
            if (bps && g_hw_watches[i].bp && cnt < MAX_HW_WATCHES)
                bps[cnt++] = g_hw_watches[i].bp;
            g_hw_watches[i].active = 0;
            g_hw_watches[i].muted = 0;
            g_hw_watches[i].user_disabled = 0;
            g_hw_watches[i].rule_id = 0;
            g_hw_watches[i].bp = NULL;
            g_hw_watches[i].hits = 0;
            removed++;
        }
    }
    if (cnt_out)
        *cnt_out = cnt;
    if (removed_out)
        *removed_out = removed;
}

void splyra_hwbp_sweep_muted(uid_t uid, pid_t tgid)
{
    void *bps[MAX_HW_WATCHES];
    int cnt = 0;
    int i;

    if (__atomic_load_n(&g_active_hw_watches, __ATOMIC_RELAXED) <= 0)
        return;

    bridge_lock();
    for (i = 0; i < MAX_HW_WATCHES; i++) {
        if (g_hw_watches[i].active && g_hw_watches[i].muted &&
            g_hw_watches[i].uid == uid && g_hw_watches[i].owner_tgid == tgid) {
            if (g_hw_watches[i].bp && cnt < MAX_HW_WATCHES)
                bps[cnt++] = g_hw_watches[i].bp;
            g_hw_watches[i].active = 0;
            g_hw_watches[i].muted = 0;
            g_hw_watches[i].user_disabled = 0;
            g_hw_watches[i].rule_id = 0;
            g_hw_watches[i].bp = NULL;
        }
    }
    if (cnt > 0)
        splyra_refresh_counts_locked();
    bridge_unlock();

    splyra_hwbp_unreg_list(bps, cnt);
}

static void *register_for_tid(
    const struct splyra_perf_event_attr *attr,
    pid_t target_tid,
    pid_t cur_pid,
    pid_t cur_tgid,
    long *err_out)
{
    struct pid *p;
    struct task_struct *t;
    struct perf_event *bp;
    pid_t task_tgid;

    if (target_tid == cur_pid) {
        bp = g_register_user_hw_breakpoint((void *)attr, NULL, NULL, current);
        if (is_err_ptr(bp)) {
            if (err_out)
                *err_out = err_ptr_val(bp);
            return NULL;
        }
        return (void *)bp;
    }

    if (!g_find_get_pid || !g_pid_task || !g_put_pid) {
        if (err_out)
            *err_out = -EOPNOTSUPP;
        return NULL;
    }

    p = g_find_get_pid(target_tid);
    if (!p) {
        if (err_out)
            *err_out = -ESRCH;
        return NULL;
    }

    if (g_rcu_read_lock)
        g_rcu_read_lock();
    t = g_pid_task(p, PIDTYPE_PID);
    if (!t) {
        if (g_rcu_read_unlock)
            g_rcu_read_unlock();
        g_put_pid(p);
        if (err_out)
            *err_out = -ESRCH;
        return NULL;
    }
    task_tgid = g_task_pid_nr_ns ? g_task_pid_nr_ns(t, PIDTYPE_TGID, NULL) : 0;
    if (task_tgid != cur_tgid) {
        if (g_rcu_read_unlock)
            g_rcu_read_unlock();
        g_put_pid(p);
        if (err_out)
            *err_out = -EPERM;
        return NULL;
    }
    if (g_rcu_read_unlock)
        g_rcu_read_unlock();

    bp = g_register_user_hw_breakpoint((void *)attr, NULL, NULL, t);
    g_put_pid(p);

    if (is_err_ptr(bp)) {
        if (err_out)
            *err_out = err_ptr_val(bp);
        return NULL;
    }
    return (void *)bp;
}

long splyra_cmd_hwbp_add(uid_t uid, pid_t cur_tgid, uint64_t token, const void __user *in_user)
{
    struct splyra_hwbp_req req;
    struct splyra_perf_event_attr attr;
    pid_t cur_pid;
    pid_t attach_tids[2];
    void *bps[2];
    int slots[2];
    int need_cnt = 1;
    int ring_rc;
    uint32_t new_id = 0;
    int i;

    if (!in_user)
        return -EINVAL;
    if (g_hwbp_hook_mode == 0 || !g_register_user_hw_breakpoint || !g_unregister_hw_breakpoint)
        return -EOPNOTSUPP;

    memset(&req, 0, sizeof(req));
    if (splyra_safe_copy_from_user(&req, in_user, sizeof(req)) != 0)
        return -EFAULT;

    req.addr = splyra_untag_user_addr(req.addr);
    if (req.addr < 0x1000ULL || req.addr >= 0x0001000000000000ULL)
        return -EINVAL;
    if (req.bp_type != SPLYRA_HW_TYPE_R &&
        req.bp_type != SPLYRA_HW_TYPE_W &&
        req.bp_type != SPLYRA_HW_TYPE_RW &&
        req.bp_type != SPLYRA_HW_TYPE_X) {
        return -EINVAL;
    }
    if (req.bp_len != 1 && req.bp_len != 2 && req.bp_len != 4 && req.bp_len != 8)
        return -EINVAL;
    if (req.bp_type == SPLYRA_HW_TYPE_X && req.bp_len != 4)
        return -EINVAL;
    if ((req.addr & (uint64_t)(req.bp_len - 1U)) != 0)
        return -EINVAL;
    if ((req.flags & SPLYRA_HW_FLAG_SET_REG) != 0) {
        uint32_t j;
        if (req.reg_op_cnt == 0 || req.reg_op_cnt > SPLYRA_HW_MAX_REG_OPS)
            return -EINVAL;
        for (j = 0; j < req.reg_op_cnt; j++) {
            int32_t idx = req.reg_ops[j].reg_idx;
            if (idx < 0 || idx > SPLYRA_HW_REG_PC_TO_LR)
                return -EINVAL;
        }
    }
    if (req.tid < 0)
        return -EINVAL;

    if (g_access_process_vm) {
        uint8_t probe[8];
        int got = g_access_process_vm(current, (unsigned long)req.addr, probe, (int)req.bp_len, SPLYRA_FOLL_FORCE);
        if (got != (int)req.bp_len)
            return -EFAULT;
    }

    ring_rc = splyra_ensure_event_ring(uid, cur_tgid, token);
    if (ring_rc != 0)
        return (long)ring_rc;

    cur_pid = splyra_get_current_pid();
    if (cur_pid <= 0)
        return -ESRCH;

    bps[0] = NULL;
    bps[1] = NULL;
    slots[0] = -1;
    slots[1] = -1;

    if (req.tid == 0) {
        attach_tids[0] = cur_pid;
        if (cur_tgid > 0 && cur_tgid != cur_pid && g_find_get_pid && g_pid_task && g_put_pid) {
            attach_tids[1] = cur_tgid;
            need_cnt = 2;
        }
    } else {
        attach_tids[0] = req.tid;
    }

    init_hwbp_attr(&attr, &req);

    for (i = 0; i < need_cnt; i++) {
        long reg_err = -EINVAL;
        bps[i] = register_for_tid(&attr, attach_tids[i], cur_pid, cur_tgid, &reg_err);
        if (!bps[i]) {
            splyra_hwbp_unreg_list(bps, i);
            return reg_err;
        }
    }

    bridge_lock();
    if (!splyra_is_authorized_locked(uid, token)) {
        bridge_unlock();
        splyra_hwbp_unreg_list(bps, need_cnt);
        return -EPERM;
    }

    for (i = 0; i < MAX_HW_WATCHES; i++) {
        if (!g_hw_watches[i].active) {
            if (slots[0] < 0)
                slots[0] = i;
            else if (need_cnt == 2 && slots[1] < 0)
                slots[1] = i;
            if ((need_cnt == 1 && slots[0] >= 0) || (need_cnt == 2 && slots[1] >= 0))
                break;
        }
    }
    if (slots[0] < 0 || (need_cnt == 2 && slots[1] < 0)) {
        bridge_unlock();
        splyra_hwbp_unreg_list(bps, need_cnt);
        return -ENOSPC;
    }

    new_id = g_next_rule_id++;
    if (new_id == 0)
        new_id = g_next_rule_id++;

    for (i = 0; i < need_cnt; i++) {
        struct splyra_hw_watch *w = &g_hw_watches[slots[i]];
        uint32_t j;
        w->active = 1;
        w->muted = 0;
        w->user_disabled = 0;
        w->rule_id = new_id;
        w->uid = uid;
        w->owner_tgid = cur_tgid;
        w->target_tid = attach_tids[i];
        w->addr = req.addr;
        w->bp_type = req.bp_type;
        w->bp_len = req.bp_len;
        w->flags = req.flags;
        w->reg_op_cnt = ((req.flags & SPLYRA_HW_FLAG_SET_REG) != 0) ? req.reg_op_cnt : 0U;
        for (j = 0; j < SPLYRA_HW_MAX_REG_OPS; j++) {
            if (j < w->reg_op_cnt)
                w->reg_ops[j] = req.reg_ops[j];
            else
                memset(&w->reg_ops[j], 0, sizeof(w->reg_ops[j]));
        }
        w->bp = bps[i];
        w->hits = 0;
    }
    splyra_refresh_counts_locked();
    bridge_unlock();

    {
        uint64_t mdscr = 0, bvr0 = 0, bcr0 = 0, wvr0 = 0, wcr0 = 0;
        char dmsg[SPLYRA_DIAG_LINE_LEN];
        asm volatile(
            "mrs %0, mdscr_el1\n\t"
            "mrs %1, dbgbvr0_el1\n\t"
            "mrs %2, dbgbcr0_el1\n\t"
            "mrs %3, dbgwvr0_el1\n\t"
            "mrs %4, dbgwcr0_el1\n\t"
            : "=r"(mdscr), "=r"(bvr0), "=r"(bcr0), "=r"(wvr0), "=r"(wcr0)
        );
        pr_info("[splyra_bridge] hwbp added id=%u mode=%d tid=%d cur=%d tgid=%d addr=0x%llx type=%u len=%u mdscr=0x%llx b0=0x%llx/0x%llx w0=0x%llx/0x%llx\n",
                new_id, g_hwbp_hook_mode, req.tid, cur_pid, cur_tgid,
                (unsigned long long)req.addr, req.bp_type, req.bp_len,
                (unsigned long long)mdscr,
                (unsigned long long)bvr0, (unsigned long long)bcr0,
                (unsigned long long)wvr0, (unsigned long long)wcr0);
        snprintf(dmsg, sizeof(dmsg), "hwbp+ id=%u mode=%d addr=0x%llx m=0x%llx b0=0x%llx/%llx w0=0x%llx/%llx",
                 new_id, g_hwbp_hook_mode, (unsigned long long)req.addr,
                 (unsigned long long)mdscr,
                 (unsigned long long)bvr0, (unsigned long long)bcr0,
                 (unsigned long long)wvr0, (unsigned long long)wcr0);
        splyra_diag_log(dmsg);
    }

    return (long)new_id;
}

long splyra_cmd_hwbp_del(uid_t uid, pid_t cur_tgid, uint32_t target_id)
{
    void *bps[MAX_HW_WATCHES];
    int bp_cnt = 0;
    int removed = 0;
    int i;

    if (target_id == 0)
        return -EINVAL;

    bridge_lock();
    for (i = 0; i < MAX_HW_WATCHES; i++) {
        if (g_hw_watches[i].active && g_hw_watches[i].uid == uid &&
            g_hw_watches[i].owner_tgid == cur_tgid &&
            g_hw_watches[i].rule_id == target_id) {
            if (g_hw_watches[i].bp && bp_cnt < MAX_HW_WATCHES)
                bps[bp_cnt++] = g_hw_watches[i].bp;
            g_hw_watches[i].active = 0;
            g_hw_watches[i].muted = 0;
            g_hw_watches[i].user_disabled = 0;
            g_hw_watches[i].rule_id = 0;
            g_hw_watches[i].bp = NULL;
            g_hw_watches[i].hits = 0;
            removed++;
        }
    }
    if (removed > 0)
        splyra_refresh_counts_locked();
    bridge_unlock();

    splyra_hwbp_unreg_list(bps, bp_cnt);
    return (long)removed;
}

static int handle_hwbp_hit(void *bp, struct splyra_user_pt_regs *regs)
{
    struct splyra_hw_watch *hit = NULL;
    struct splyra_event ev;
    uint64_t orig_pc = 0;
    uint64_t orig_lr = 0;
    uint64_t orig_sp = 0;
    uint64_t log_hits = 0;
    uint64_t log_addr = 0;
    uint32_t log_rid = 0;
    uint32_t log_type = 0;
    int k;
    int len;

    if (__atomic_load_n(&g_active_hw_watches, __ATOMIC_RELAXED) <= 0)
        return 0;
    if (!bp)
        return 0;

    bridge_lock();
    for (k = 0; k < MAX_HW_WATCHES; k++) {
        if (g_hw_watches[k].active && g_hw_watches[k].bp == bp) {
            hit = &g_hw_watches[k];
            break;
        }
    }
    if (!hit) {
        bridge_unlock();
        return 0;
    }
    if (hit->muted || hit->user_disabled) {
        bridge_unlock();
        return 1;
    }

    hit->hits++;
    g_total_hits++;
    log_hits = hit->hits;
    log_addr = hit->addr;
    log_rid = hit->rule_id;
    log_type = hit->bp_type;

    if (regs) {
        orig_pc = regs->pc;
        orig_lr = regs->regs[30];
        orig_sp = regs->sp;
    }

    if (regs && (hit->flags & SPLYRA_HW_FLAG_SET_REG) != 0 && hit->reg_op_cnt > 0) {
        uint32_t cnt = (hit->reg_op_cnt <= SPLYRA_HW_MAX_REG_OPS) ? hit->reg_op_cnt : SPLYRA_HW_MAX_REG_OPS;
        uint32_t j;
        for (j = 0; j < cnt; j++) {
            int32_t ridx = hit->reg_ops[j].reg_idx;
            if (ridx >= 0 && ridx <= 30)
                regs->regs[ridx] = hit->reg_ops[j].val;
            else if (ridx == SPLYRA_HW_REG_SP)
                regs->sp = hit->reg_ops[j].val;
        }
        for (j = 0; j < cnt; j++) {
            int32_t ridx = hit->reg_ops[j].reg_idx;
            if (ridx == SPLYRA_HW_REG_PC)
                regs->pc = hit->reg_ops[j].val;
            else if (ridx == SPLYRA_HW_REG_PC_TO_LR)
                regs->pc = regs->regs[30];
        }
    }

    if ((hit->flags & SPLYRA_HW_FLAG_ONCE) != 0) {
        uint32_t rid = hit->rule_id;
        for (k = 0; k < MAX_HW_WATCHES; k++) {
            if (g_hw_watches[k].active && g_hw_watches[k].rule_id == rid)
                g_hw_watches[k].muted = 1;
        }
    }

    memset(&ev, 0, sizeof(ev));
    ev.seq = ++g_ev_seq;
    ev.ts_ns = splyra_get_ktime_ns();
    ev.rule_id = hit->rule_id;
    ev.kind = 3U;
    ev.nr = hit->bp_type;
    ev.uid = hit->uid;
    ev.tgid = hit->owner_tgid;
    ev.tid = splyra_get_current_pid();
    if (regs) {
        for (k = 0; k < 6; k++)
            ev.args[k] = regs->regs[k];
        ev.ret = (int64_t)orig_pc;
        ev.pc = orig_pc;
        ev.lr = orig_lr;
        ev.sp = orig_sp;
        len = snprintf(ev.str, sizeof(ev.str), "addr=%llx lr=%llx sp=%llx hits=%llu",
                       (unsigned long long)hit->addr,
                       (unsigned long long)orig_lr,
                       (unsigned long long)orig_sp,
                       (unsigned long long)hit->hits);
    } else {
        len = snprintf(ev.str, sizeof(ev.str), "addr=%llx lr=0 sp=0 hits=%llu",
                       (unsigned long long)hit->addr,
                       (unsigned long long)hit->hits);
    }
    if (len < 0)
        ev.str[0] = '\0';
    else
        ev.str[sizeof(ev.str) - 1] = '\0';

    ev.str_arg_idx = (int32_t)hit->bp_len;
    ev.flags = SPLYRA_EV_FLAG_HAS_RET | (hit->muted ? SPLYRA_EV_FLAG_SKIPPED : 0U);
    splyra_push_event_locked(hit->uid, hit->owner_tgid, &ev);
    bridge_unlock();

    if (log_hits <= 3) {
        char dmsg[SPLYRA_DIAG_LINE_LEN];
        pr_info("[splyra_bridge] hwbp hit id=%u type=%u hits=%llu addr=0x%llx pc=0x%llx mode=%d\n",
                log_rid, log_type, (unsigned long long)log_hits,
                (unsigned long long)log_addr,
                (unsigned long long)orig_pc,
                g_hwbp_hook_mode);
        snprintf(dmsg, sizeof(dmsg), "hwbp! id=%u hits=%llu pc=0x%llx",
                 log_rid, (unsigned long long)log_hits, (unsigned long long)orig_pc);
        splyra_diag_log(dmsg);
    }
    return 1;
}

void splyra_before_perf_overflow(hook_fargs3_t *args, void *udata)
{
    (void)udata;
    if (handle_hwbp_hit((void *)args->arg0, (struct splyra_user_pt_regs *)args->arg2))
        args->skip_origin = 1;
}

void splyra_before_perf_bp_event(hook_fargs2_t *args, void *udata)
{
    (void)udata;
    if (handle_hwbp_hit((void *)args->arg0, (struct splyra_user_pt_regs *)args->arg1))
        args->skip_origin = 1;
}

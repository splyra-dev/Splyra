#include "splyra_bridge.h"

#define SPLYRA_FOLL_WRITE 0x01U
#define SPLYRA_FOLL_FORCE 0x10U

static inline void splyra_flush_icache_all(void)
{
    asm volatile("dsb ish" : : : "memory");
    asm volatile("ic ialluis" : : : "memory");
    asm volatile("dsb ish" : : : "memory");
    asm volatile("isb" : : : "memory");
}

static int valid_user_range(uint64_t addr, uint64_t len)
{
    if (len == 0 || len > SPLYRA_MEM_MAX_LEN)
        return 0;
    if (addr < 0x1000ULL || addr >= 0x0001000000000000ULL)
        return 0;
    if (addr + len < addr || addr + len > 0x0001000000000000ULL)
        return 0;
    return 1;
}

static int target_task_uid_matches(struct task_struct *task, uid_t expected_uid)
{
    const void *cred_ptr;
    uint32_t target_uid;
    int16_t cred_off = task_struct_offset.real_cred_offset;

    if (cred_off < 0)
        cred_off = task_struct_offset.cred_offset;
    if (!task || cred_off < 0 || cred_offset.uid_offset < 0)
        return -EOPNOTSUPP;

    cred_ptr = *(const void *const *)((uintptr_t)task + (uintptr_t)cred_off);
    if (!cred_ptr)
        return -EPERM;

    target_uid = *(const uint32_t *)((uintptr_t)cred_ptr + (uintptr_t)cred_offset.uid_offset);
    return ((uid_t)target_uid == expected_uid) ? 0 : -EPERM;
}

static long do_vm_xfer(
    uid_t caller_uid,
    pid_t cur_tgid,
    int32_t target_pid,
    uint64_t addr,
    void *kbuf,
    int len,
    unsigned int gup_flags,
    int *used_vm_err)
{
    int done;

    if (used_vm_err)
        *used_vm_err = 0;

    if (target_pid <= 0 || target_pid == cur_tgid) {
        if (!g_access_process_vm) {
            if (used_vm_err)
                *used_vm_err = -EOPNOTSUPP;
            return -EOPNOTSUPP;
        }
        done = g_access_process_vm(current, (unsigned long)addr, kbuf, len, gup_flags);
        return (long)done;
    }

    if (!g_find_get_pid || !g_pid_task || !g_put_pid ||
        !g_get_task_mm || !g_mmput || !g_access_remote_vm) {
        if (used_vm_err)
            *used_vm_err = -EOPNOTSUPP;
        return -EOPNOTSUPP;
    }

    {
        struct pid *p = g_find_get_pid(target_pid);
        struct task_struct *t;
        struct mm_struct *mm = NULL;
        int uid_ok = 0;

        if (!p)
            return -ESRCH;

        if (g_rcu_read_lock)
            g_rcu_read_lock();
        t = g_pid_task(p, PIDTYPE_PID);
        if (!t) {
            if (g_rcu_read_unlock)
                g_rcu_read_unlock();
            g_put_pid(p);
            return -ESRCH;
        }
        if (caller_uid != 0)
            uid_ok = target_task_uid_matches(t, caller_uid);
        if (uid_ok == 0)
            mm = g_get_task_mm(t);
        if (g_rcu_read_unlock)
            g_rcu_read_unlock();
        g_put_pid(p);

        if (uid_ok != 0)
            return (long)uid_ok;
        if (!mm)
            return -EINVAL;

        done = g_access_remote_vm(mm, (unsigned long)addr, kbuf, len, gup_flags);
        g_mmput(mm);
        return (long)done;
    }
}

long splyra_cmd_mem_read(uid_t uid, pid_t cur_tgid, const void __user *in_user)
{
    struct splyra_mem_req req;
    uint64_t uaddr;
    uint64_t ubuf;
    void *kbuf;
    long done;
    int vm_err = 0;

    if (!in_user)
        return -EINVAL;
    if (!g_vmalloc || !g_vfree)
        return -EOPNOTSUPP;

    memset(&req, 0, sizeof(req));
    if (splyra_safe_copy_from_user(&req, in_user, sizeof(req)) != 0)
        return -EFAULT;
    uaddr = splyra_untag_user_addr(req.addr);
    ubuf = splyra_untag_user_addr(req.buf);
    if (!valid_user_range(uaddr, req.len) || !valid_user_range(ubuf, req.len))
        return -EINVAL;

    kbuf = g_vmalloc((unsigned long)req.len);
    if (!kbuf)
        return -ENOMEM;
    memset(kbuf, 0, (size_t)req.len);

    done = do_vm_xfer(uid, cur_tgid, req.pid, uaddr, kbuf, (int)req.len, SPLYRA_FOLL_FORCE, &vm_err);
    if (done <= 0) {
        g_vfree(kbuf);
        return (done < 0) ? done : -EFAULT;
    }

    if (splyra_safe_copy_to_user((void __user *)(uintptr_t)req.buf, kbuf, (size_t)done) != 0) {
        g_vfree(kbuf);
        return -EFAULT;
    }

    bridge_lock();
    g_total_hits++;
    bridge_unlock();

    g_vfree(kbuf);
    return done;
}

long splyra_cmd_mem_write(uid_t uid, pid_t cur_tgid, const void __user *in_user)
{
    struct splyra_mem_req req;
    uint64_t uaddr;
    uint64_t ubuf;
    void *kbuf;
    unsigned int gup_flags;
    long done;
    int vm_err = 0;

    if (!in_user)
        return -EINVAL;
    if (!g_vmalloc || !g_vfree)
        return -EOPNOTSUPP;

    memset(&req, 0, sizeof(req));
    if (splyra_safe_copy_from_user(&req, in_user, sizeof(req)) != 0)
        return -EFAULT;
    uaddr = splyra_untag_user_addr(req.addr);
    ubuf = splyra_untag_user_addr(req.buf);
    if (!valid_user_range(uaddr, req.len) || !valid_user_range(ubuf, req.len))
        return -EINVAL;

    kbuf = g_vmalloc((unsigned long)req.len);
    if (!kbuf)
        return -ENOMEM;
    if (splyra_safe_copy_from_user(kbuf, (const void __user *)(uintptr_t)req.buf, (size_t)req.len) != 0) {
        g_vfree(kbuf);
        return -EFAULT;
    }

    gup_flags = SPLYRA_FOLL_WRITE;
    if ((req.flags & SPLYRA_MEM_FLAG_FORCE) != 0)
        gup_flags |= SPLYRA_FOLL_FORCE;

    done = do_vm_xfer(uid, cur_tgid, req.pid, uaddr, kbuf, (int)req.len, gup_flags, &vm_err);
    if (done <= 0) {
        g_vfree(kbuf);
        return (done < 0) ? done : -EFAULT;
    }

    splyra_flush_icache_all();

    bridge_lock();
    g_total_hits++;
    bridge_unlock();

    g_vfree(kbuf);
    return done;
}

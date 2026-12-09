#ifndef SPLYRA_BRIDGE_H
#define SPLYRA_BRIDGE_H

#include <asm/current.h>
#include <common.h>
#include <compiler.h>
#include <hook.h>
#include <kallsyms.h>
#include <kpmodule.h>
#include <kputils.h>
#include <linux/cred.h>
#include <linux/kernel.h>
#include <linux/pid.h>
#include <linux/printk.h>
#include <linux/string.h>
#include <linux/uaccess.h>
#include <syscall.h>

#ifndef _LINUX_SCHED_H
struct task_struct_offset {
    int16_t pid_offset;
    int16_t tgid_offset;
    int16_t thread_pid_offset;
    int16_t ptracer_cred_offset;
    int16_t real_cred_offset;
    int16_t cred_offset;
    int16_t comm_offset;
    int16_t fs_offset;
    int16_t files_offset;
    int16_t loginuid_offset;
    int16_t sessionid_offset;
    int16_t seccomp_offset;
    int16_t security_offset;
    int16_t stack_offset;
    int16_t tasks_offset;
    int16_t mm_offset;
    int16_t active_mm_offset;
};
extern struct task_struct_offset task_struct_offset;
#endif

#ifndef __NR_inotify_add_watch
#define __NR_inotify_add_watch 27
#endif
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
#ifndef __NR_rt_sigreturn
#define __NR_rt_sigreturn 139
#endif
#ifndef __NR_uname
#define __NR_uname 160
#endif
#ifndef __NR_execve
#define __NR_execve 221
#endif
#ifndef __NR_statx
#define __NR_statx 291
#endif
#ifndef __NR_openat2
#define __NR_openat2 437
#endif
#ifndef __NR_faccessat2
#define __NR_faccessat2 439
#endif

#define SPLYRA_KPM_VER "0.7.1"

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
#define SPLYRA_CMD_SC_RULE_ADD     12UL
#define SPLYRA_CMD_SC_RULE_DEL     13UL
#define SPLYRA_CMD_POLL_EVENTS     14UL
#define SPLYRA_CMD_RING_STATS      15UL
#define SPLYRA_CMD_MEM_READ        16UL
#define SPLYRA_CMD_MEM_WRITE       17UL
#define SPLYRA_CMD_HWBP_ADD        18UL
#define SPLYRA_CMD_HWBP_DEL        19UL
#define SPLYRA_CMD_RULE_SET_ENABLED 20UL
#define SPLYRA_CMD_DIAG            21UL
#define SPLYRA_CMD_FD_HIDE_ADD     22UL
#define SPLYRA_CMD_FD_HIDE_DEL     23UL
#define SPLYRA_CMD_UNAME_SET       24UL
#define SPLYRA_CMD_UNAME_CLEAR     25UL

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
#define MAX_FD_HIDE_RULES 32
#define MAX_UNAME_RULES   16
#define MAX_PATTERN_LEN   64
#define MAX_REDIRECT_TO   192
#define MAX_FILTER_BUF    (256UL * 1024UL)

#define SPLYRA_SC_FLAG_TRACE       (1U << 0)
#define SPLYRA_SC_FLAG_SKIP        (1U << 1)
#define SPLYRA_SC_FLAG_SET_RET     (1U << 2)
#define SPLYRA_SC_FLAG_PERSIST_UID (1U << 3)
#define SPLYRA_SC_FLAG_MATCH_STR   (1U << 4)
#define SPLYRA_SC_FLAG_MATCH_ARG   (1U << 5)

#define SPLYRA_EV_FLAG_SKIPPED     (1U << 0)
#define SPLYRA_EV_FLAG_HAS_RET     (1U << 1)
#define SPLYRA_EV_STR_LEN          256
#define SPLYRA_RING_CAP            512
#define MAX_SC_RULES               64
#define MAX_EVENT_RINGS            8
#define MAX_DYN_SYSCALL_NR         450
#define MAX_POLL_BATCH             64

#define SPLYRA_MEM_MAX_LEN         (256UL * 1024UL)
#define SPLYRA_MEM_FLAG_FORCE      (1U << 0)
#define SPLYRA_FOLL_WRITE          0x01U
#define SPLYRA_FOLL_FORCE          0x10U

#define SPLYRA_HW_TYPE_R           1U
#define SPLYRA_HW_TYPE_W           2U
#define SPLYRA_HW_TYPE_RW          3U
#define SPLYRA_HW_TYPE_X           4U
#define SPLYRA_HW_FLAG_ONCE        (1U << 0)
#define SPLYRA_HW_FLAG_SET_REG     (1U << 1)
#define SPLYRA_HW_MAX_REG_OPS      4
#define SPLYRA_HW_REG_SP           31
#define SPLYRA_HW_REG_PC           32
#define SPLYRA_HW_REG_PC_TO_LR     33 /* regs->pc = regs->regs[30] */
#define MAX_HW_WATCHES             16

#define FD_KIND_NONE         0
#define FD_KIND_MAPS         1
#define FD_KIND_STATUS       2
#define FD_KIND_HIDDEN_FD    3
#define FD_KIND_REDIRECTED   4
#define FD_KIND_PROC_FD_DIR  5

#define SPLYRA_UNAME_FIELD_LEN 65
#define SPLYRA_UNAME_F_SYSNAME  (1U << 0)
#define SPLYRA_UNAME_F_NODENAME (1U << 1)
#define SPLYRA_UNAME_F_RELEASE  (1U << 2)
#define SPLYRA_UNAME_F_VERSION  (1U << 3)
#define SPLYRA_UNAME_F_MACHINE  (1U << 4)

#define SPLYRA_DIAG_LOG_CAP    32
#define SPLYRA_DIAG_LINE_LEN   96
#define SPLYRA_DIAG_TEXT_MAX   2048
#define SPLYRA_DIAG_FLAG_EXIT_HOOK   (1U << 0)
#define SPLYRA_DIAG_FLAG_BUF_OPS     (1U << 1)
#define SPLYRA_DIAG_FLAG_MEM_OPS     (1U << 2)
#define SPLYRA_DIAG_FLAG_HWBP_OPS    (1U << 3)
#define SPLYRA_DIAG_FLAG_OPENAT2     (1U << 4)
#define SPLYRA_DIAG_FLAG_FACCESSAT2  (1U << 5)
#define SPLYRA_DIAG_FLAG_STATX       (1U << 6)
#define SPLYRA_DIAG_FLAG_INOTIFY     (1U << 7)
#define SPLYRA_DIAG_FLAG_UNAME       (1U << 8)

#define PTRACE_TRACEME    0UL
#define PTRACE_ATTACH     16UL
#define PTRACE_SEIZE      0x4206UL

/*
 * Partitioning of hook_local_t (args->local.data0 .. data7):
 *   - data0 .. data3: exclusively owned by kpm_fs.c (openat/openat2/getdents64/read/pread64)
 *   - data4 .. data7: exclusively owned by kpm_syscall.c (generic syscall engine)
 * Neither module may read or overwrite the other's local slots when both hook the same nr.
 */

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
    char orig_path[MAX_REDIRECT_TO];
};

struct splyra_fd_hide_rule {
    int active;
    uid_t uid;
    pid_t owner_tgid;
    char pattern[MAX_PATTERN_LEN];
    uint64_t hits;
};

struct splyra_uname_req {
    uint32_t mask;
    uint32_t _pad;
    char sysname[SPLYRA_UNAME_FIELD_LEN];
    char nodename[SPLYRA_UNAME_FIELD_LEN];
    char release[SPLYRA_UNAME_FIELD_LEN];
    char version[SPLYRA_UNAME_FIELD_LEN];
    char machine[SPLYRA_UNAME_FIELD_LEN];
    char _pad2[3];
};

struct splyra_uname_rule {
    int active;
    uid_t uid;
    pid_t owner_tgid;
    uint32_t mask;
    char sysname[SPLYRA_UNAME_FIELD_LEN];
    char nodename[SPLYRA_UNAME_FIELD_LEN];
    char release[SPLYRA_UNAME_FIELD_LEN];
    char version[SPLYRA_UNAME_FIELD_LEN];
    char machine[SPLYRA_UNAME_FIELD_LEN];
    uint64_t hits;
};

struct splyra_diag_info {
    char version[16];
    uint32_t kpver;
    uint32_t flags;
    int32_t hwbp_mode;
    uint32_t brp_slots;
    uint32_t wrp_slots;
    uint32_t ring_cap;
    uint64_t mdscr_el1;
    uint64_t total_hits;
    uint32_t sessions;
    uint32_t active_rules;
    uint32_t log_count;
    uint32_t log_seq;
    char logs[SPLYRA_DIAG_TEXT_MAX];
};

struct splyra_sc_rule_req {
    uint32_t nr;
    uint32_t flags;
    int32_t str_arg_idx;
    int32_t match_arg_idx;
    uint64_t match_arg_val;
    int64_t ret_val;
    char match_str[MAX_PATTERN_LEN];
};

struct splyra_sc_rule {
    int active;
    int muted;
    uint32_t rule_id;
    uid_t uid;
    pid_t owner_tgid;
    uint32_t nr;
    uint32_t flags;
    int32_t str_arg_idx;
    int32_t match_arg_idx;
    uint64_t match_arg_val;
    int64_t ret_val;
    char match_str[MAX_PATTERN_LEN];
    uint64_t hits;
};

struct splyra_user_pt_regs {
    uint64_t regs[31];
    uint64_t sp;
    uint64_t pc;
    uint64_t pstate;
};

struct splyra_event {
    uint64_t seq;
    uint64_t ts_ns;
    uint32_t rule_id;
    uint32_t kind; /* 1 = trace, 2 = hook, 3 = hwbp */
    uint32_t nr;
    uint32_t uid;
    int32_t tgid;
    int32_t tid;
    uint64_t args[6];
    int64_t ret;
    uint64_t pc;
    uint64_t lr;
    uint64_t sp;
    int32_t str_arg_idx;
    uint32_t flags;
    char str[SPLYRA_EV_STR_LEN];
};

struct splyra_ring_stats {
    uint64_t dropped;
    uint32_t pending;
    uint32_t capacity;
};

struct splyra_event_ring {
    int active;
    uid_t uid;
    pid_t owner_tgid;
    uint32_t head;
    uint32_t tail;
    uint64_t dropped;
    struct splyra_event *buf;
};

struct splyra_mem_req {
    int32_t pid;
    uint32_t flags;
    uint64_t addr;
    uint64_t buf;
    uint64_t len;
};

struct splyra_hw_reg_op {
    int32_t reg_idx;
    uint32_t _pad;
    uint64_t val;
};

struct splyra_hwbp_req {
    uint64_t addr;
    uint32_t bp_type;
    uint32_t bp_len;
    int32_t tid;
    uint32_t flags;
    uint32_t reg_op_cnt;
    uint32_t _pad;
    struct splyra_hw_reg_op reg_ops[SPLYRA_HW_MAX_REG_OPS];
};

struct splyra_hw_watch {
    int active;
    int muted;
    int user_disabled;
    uint32_t rule_id;
    uid_t uid;
    pid_t owner_tgid;
    pid_t target_tid;
    uint64_t addr;
    uint32_t bp_type;
    uint32_t bp_len;
    uint32_t flags;
    uint32_t reg_op_cnt;
    struct splyra_hw_reg_op reg_ops[SPLYRA_HW_MAX_REG_OPS];
    void *bp;
    uint64_t hits;
};

struct mm_struct;
struct perf_event;

typedef pid_t (*task_pid_nr_ns_fn)(struct task_struct *task, enum pid_type type, struct pid_namespace *ns);
typedef unsigned long (*arch_copy_from_user_fn)(void *to, const void __user *from, unsigned long n);
typedef unsigned long (*arch_copy_to_user_fn)(void __user *to, const void *from, unsigned long n);
typedef void *(*vmalloc_fn)(unsigned long size);
typedef void (*vfree_fn)(const void *addr);
typedef uint64_t (*ktime_get_ns_fn)(void);
typedef int (*access_process_vm_fn)(struct task_struct *tsk, unsigned long addr, void *buf, int len, unsigned int gup_flags);
typedef int (*access_remote_vm_fn)(struct mm_struct *mm, unsigned long addr, void *buf, int len, unsigned int gup_flags);
typedef struct mm_struct *(*get_task_mm_fn)(struct task_struct *task);
typedef void (*mmput_fn)(struct mm_struct *mm);
typedef struct pid *(*find_get_pid_fn)(int nr);
typedef struct task_struct *(*pid_task_fn)(struct pid *pid, enum pid_type type);
typedef void (*put_pid_fn)(struct pid *pid);
typedef void (*rcu_lock_fn)(void);
typedef struct perf_event *(*register_user_hw_breakpoint_fn)(void *attr, void *triggered, void *context, struct task_struct *tsk);
typedef void (*unregister_hw_breakpoint_fn)(struct perf_event *bp);

/* Shared state defined in kpm_core.c */
extern volatile int g_lock;
extern volatile int g_active_rules;
extern volatile int g_active_redirects;
extern volatile int g_active_maps_rules;
extern volatile int g_active_policies;
extern volatile int g_active_tracked_fds;
extern volatile int g_active_sc_rules;
extern volatile int g_active_hw_watches;
extern volatile int g_active_fd_hide_rules;
extern volatile int g_active_uname_rules;
extern volatile int g_dyn_hooked[MAX_DYN_SYSCALL_NR];

extern struct splyra_session g_sessions[MAX_SESSIONS];
extern struct splyra_rule g_rules[MAX_RULES];
extern struct splyra_redirect g_redirects[MAX_REDIRECTS];
extern struct splyra_maps_rule g_maps_rules[MAX_MAPS_RULES];
extern struct splyra_policy g_policies[MAX_POLICIES];
extern struct splyra_tracked_fd g_tracked_fds[MAX_TRACKED_FDS];
extern struct splyra_fd_hide_rule g_fd_hide_rules[MAX_FD_HIDE_RULES];
extern struct splyra_uname_rule g_uname_rules[MAX_UNAME_RULES];
extern struct splyra_sc_rule g_sc_rules[MAX_SC_RULES];
extern struct splyra_event_ring g_event_rings[MAX_EVENT_RINGS];
extern struct splyra_hw_watch g_hw_watches[MAX_HW_WATCHES];
extern char g_diag_lines[SPLYRA_DIAG_LOG_CAP][SPLYRA_DIAG_LINE_LEN];
extern uint32_t g_diag_head;
extern uint64_t g_total_hits;
extern uint64_t g_fd_seq;
extern uint64_t g_ev_seq;
extern uint32_t g_next_rule_id;

extern task_pid_nr_ns_fn g_task_pid_nr_ns;
extern arch_copy_from_user_fn g_arch_copy_from_user;
extern arch_copy_to_user_fn g_arch_copy_to_user;
extern vmalloc_fn g_vmalloc;
extern vfree_fn g_vfree;
extern ktime_get_ns_fn g_ktime_ns;
extern access_process_vm_fn g_access_process_vm;
extern access_remote_vm_fn g_access_remote_vm;
extern get_task_mm_fn g_get_task_mm;
extern mmput_fn g_mmput;
extern find_get_pid_fn g_find_get_pid;
extern pid_task_fn g_pid_task;
extern put_pid_fn g_put_pid;
extern rcu_lock_fn g_rcu_read_lock;
extern rcu_lock_fn g_rcu_read_unlock;
extern register_user_hw_breakpoint_fn g_register_user_hw_breakpoint;
extern unregister_hw_breakpoint_fn g_unregister_hw_breakpoint;

static inline uint64_t splyra_untag_user_addr(uint64_t addr)
{
    /* Reject kernel VAs (bit 55 set on ARM64 TTBR1); strip TBI/MTE top byte */
    if ((addr & (1ULL << 55)) != 0)
        return 0;
    return addr & 0x00FFFFFFFFFFFFFFULL;
}

extern void *g_do_exit_addr;
extern void *g_hwbp_hook_addr;
extern int g_exit_hook_installed;
extern int g_hwbp_hook_mode; /* 0=none, 1=perf_event_output_forward, 2=perf_event_output, 3=perf_bp_event */
extern int g_hooked_openat2;
extern int g_hooked_faccessat2;
extern int g_hooked_statx;
extern int g_hooked_inotify_add_watch;
extern int g_hooked_uname;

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

/* kpm_core.c */
pid_t splyra_get_current_tgid(void);
pid_t splyra_get_current_pid(void);
int splyra_valid_user_stack_ptr(const void *p);
int splyra_safe_copy_from_user(void *dst, const void __user *src, size_t n);
int splyra_safe_copy_to_user(void __user *dst, const void *src, size_t n);
void splyra_copy_str_safe(char *dst, const char *src, size_t cap);
int splyra_parse_u64_hex_str(const char *s, uint64_t *out);
int splyra_parse_u32_dec_str(const char *s, uid_t *out, const char **rest);
uint64_t splyra_generate_nonzero_token(void);
void splyra_refresh_counts_locked(void);
uint64_t splyra_get_ktime_ns(void);
void splyra_free_detached_ring_bufs(struct splyra_event *bufs[], int count);
int splyra_ensure_event_ring(uid_t uid, pid_t owner_tgid, uint64_t token);
void splyra_push_event_locked(uid_t uid, pid_t tgid, const struct splyra_event *ev);
int splyra_is_authorized_locked(uid_t uid, uint64_t token);
int splyra_upsert_session_locked(uid_t uid, uint64_t token);
void splyra_clear_uid_rules_locked(
    uid_t uid,
    pid_t match_tgid,
    int all_tgids,
    int *removed_out,
    struct splyra_event *free_bufs[MAX_EVENT_RINGS],
    int *free_cnt_out,
    void *free_bps[MAX_HW_WATCHES],
    int *bp_cnt_out);
int splyra_revoke_uid_locked(
    uid_t uid,
    int *revoked_sess_out,
    int *removed_rules_out,
    struct splyra_event *free_bufs[MAX_EVENT_RINGS],
    int *free_cnt_out,
    void *free_bps[MAX_HW_WATCHES],
    int *bp_cnt_out);
void splyra_clear_all_state_locked(
    struct splyra_event *free_bufs[MAX_EVENT_RINGS],
    int *free_cnt_out,
    void *free_bps[MAX_HW_WATCHES],
    int *bp_cnt_out);
int splyra_uid_has_hide_rules_locked(uid_t uid, pid_t tgid);
int splyra_uid_has_redirects_locked(uid_t uid, pid_t tgid);
int splyra_uid_has_maps_rules_locked(uid_t uid, pid_t tgid);
int splyra_uid_has_fd_hide_rules_locked(uid_t uid, pid_t tgid);
uint32_t splyra_get_effective_policy_locked(uid_t uid, pid_t tgid);
void splyra_record_policy_hit_locked(uid_t uid, pid_t tgid, uint32_t bit);
void splyra_diag_log_locked(const char *msg);
void splyra_diag_log(const char *msg);

/* kpm_fs.c */
void splyra_before_openat(hook_fargs4_t *args, void *udata);
void splyra_after_openat(hook_fargs4_t *args, void *udata);
void splyra_before_openat2(hook_fargs4_t *args, void *udata);
void splyra_after_openat2(hook_fargs4_t *args, void *udata);
void splyra_before_faccessat(hook_fargs4_t *args, void *udata);
void splyra_before_faccessat2(hook_fargs4_t *args, void *udata);
void splyra_before_newfstatat(hook_fargs4_t *args, void *udata);
void splyra_before_statx(hook_fargs5_t *args, void *udata);
void splyra_before_inotify_add_watch(hook_fargs3_t *args, void *udata);
void splyra_before_readlinkat(hook_fargs4_t *args, void *udata);
void splyra_after_readlinkat(hook_fargs4_t *args, void *udata);
void splyra_before_uname(hook_fargs1_t *args, void *udata);
void splyra_after_uname(hook_fargs1_t *args, void *udata);
void splyra_before_getdents64(hook_fargs3_t *args, void *udata);
void splyra_after_getdents64(hook_fargs3_t *args, void *udata);
void splyra_before_close(hook_fargs1_t *args, void *udata);
void splyra_before_read(hook_fargs3_t *args, void *udata);
void splyra_after_read(hook_fargs3_t *args, void *udata);
void splyra_before_pread64(hook_fargs4_t *args, void *udata);
void splyra_after_pread64(hook_fargs4_t *args, void *udata);

/* kpm_antidebug.c */
void splyra_before_ptrace(hook_fargs4_t *args, void *udata);
void splyra_before_kill(hook_fargs2_t *args, void *udata);
void splyra_before_tkill(hook_fargs2_t *args, void *udata);
void splyra_before_tgkill(hook_fargs3_t *args, void *udata);
void splyra_before_exit_group(hook_fargs1_t *args, void *udata);
void splyra_before_do_exit(hook_fargs1_t *args, void *udata);

/* kpm_syscall.c */
int splyra_ensure_dyn_syscall_hooked(uint32_t nr);
void splyra_before_generic_syscall(hook_fargs6_t *args, void *udata);
void splyra_after_generic_syscall(hook_fargs6_t *args, void *udata);

/* kpm_mem.c */
long splyra_cmd_mem_read(uid_t uid, pid_t cur_tgid, const void __user *in_user);
long splyra_cmd_mem_write(uid_t uid, pid_t cur_tgid, const void __user *in_user);

/* kpm_hwbp.c */
long splyra_cmd_hwbp_add(uid_t uid, pid_t cur_tgid, uint64_t token, const void __user *in_user);
long splyra_cmd_hwbp_del(uid_t uid, pid_t cur_tgid, uint32_t target_id);
void splyra_before_perf_overflow(hook_fargs3_t *args, void *udata);
void splyra_before_perf_bp_event(hook_fargs2_t *args, void *udata);
void splyra_hwbp_unreg_list(void *bps[], int count);
void splyra_hwbp_detach_uid_locked(
    uid_t uid,
    pid_t match_tgid,
    int all_tgids,
    void *bps[MAX_HW_WATCHES],
    int *cnt_out,
    int *removed_out);
void splyra_hwbp_detach_all_locked(void *bps[MAX_HW_WATCHES], int *cnt_out);
void splyra_hwbp_detach_exit_locked(
    pid_t pid,
    pid_t tgid,
    int is_leader,
    void *bps[MAX_HW_WATCHES],
    int *cnt_out,
    int *removed_out);
void splyra_hwbp_sweep_muted(uid_t uid, pid_t tgid);

/* kpm_ctrl.c */
void splyra_before_prctl(hook_fargs5_t *args, void *udata);
long splyra_ctl0(const char *args, char *__user out_msg, int outlen);

#endif /* SPLYRA_BRIDGE_H */

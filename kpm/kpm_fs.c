#include "splyra_bridge.h"

/*
 * All hooks in kpm_fs.c strictly use args->local.data0 .. args->local.data3.
 * args->local.data4 .. args->local.data7 belong to kpm_syscall.c.
 */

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

    if (strcmp(p, "maps") == 0 || strcmp(p, "smaps") == 0 ||
        strcmp(p, "mountinfo") == 0 || strcmp(p, "mounts") == 0)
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
    splyra_refresh_counts_locked();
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
        splyra_refresh_counts_locked();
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

static void handle_path_syscall(void *fargs, const char *tag, int is_open)
{
    hook_fargs0_t *args = (hook_fargs0_t *)fargs;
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
    tgid = splyra_get_current_tgid();

    bridge_lock();
    has_hide = splyra_uid_has_hide_rules_locked(uid, tgid);
    has_redir = splyra_uid_has_redirects_locked(uid, tgid);
    has_maps = is_open ? splyra_uid_has_maps_rules_locked(uid, tgid) : 0;
    pol = is_open ? splyra_get_effective_policy_locked(uid, tgid) : 0;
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
                splyra_copy_str_safe(redir_to, g_redirects[i].to, sizeof(redir_to));
                matched = 1;
                break;
            }
        }
        bridge_unlock();

        if (matched && redir_to[0] != '\0') {
            int rlen = (int)strlen(redir_to) + 1;
            void *__user user_dst = copy_to_user_stack(redir_to, rlen);
            if (splyra_valid_user_stack_ptr(user_dst)) {
                set_syscall_argn(args, 1, (uint64_t)user_dst);
                pr_info("[splyra_bridge] %s redirect uid=%u %s -> %s\n", tag, uid, path, redir_to);
                splyra_copy_str_safe(path, redir_to, sizeof(path));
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

void splyra_before_openat(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    handle_path_syscall(args, "openat", 1);
}

void splyra_after_openat(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    after_open_common(args);
}

void splyra_before_openat2(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    handle_path_syscall(args, "openat2", 1);
}

void splyra_after_openat2(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    after_open_common(args);
}

void splyra_before_faccessat(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    handle_path_syscall(args, "faccessat", 0);
}

void splyra_before_faccessat2(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    handle_path_syscall(args, "faccessat2", 0);
}

void splyra_before_newfstatat(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    handle_path_syscall(args, "newfstatat", 0);
}

void splyra_before_statx(hook_fargs5_t *args, void *udata)
{
    (void)udata;
    handle_path_syscall(args, "statx", 0);
}

void splyra_before_inotify_add_watch(hook_fargs3_t *args, void *udata)
{
    (void)udata;
    handle_path_syscall(args, "inotify_add_watch", 0);
}

void splyra_before_readlinkat(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    handle_path_syscall(args, "readlinkat", 0);
}

void splyra_before_getdents64(hook_fargs3_t *args, void *udata)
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
    tgid = splyra_get_current_tgid();
    bridge_lock();
    has_hide = splyra_uid_has_hide_rules_locked(uid, tgid);
    bridge_unlock();
    if (!has_hide)
        return;

    args->local.data0 = (uint64_t)dirp;
    args->local.data1 = (uint64_t)uid;
    args->local.data2 = (uint64_t)tgid;
    args->local.data3 = 1;
}

void splyra_after_getdents64(hook_fargs3_t *args, void *udata)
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

    if (splyra_safe_copy_from_user(kbuf, dirp, (size_t)total) != 0) {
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
        if (out_pos == 0 || splyra_safe_copy_to_user(dirp, kbuf, out_pos) == 0) {
            args->ret = (uint64_t)out_pos;
        }
    }

    g_vfree(kbuf);
}

void splyra_before_close(hook_fargs1_t *args, void *udata)
{
    int fd;
    (void)udata;
    if (__atomic_load_n(&g_active_tracked_fds, __ATOMIC_RELAXED) <= 0)
        return;
    fd = (int)syscall_argn(args, 0);
    untrack_fd(splyra_get_current_tgid(), fd);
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
    tgid = splyra_get_current_tgid();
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
                splyra_record_policy_hit_locked(uid, tgid, SPLYRA_POLICY_HIDE_TRACER_PID);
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

    if (splyra_safe_copy_from_user(kbuf, ubuf, (size_t)orig_len) != 0) {
        g_vfree(kbuf);
        return;
    }
    kbuf[orig_len] = '\0';
    cur_len = (size_t)orig_len;

    if (kind == FD_KIND_STATUS) {
        uint32_t pol;
        bridge_lock();
        pol = splyra_get_effective_policy_locked(uid, tgid);
        bridge_unlock();
        if ((pol & SPLYRA_POLICY_HIDE_TRACER_PID) != 0)
            modified = filter_status_buf(kbuf, &cur_len, uid, tgid);
    } else if (kind == FD_KIND_MAPS) {
        modified = filter_maps_buf(kbuf, &cur_len, uid, tgid);
    }

    if (modified && cur_len > 0) {
        if (splyra_safe_copy_to_user(ubuf, kbuf, cur_len) == 0)
            args->ret = (uint64_t)cur_len;
    }

    g_vfree(kbuf);
}

void splyra_before_read(hook_fargs3_t *args, void *udata)
{
    (void)udata;
    before_read_common((hook_fargs4_t *)args);
}

void splyra_after_read(hook_fargs3_t *args, void *udata)
{
    (void)udata;
    after_read_common((hook_fargs4_t *)args);
}

void splyra_before_pread64(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    before_read_common(args);
}

void splyra_after_pread64(hook_fargs4_t *args, void *udata)
{
    (void)udata;
    after_read_common(args);
}

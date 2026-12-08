#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <unistd.h>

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
#define MAX_POLL_BATCH             64

#define SPLYRA_CMD_ADMIN_STATUS    0x100UL
#define SPLYRA_CMD_ADMIN_GRANT     0x101UL
#define SPLYRA_CMD_ADMIN_REVOKE    0x102UL
#define SPLYRA_CMD_ADMIN_CLEAR_ALL 0x103UL

#define SPLYRA_RULE_PERSIST_UID    1UL
#define SPLYRA_POLICY_ENABLE_BIT   0x100UL

#define SPLYRA_POLICY_HIDE_TRACER_PID (1UL << 0)
#define SPLYRA_POLICY_BLOCK_PTRACE    (1UL << 1)
#define SPLYRA_POLICY_BLOCK_SELF_KILL (1UL << 2)
#define SPLYRA_POLICY_BLOCK_EXIT_GRP  (1UL << 3)

#define SPLYRA_SC_FLAG_TRACE       (1U << 0)
#define SPLYRA_SC_FLAG_SKIP        (1U << 1)
#define SPLYRA_SC_FLAG_SET_RET     (1U << 2)
#define SPLYRA_SC_FLAG_PERSIST_UID (1U << 3)
#define SPLYRA_SC_FLAG_MATCH_STR   (1U << 4)
#define SPLYRA_SC_FLAG_MATCH_ARG   (1U << 5)

struct splyra_sc_rule_req {
    uint32_t nr;
    uint32_t flags;
    int32_t str_arg_idx;
    int32_t match_arg_idx;
    uint64_t match_arg_val;
    int64_t ret_val;
    char match_str[64];
};

struct splyra_event {
    uint64_t seq;
    uint64_t ts_ns;
    uint32_t rule_id;
    uint32_t kind;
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
    char str[256];
};

struct splyra_ring_stats {
    uint64_t dropped;
    uint32_t pending;
    uint32_t capacity;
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
    struct splyra_hw_reg_op reg_ops[4];
};

struct splyra_uname_req {
    uint32_t mask;
    uint32_t _pad;
    char sysname[65];
    char nodename[65];
    char release[65];
    char version[65];
    char machine[65];
    char _pad2[3];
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
    char logs[2048];
};

static uint32_t parse_hw_mode(const char *s)
{
    if (strcmp(s, "r") == 0)
        return 1U;
    if (strcmp(s, "w") == 0)
        return 2U;
    if (strcmp(s, "rw") == 0)
        return 3U;
    if (strcmp(s, "x") == 0)
        return 4U;
    return 0U;
}

static int parse_hex_bytes(const char *hex, uint8_t *out, size_t cap)
{
    size_t n = 0;
    while (*hex) {
        char a = hex[0];
        char b = hex[1];
        unsigned int hi, lo;
        if (a == ' ' || a == '\t') {
            hex++;
            continue;
        }
        if (!b || sscanf(hex, "%1x%1x", &hi, &lo) != 2)
            return -1;
        if (n >= cap)
            return -1;
        out[n++] = (uint8_t)((hi << 4) | lo);
        hex += 2;
    }
    return (n > 0) ? (int)n : -1;
}

static void usage(const char *prog)
{
    fprintf(stderr,
            "Usage:\n"
            "  %s <hex_token> ping\n"
            "  %s <hex_token> hide <pattern>                        (UID-persistent)\n"
            "  %s <hex_token> hide-proc <pattern>                   (process-bound)\n"
            "  %s <hex_token> unhide <pattern>\n"
            "  %s <hex_token> redirect <from> <to>                  (UID-persistent)\n"
            "  %s <hex_token> unredirect <from>\n"
            "  %s <hex_token> maps-add <keyword>                    (UID-persistent)\n"
            "  %s <hex_token> maps-del <keyword>\n"
            "  %s <hex_token> policy <tracer|ptrace|selfkill|exitgrp> <on|off>\n"
            "  %s <hex_token> policy-get\n"
            "  %s <hex_token> sc-trace <nr> [str_arg] [match_str]\n"
            "  %s <hex_token> sc-hook <nr> <ret> [str_arg] [match_str]\n"
            "  %s <hex_token> sc-del <rule_id>\n"
            "  %s <hex_token> poll [max_count]\n"
            "  %s <hex_token> ring-stats\n"
            "  %s <hex_token> mem-read <pid> <hex_addr> <len>     (pid=0 reads poc_client itself; target needs pid)\n"
            "  %s <hex_token> mem-write <pid> <hex_addr> <hex_bytes> (pid=0 writes poc_client itself; target needs pid)\n"
            "  %s <hex_token> hwbp-add <tid> <r|w|rw|x> <len> <hex_addr> [once]\n"
            "  %s <hex_token> hwbp-del <rule_id>\n"
            "  %s <hex_token> rule-enable <rule_id> <0|1>\n"
            "  %s <hex_token> diag\n"
            "  %s <hex_token> fd-hide <pattern>\n"
            "  %s <hex_token> fd-unhide <pattern>\n"
            "  %s <hex_token> uname-set <release>\n"
            "  %s <hex_token> uname-clear\n"
            "  %s <hex_token> list\n"
            "  %s <hex_token> clear [self]\n"
            "  %s admin-status\n"
            "  %s admin-grant <uid> [hex_token]\n"
            "  %s admin-revoke <uid>\n"
            "  %s admin-clear\n"
            "Note: data-plane commands must run as target UID (e.g. `su <uid> -c ...`).\n",
            prog, prog, prog, prog, prog, prog, prog, prog, prog, prog,
            prog, prog, prog, prog, prog, prog, prog, prog, prog, prog,
            prog, prog, prog, prog, prog, prog, prog, prog, prog, prog,
            prog);
}

static unsigned long parse_policy_bit(const char *name)
{
    if (strcmp(name, "tracer") == 0)
        return SPLYRA_POLICY_HIDE_TRACER_PID;
    if (strcmp(name, "ptrace") == 0)
        return SPLYRA_POLICY_BLOCK_PTRACE;
    if (strcmp(name, "selfkill") == 0)
        return SPLYRA_POLICY_BLOCK_SELF_KILL;
    if (strcmp(name, "exitgrp") == 0)
        return SPLYRA_POLICY_BLOCK_EXIT_GRP;
    return 0;
}

int main(int argc, char **argv)
{
    unsigned long cmd;
    unsigned long arg2 = 0;
    unsigned long arg3 = 0;
    unsigned long arg4 = 0;
    const char *op;
    char in_buf[320];
    char out_buf[512];
    struct splyra_sc_rule_req sc_req;
    struct splyra_event events[MAX_POLL_BATCH];
    struct splyra_ring_stats rstats;
    struct splyra_mem_req mem_req;
    struct splyra_hwbp_req hwbp_req;
    struct splyra_uname_req uname_req;
    struct splyra_diag_info diag_info;
    uint8_t mem_buf[4096];
    int is_poll = 0;
    int is_ring_stats = 0;
    int is_mem_read = 0;
    int is_diag = 0;
    long rc;

    if (argc < 2) {
        usage(argv[0]);
        return 2;
    }

    memset(in_buf, 0, sizeof(in_buf));
    memset(out_buf, 0, sizeof(out_buf));
    memset(&sc_req, 0, sizeof(sc_req));
    memset(events, 0, sizeof(events));
    memset(&rstats, 0, sizeof(rstats));
    memset(&mem_req, 0, sizeof(mem_req));
    memset(&hwbp_req, 0, sizeof(hwbp_req));
    memset(&uname_req, 0, sizeof(uname_req));
    memset(&diag_info, 0, sizeof(diag_info));
    memset(mem_buf, 0, sizeof(mem_buf));

    if (strcmp(argv[1], "admin-status") == 0) {
        op = argv[1];
        cmd = SPLYRA_CMD_ADMIN_STATUS;
        arg4 = (unsigned long)out_buf;
    } else if (strcmp(argv[1], "admin-grant") == 0) {
        if (argc < 3) {
            usage(argv[0]);
            return 2;
        }
        op = argv[1];
        cmd = SPLYRA_CMD_ADMIN_GRANT;
        arg2 = strtoul(argv[2], NULL, 10);
        arg3 = (argc >= 4) ? (unsigned long)argv[3] : 0UL;
        arg4 = (unsigned long)out_buf;
    } else if (strcmp(argv[1], "admin-revoke") == 0) {
        if (argc < 3) {
            usage(argv[0]);
            return 2;
        }
        op = argv[1];
        cmd = SPLYRA_CMD_ADMIN_REVOKE;
        arg2 = strtoul(argv[2], NULL, 10);
        arg4 = (unsigned long)out_buf;
    } else if (strcmp(argv[1], "admin-clear") == 0) {
        op = argv[1];
        cmd = SPLYRA_CMD_ADMIN_CLEAR_ALL;
        arg4 = (unsigned long)out_buf;
    } else {
        if (argc < 3) {
            usage(argv[0]);
            return 2;
        }
        arg2 = (unsigned long)strtoull(argv[1], NULL, 16);
        op = argv[2];

        if (strcmp(op, "ping") == 0) {
            cmd = SPLYRA_CMD_PING;
            arg4 = (unsigned long)out_buf;
        } else if (strcmp(op, "hide") == 0) {
            if (argc < 4) {
                usage(argv[0]);
                return 2;
            }
            cmd = SPLYRA_CMD_HIDE_ADD;
            arg3 = (unsigned long)argv[3];
            arg4 = SPLYRA_RULE_PERSIST_UID;
        } else if (strcmp(op, "hide-proc") == 0) {
            if (argc < 4) {
                usage(argv[0]);
                return 2;
            }
            cmd = SPLYRA_CMD_HIDE_ADD;
            arg3 = (unsigned long)argv[3];
            arg4 = 0UL;
        } else if (strcmp(op, "unhide") == 0) {
            if (argc < 4) {
                usage(argv[0]);
                return 2;
            }
            cmd = SPLYRA_CMD_HIDE_DEL;
            arg3 = (unsigned long)argv[3];
        } else if (strcmp(op, "redirect") == 0) {
            if (argc < 5) {
                usage(argv[0]);
                return 2;
            }
            snprintf(in_buf, sizeof(in_buf), "%s\t%s", argv[3], argv[4]);
            cmd = SPLYRA_CMD_REDIRECT_ADD;
            arg3 = (unsigned long)in_buf;
            arg4 = SPLYRA_RULE_PERSIST_UID;
        } else if (strcmp(op, "unredirect") == 0) {
            if (argc < 4) {
                usage(argv[0]);
                return 2;
            }
            cmd = SPLYRA_CMD_REDIRECT_DEL;
            arg3 = (unsigned long)argv[3];
        } else if (strcmp(op, "maps-add") == 0) {
            if (argc < 4) {
                usage(argv[0]);
                return 2;
            }
            cmd = SPLYRA_CMD_MAPS_ADD;
            arg3 = (unsigned long)argv[3];
            arg4 = SPLYRA_RULE_PERSIST_UID;
        } else if (strcmp(op, "maps-del") == 0) {
            if (argc < 4) {
                usage(argv[0]);
                return 2;
            }
            cmd = SPLYRA_CMD_MAPS_DEL;
            arg3 = (unsigned long)argv[3];
        } else if (strcmp(op, "policy") == 0) {
            unsigned long bit;
            int enable;
            if (argc < 5) {
                usage(argv[0]);
                return 2;
            }
            bit = parse_policy_bit(argv[3]);
            if (bit == 0) {
                usage(argv[0]);
                return 2;
            }
            if (strcmp(argv[4], "on") == 0 || strcmp(argv[4], "1") == 0) {
                enable = 1;
            } else if (strcmp(argv[4], "off") == 0 || strcmp(argv[4], "0") == 0) {
                enable = 0;
            } else {
                usage(argv[0]);
                return 2;
            }
            cmd = SPLYRA_CMD_POLICY_SET;
            arg3 = bit;
            arg4 = SPLYRA_RULE_PERSIST_UID | (enable ? SPLYRA_POLICY_ENABLE_BIT : 0UL);
        } else if (strcmp(op, "policy-get") == 0) {
            cmd = SPLYRA_CMD_POLICY_GET;
        } else if (strcmp(op, "sc-trace") == 0) {
            if (argc < 4) {
                usage(argv[0]);
                return 2;
            }
            sc_req.nr = (uint32_t)strtoul(argv[3], NULL, 10);
            sc_req.flags = SPLYRA_SC_FLAG_TRACE | SPLYRA_SC_FLAG_PERSIST_UID;
            sc_req.str_arg_idx = (argc >= 5) ? (int32_t)strtol(argv[4], NULL, 10) : -1;
            sc_req.match_arg_idx = -1;
            if (argc >= 6 && argv[5][0] != '\0') {
                sc_req.flags |= SPLYRA_SC_FLAG_MATCH_STR;
                snprintf(sc_req.match_str, sizeof(sc_req.match_str), "%s", argv[5]);
            }
            cmd = SPLYRA_CMD_SC_RULE_ADD;
            arg3 = (unsigned long)&sc_req;
        } else if (strcmp(op, "sc-hook") == 0) {
            if (argc < 5) {
                usage(argv[0]);
                return 2;
            }
            sc_req.nr = (uint32_t)strtoul(argv[3], NULL, 10);
            sc_req.ret_val = (int64_t)strtoll(argv[4], NULL, 10);
            sc_req.flags = SPLYRA_SC_FLAG_SKIP | SPLYRA_SC_FLAG_TRACE | SPLYRA_SC_FLAG_PERSIST_UID;
            sc_req.str_arg_idx = (argc >= 6) ? (int32_t)strtol(argv[5], NULL, 10) : -1;
            sc_req.match_arg_idx = -1;
            if (argc >= 7 && argv[6][0] != '\0') {
                sc_req.flags |= SPLYRA_SC_FLAG_MATCH_STR;
                snprintf(sc_req.match_str, sizeof(sc_req.match_str), "%s", argv[6]);
            }
            cmd = SPLYRA_CMD_SC_RULE_ADD;
            arg3 = (unsigned long)&sc_req;
        } else if (strcmp(op, "sc-del") == 0) {
            if (argc < 4) {
                usage(argv[0]);
                return 2;
            }
            cmd = SPLYRA_CMD_SC_RULE_DEL;
            arg3 = strtoul(argv[3], NULL, 10);
        } else if (strcmp(op, "poll") == 0) {
            unsigned long want = (argc >= 4) ? strtoul(argv[3], NULL, 10) : MAX_POLL_BATCH;
            if (want == 0 || want > MAX_POLL_BATCH)
                want = MAX_POLL_BATCH;
            is_poll = 1;
            cmd = SPLYRA_CMD_POLL_EVENTS;
            arg3 = want;
            arg4 = (unsigned long)events;
        } else if (strcmp(op, "ring-stats") == 0) {
            is_ring_stats = 1;
            cmd = SPLYRA_CMD_RING_STATS;
            arg4 = (unsigned long)&rstats;
        } else if (strcmp(op, "mem-read") == 0) {
            uint64_t mlen;
            if (argc < 6) {
                usage(argv[0]);
                return 2;
            }
            mlen = strtoull(argv[5], NULL, 0);
            if (mlen == 0 || mlen > sizeof(mem_buf)) {
                fprintf(stderr, "len must be 1..%zu\n", sizeof(mem_buf));
                return 2;
            }
            mem_req.pid = (int32_t)strtol(argv[3], NULL, 10);
            mem_req.flags = 1U;
            mem_req.addr = strtoull(argv[4], NULL, 16);
            mem_req.buf = (uint64_t)(uintptr_t)mem_buf;
            mem_req.len = mlen;
            is_mem_read = 1;
            cmd = SPLYRA_CMD_MEM_READ;
            arg3 = (unsigned long)&mem_req;
        } else if (strcmp(op, "mem-write") == 0) {
            int nbytes;
            if (argc < 6) {
                usage(argv[0]);
                return 2;
            }
            nbytes = parse_hex_bytes(argv[5], mem_buf, sizeof(mem_buf));
            if (nbytes <= 0) {
                fprintf(stderr, "invalid hex_bytes\n");
                return 2;
            }
            mem_req.pid = (int32_t)strtol(argv[3], NULL, 10);
            mem_req.flags = 1U;
            mem_req.addr = strtoull(argv[4], NULL, 16);
            mem_req.buf = (uint64_t)(uintptr_t)mem_buf;
            mem_req.len = (uint64_t)nbytes;
            cmd = SPLYRA_CMD_MEM_WRITE;
            arg3 = (unsigned long)&mem_req;
        } else if (strcmp(op, "hwbp-add") == 0) {
            if (argc < 7) {
                usage(argv[0]);
                return 2;
            }
            hwbp_req.tid = (int32_t)strtol(argv[3], NULL, 10);
            hwbp_req.bp_type = parse_hw_mode(argv[4]);
            hwbp_req.bp_len = (uint32_t)strtoul(argv[5], NULL, 10);
            hwbp_req.addr = strtoull(argv[6], NULL, 16);
            hwbp_req.flags = (argc >= 8 && strcmp(argv[7], "once") == 0) ? 1U : 0U;
            hwbp_req.reg_op_cnt = 0U;
            if (hwbp_req.bp_type == 0) {
                usage(argv[0]);
                return 2;
            }
            cmd = SPLYRA_CMD_HWBP_ADD;
            arg3 = (unsigned long)&hwbp_req;
        } else if (strcmp(op, "hwbp-del") == 0) {
            if (argc < 4) {
                usage(argv[0]);
                return 2;
            }
            cmd = SPLYRA_CMD_HWBP_DEL;
            arg3 = strtoul(argv[3], NULL, 10);
        } else if (strcmp(op, "rule-enable") == 0) {
            if (argc < 5) {
                usage(argv[0]);
                return 2;
            }
            cmd = SPLYRA_CMD_RULE_SET_ENABLED;
            arg3 = strtoul(argv[3], NULL, 10);
            arg4 = (strtoul(argv[4], NULL, 10) != 0) ? 1UL : 0UL;
        } else if (strcmp(op, "diag") == 0) {
            is_diag = 1;
            cmd = SPLYRA_CMD_DIAG;
            arg4 = (unsigned long)&diag_info;
        } else if (strcmp(op, "fd-hide") == 0) {
            if (argc < 4) {
                usage(argv[0]);
                return 2;
            }
            cmd = SPLYRA_CMD_FD_HIDE_ADD;
            arg3 = (unsigned long)argv[3];
            arg4 = SPLYRA_RULE_PERSIST_UID;
        } else if (strcmp(op, "fd-unhide") == 0) {
            if (argc < 4) {
                usage(argv[0]);
                return 2;
            }
            cmd = SPLYRA_CMD_FD_HIDE_DEL;
            arg3 = (unsigned long)argv[3];
        } else if (strcmp(op, "uname-set") == 0) {
            if (argc < 4) {
                usage(argv[0]);
                return 2;
            }
            uname_req.mask = (1U << 2);
            snprintf(uname_req.release, sizeof(uname_req.release), "%s", argv[3]);
            cmd = SPLYRA_CMD_UNAME_SET;
            arg3 = (unsigned long)&uname_req;
            arg4 = SPLYRA_RULE_PERSIST_UID;
        } else if (strcmp(op, "uname-clear") == 0) {
            cmd = SPLYRA_CMD_UNAME_CLEAR;
        } else if (strcmp(op, "list") == 0) {
            cmd = SPLYRA_CMD_LIST;
            arg4 = (unsigned long)out_buf;
        } else if (strcmp(op, "clear") == 0) {
            cmd = SPLYRA_CMD_CLEAR;
            arg3 = (argc >= 4 && strcmp(argv[3], "self") == 0) ? 0UL : 1UL;
        } else {
            usage(argv[0]);
            return 2;
        }
    }

    errno = 0;
    rc = syscall(SYS_prctl,
                 (unsigned long)SPLYRA_PRCTL_MAGIC,
                 cmd,
                 arg2,
                 arg3,
                 arg4);
    if (rc < 0) {
        fprintf(stderr, "prctl(%s) failed: errno=%d (%s)\n", op, errno, strerror(errno));
        return 1;
    }

    printf("rc=%ld", rc);
    if (is_poll) {
        long i;
        printf("\n");
        for (i = 0; i < rc && i < MAX_POLL_BATCH; i++) {
            printf("  #%llu rule=%u kind=%u nr=%u uid=%u tgid=%d tid=%d ret=%lld pc=0x%llx lr=0x%llx str=%s\n",
                   (unsigned long long)events[i].seq,
                   events[i].rule_id,
                   events[i].kind,
                   events[i].nr,
                   events[i].uid,
                   events[i].tgid,
                   events[i].tid,
                   (long long)events[i].ret,
                   (unsigned long long)events[i].pc,
                   (unsigned long long)events[i].lr,
                   events[i].str);
        }
        return 0;
    }
    if (is_ring_stats) {
        printf("\ndropped=%llu pending=%u capacity=%u\n",
               (unsigned long long)rstats.dropped,
               rstats.pending,
               rstats.capacity);
        return 0;
    }
    if (is_diag) {
        printf("\nver=%s kpver=0x%x flags=0x%x hwbp_mode=%d brp=%u wrp=%u ring=%u mdscr=0x%llx hits=%llu sessions=%u rules=%u logs=%u/%u\n%s",
               diag_info.version, diag_info.kpver, diag_info.flags, diag_info.hwbp_mode,
               diag_info.brp_slots, diag_info.wrp_slots, diag_info.ring_cap,
               (unsigned long long)diag_info.mdscr_el1, (unsigned long long)diag_info.total_hits,
               diag_info.sessions, diag_info.active_rules,
               diag_info.log_count, diag_info.log_seq, diag_info.logs);
        return 0;
    }
    if (is_mem_read) {
        long i;
        printf("\n");
        for (i = 0; i < rc && i < (long)sizeof(mem_buf); i++) {
            printf("%02x", mem_buf[i]);
        }
        printf("\n");
        return 0;
    }
    if (out_buf[0] != '\0') {
        printf("\n%s", out_buf);
    }
    printf("\n");
    return 0;
}

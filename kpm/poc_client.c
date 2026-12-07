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

static void usage(const char *prog)
{
    fprintf(stderr,
            "Usage:\n"
            "  %s <hex_token> ping\n"
            "  %s <hex_token> hide <pattern>                   (UID-persistent)\n"
            "  %s <hex_token> hide-proc <pattern>              (process-bound)\n"
            "  %s <hex_token> unhide <pattern>\n"
            "  %s <hex_token> redirect <from> <to>             (UID-persistent)\n"
            "  %s <hex_token> unredirect <from>\n"
            "  %s <hex_token> maps-add <keyword>               (UID-persistent)\n"
            "  %s <hex_token> maps-del <keyword>\n"
            "  %s <hex_token> policy <tracer|ptrace|selfkill|exitgrp> <on|off>\n"
            "  %s <hex_token> policy-get\n"
            "  %s <hex_token> list\n"
            "  %s <hex_token> clear\n"
            "  %s admin-status                                 (root uid=0)\n"
            "  %s admin-grant <uid> [hex_token]                (root uid=0)\n"
            "  %s admin-revoke <uid>                           (root uid=0)\n"
            "  %s admin-clear                                  (root uid=0)\n",
            prog, prog, prog, prog, prog, prog, prog, prog,
            prog, prog, prog, prog, prog, prog, prog, prog);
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
    long rc;

    if (argc < 2) {
        usage(argv[0]);
        return 2;
    }

    memset(in_buf, 0, sizeof(in_buf));
    memset(out_buf, 0, sizeof(out_buf));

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
        } else if (strcmp(op, "list") == 0) {
            cmd = SPLYRA_CMD_LIST;
            arg4 = (unsigned long)out_buf;
        } else if (strcmp(op, "clear") == 0) {
            cmd = SPLYRA_CMD_CLEAR;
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
    if (out_buf[0] != '\0') {
        printf("\n%s", out_buf);
    }
    printf("\n");
    return 0;
}

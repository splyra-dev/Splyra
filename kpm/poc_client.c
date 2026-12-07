#include <errno.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/syscall.h>
#include <unistd.h>

#define SPLYRA_PRCTL_MAGIC 0x53504C59UL
#define SPLYRA_CMD_PING     1UL
#define SPLYRA_CMD_HIDE_ADD 2UL
#define SPLYRA_CMD_HIDE_DEL 3UL
#define SPLYRA_CMD_CLEAR    4UL
#define SPLYRA_CMD_LIST     5UL

#define SPLYRA_CMD_ADMIN_STATUS    0x100UL
#define SPLYRA_CMD_ADMIN_GRANT     0x101UL
#define SPLYRA_CMD_ADMIN_REVOKE    0x102UL
#define SPLYRA_CMD_ADMIN_CLEAR_ALL 0x103UL

#define SPLYRA_RULE_PERSIST_UID    1UL

static void usage(const char *prog)
{
    fprintf(stderr,
            "Usage:\n"
            "  %s <hex_token> ping\n"
            "  %s <hex_token> hide <pattern>        (UID-persistent)\n"
            "  %s <hex_token> hide-proc <pattern>   (process-bound)\n"
            "  %s <hex_token> unhide <pattern>\n"
            "  %s <hex_token> list\n"
            "  %s <hex_token> clear\n"
            "  %s admin-status                      (root uid=0)\n"
            "  %s admin-grant <uid> [hex_token]     (root uid=0)\n"
            "  %s admin-revoke <uid>                (root uid=0)\n"
            "  %s admin-clear                       (root uid=0)\n",
            prog, prog, prog, prog, prog, prog, prog, prog, prog, prog);
}

int main(int argc, char **argv)
{
    unsigned long cmd;
    unsigned long arg2 = 0;
    unsigned long arg3 = 0;
    unsigned long arg4 = 0;
    const char *op;
    char out_buf[512];
    long rc;

    if (argc < 2) {
        usage(argv[0]);
        return 2;
    }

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

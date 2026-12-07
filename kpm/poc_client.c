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

static void usage(const char *prog)
{
    fprintf(stderr,
            "Usage:\n"
            "  %s <hex_token> ping\n"
            "  %s <hex_token> hide <pattern>\n"
            "  %s <hex_token> unhide <pattern>\n"
            "  %s <hex_token> list\n"
            "  %s <hex_token> clear\n",
            prog, prog, prog, prog, prog);
}

int main(int argc, char **argv)
{
    uint64_t token;
    const char *op;
    const char *in_arg = NULL;
    unsigned long cmd;
    char out_buf[512];
    long rc;

    if (argc < 3) {
        usage(argv[0]);
        return 2;
    }

    token = strtoull(argv[1], NULL, 16);
    op = argv[2];

    if (strcmp(op, "ping") == 0) {
        cmd = SPLYRA_CMD_PING;
    } else if (strcmp(op, "hide") == 0) {
        if (argc < 4) {
            usage(argv[0]);
            return 2;
        }
        cmd = SPLYRA_CMD_HIDE_ADD;
        in_arg = argv[3];
    } else if (strcmp(op, "unhide") == 0) {
        if (argc < 4) {
            usage(argv[0]);
            return 2;
        }
        cmd = SPLYRA_CMD_HIDE_DEL;
        in_arg = argv[3];
    } else if (strcmp(op, "list") == 0) {
        cmd = SPLYRA_CMD_LIST;
    } else if (strcmp(op, "clear") == 0) {
        cmd = SPLYRA_CMD_CLEAR;
    } else {
        usage(argv[0]);
        return 2;
    }

    memset(out_buf, 0, sizeof(out_buf));
    errno = 0;
    rc = syscall(SYS_prctl,
                 (unsigned long)SPLYRA_PRCTL_MAGIC,
                 cmd,
                 (unsigned long)token,
                 (unsigned long)in_arg,
                 (unsigned long)out_buf);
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

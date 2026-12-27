/* 9cmd — static clone of terminal9's network/pane-command for use inside
 * containers, where the host's python3 script cannot run (musl, minimal
 * images). Build with: cc -static -O2 -s -o 9cmd 9cmd.c
 *
 * The plugin bind-mounts this single binary at each command path
 * (/usr/local/bin/9save, ...); dispatch is on argv[0]'s basename, or on
 * argv[1] when invoked as `9cmd <name>` — mirrors pane-command. */
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>

struct act { const char *name, *byte; };
struct cmd { const char *name; const struct act *acts; };

static const struct cmd commands[] = {
    {"9private",     (const struct act[]){{"on","P"},{"off","p"},{"status","?"},{0,0}}},
    {"9clear",       (const struct act[]){{"","C"},{0,0}}},
    {"9sandbox",     (const struct act[]){{"","S"},{0,0}}},
    {"9vm",          (const struct act[]){{"","M"},{"gui","G"},{0,0}}},
    {"9vmopen",      (const struct act[]){{"","Q"},{0,0}}},
    {"9vmdelete",    (const struct act[]){{"","X"},{0,0}}},
    {"9vm-gui",      (const struct act[]){{"","G"},{0,0}}},
    {"9vmpause",     (const struct act[]){{"","U"},{0,0}}},
    {"9pause",       (const struct act[]){{"","U"},{0,0}}},
    {"vmpause",      (const struct act[]){{"","U"},{0,0}}},
    {"9vm-pause",    (const struct act[]){{"","U"},{0,0}}},
    {"9netns",       (const struct act[]){{"","N"},{"off","n"},{0,0}}},
    {"9sandbox-net", (const struct act[]){{"on","net-on"},{"off","net-off"},{"status","net-status"},{0,0}}},
    {"9save",        (const struct act[]){{"","V"},{0,0}}},
    {"9open",        (const struct act[]){{"","O"},{0,0}}},
    {"9delete",      (const struct act[]){{"","D"},{0,0}}},
    {0, 0}
};

static const char *base(const char *p) {
    const char *s = strrchr(p, '/');
    return s ? s + 1 : p;
}

static int usage(const char *name, const struct act *acts) {
    fprintf(stderr, "Usage: %s", name);
    int sep = 0;
    for (const struct act *a = acts; a->name; a++)
        if (*a->name)
            fprintf(stderr, "%s%s", sep++ ? "|" : " ", a->name);
    fputc('\n', stderr);
    return 2;
}

int main(int argc, char **argv) {
    const char *name = base(argv[0]);
    int argi = 1;
    if (!strcmp(name, "9cmd")) {          /* 9cmd <name> [action] form */
        if (argc < 2)
            return usage("9cmd", (const struct act[]){{"<name>",0},{0,0}});
        name = argv[argi++];
    }

    const struct cmd *c = NULL;
    for (const struct cmd *p = commands; p->name; p++)
        if (!strcmp(name, p->name)) { c = p; break; }
    if (!c) {
        fprintf(stderr, "%s: not a Terminal9 pane command\n", name);
        return 2;
    }

    const char *action = argi < argc ? argv[argi] : "";
    const char *byte = NULL;
    for (const struct act *a = c->acts; a->name; a++)
        if (!strcmp(action, a->name)) { byte = a->byte; break; }
    if (!byte)
        return usage(name, c->acts);

    int net = !strcmp(name, "9sandbox-net");
    const char *path = net ? "/run/net" : getenv("TERMINAL9_PANE_SOCKET");
    if (!path || !*path) {
        fprintf(stderr, "This command requires %s pane.\n",
                net ? "a sandboxed" : "an updated Terminal9");
        return 1;
    }

    int s = socket(AF_UNIX, net ? SOCK_SEQPACKET : SOCK_STREAM, 0);
    struct sockaddr_un a = {.sun_family = AF_UNIX};
    snprintf(a.sun_path, sizeof a.sun_path, "%s", path);
    if (s < 0 || connect(s, (void *)&a, sizeof a) || send(s, byte, strlen(byte), 0) < 0) {
        fprintf(stderr, "This command requires %s pane.\n",
                net ? "a sandboxed" : "an updated Terminal9");
        if (s >= 0) close(s);
        return 1;
    }
    char buf[256];
    ssize_t n = recv(s, buf, sizeof buf - 1, 0);
    close(s);
    if (n <= 0) {
        fputs("Pane command did not complete.\n", stderr);
        return 1;
    }
    buf[n] = 0;
    printf("%s%s\n", net ? "Sandbox network: " : "", buf);
    return 0;
}

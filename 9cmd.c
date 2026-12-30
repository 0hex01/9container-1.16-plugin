/* 9cmd — static clone of terminal9's network/pane-command for use inside
 * containers, where the host's python3 script cannot run (musl, minimal
 * images). Build with: cc -static -O2 -s -o 9cmd 9cmd.c
 *
 * The plugin bind-mounts this single binary at each command path
 * (/usr/local/bin/9save, ...); dispatch is on argv[0]'s basename, or on
 * argv[1] when invoked as `9cmd <name>` — mirrors pane-command. */
#include <dirent.h>
#include <errno.h>
#include <poll.h>
#include <termios.h>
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

/* ---- 9container ops over the host engine socket --------------------
 * Bound at /usr/local/bin/9container inside containers. Speaks the
 * docker-compat REST API on the mounted podman/docker socket so in-pane
 * container commands (ls/save/saved/delete) work without podman inside. */

static const char *engine_sock(void) {
    const char *p = getenv("T9C_ENGINE_SOCK");
    return (p && *p) ? p : "/run/9c-engine.sock";
}

static int unix_request(const char *path, const char *req,
                        char *out, size_t cap) {
    int s = socket(AF_UNIX, SOCK_STREAM, 0);
    if (s < 0) return -1;
    struct sockaddr_un a = {.sun_family = AF_UNIX};
    snprintf(a.sun_path, sizeof a.sun_path, "%s", path);
    if (connect(s, (void *)&a, sizeof a) < 0) { close(s); return -1; }
    size_t len = strlen(req), off = 0;
    while (off < len) {
        ssize_t w = send(s, req + off, len - off, 0);
        if (w <= 0) { close(s); return -1; }
        off += w;
    }
    size_t got = 0;
    while (got < cap - 1) {
        ssize_t r = recv(s, out + got, cap - 1 - got, 0);
        if (r <= 0) break;
        got += r;
    }
    close(s);
    out[got] = 0;
    return 0;
}

/* returns body pointer inside resp, sets *status; NULL on no HTTP reply */
static char *http_body(char *resp, int *status) {
    *status = 0;
    if (strncmp(resp, "HTTP/", 5)) return NULL;
    char *sp = strchr(resp, ' ');
    if (sp) *status = atoi(sp + 1);
    char *b = strstr(resp, "\r\n\r\n");
    return b ? b + 4 : NULL;
}

/* copy the value after key ("...":"<v> or ["...":["/<v>) up to next quote */
static int jval(const char *p, const char *key, char *out, size_t cap,
                const char **after) {
    p = strstr(p, key);
    if (!p) return -1;
    p += strlen(key);
    size_t n = 0;
    while (p[n] && p[n] != '"' && n + 1 < cap) { out[n] = p[n]; n++; }
    out[n] = 0;
    if (after) *after = p + n;
    return 0;
}

static void name_pane(const char *name, char *pane, size_t cap) {
    /* t9c-<pane pid>-<rand> -> <pane pid> */
    const char *p = name;
    if (!strncmp(name, "t9c-", 4)) p = name + 4;
    size_t n = 0;
    while (p[n] && p[n] != '-' && n + 1 < cap) { pane[n] = p[n]; n++; }
    pane[n] = 0;
}

static int valid_name(const char *n) {
    if (!*n) return 0;
    for (; *n; n++)
        if (!((*n >= 'a' && *n <= 'z') || (*n >= 'A' && *n <= 'Z') ||
              (*n >= '0' && *n <= '9') || *n == '.' || *n == '_' || *n == '-'))
            return 0;
    return 1;
}

static int c9_list(const char *sock) {
    static char resp[1 << 20];
    const char *req =
        "GET /v1.40/containers/json?filters=%7B%22name%22%3A%5B%22t9c-%22%5D%7D "
        "HTTP/1.0\r\nHost: d\r\n\r\n";
    if (unix_request(sock, req, resp, sizeof resp)) {
        fputs("9container: cannot reach the host engine socket.\n", stderr);
        return 1;
    }
    int st; char *body = http_body(resp, &st);
    if (!body || st / 100 != 2) {
        fprintf(stderr, "9container: engine returned %d.\n", st);
        return 1;
    }
    const char *p = body;
    char name[128], img[160], status[80], pane[32];
    int n = 0;
    while (!jval(p, "\"Names\":[\"", name, sizeof name, &p)) {
        if (jval(p, "\"Image\":\"", img, sizeof img, NULL) ||
            jval(p, "\"Status\":\"", status, sizeof status, NULL))
            break;
        name_pane(*name == '/' ? name + 1 : name, pane, sizeof pane);
        printf("pane %-8s %-38s %s\n", pane, img, status);
        n++;
    }
    if (!n) puts("9container: nothing running.");
    return 0;
}

static const char *saved_dir(void) {
    const char *p = getenv("T9C_SAVED_DIR");
    return (p && *p) ? p : "/run/9c-saved";
}

static int c9_save(const char *sock, const char *name) {
    char ctr[128];
    const char *self = getenv("T9C_CONTAINER");
    if (self && *self) {
        snprintf(ctr, sizeof ctr, "%s", self);
    } else {
        fputs("9container: not inside a container — nothing to save.\n", stderr);
        return 2;
    }
    static char resp[65536];
    char req[640];
    snprintf(req, sizeof req,
        "POST /v1.40/commit?container=%s&repo=localhost%%2F9container-saved%%2F%s "
        "HTTP/1.0\r\nHost: d\r\nContent-Length: 0\r\n\r\n", ctr, name);
    if (unix_request(sock, req, resp, sizeof resp)) {
        fputs("9container: cannot reach the host engine socket.\n", stderr);
        return 1;
    }
    int st; char *body = http_body(resp, &st);
    if (!body || st / 100 != 2) {
        fprintf(stderr, "9container: commit failed (engine %d): %.160s\n", st, body ? body : "");
        return 1;
    }
    char path[512];
    snprintf(path, sizeof path, "%s/%s", saved_dir(), name);
    FILE *f = fopen(path, "w");
    if (f) {
        fprintf(f, "image=localhost/9container-saved/%s\nworkdir=%s\n",
                name, getenv("T9C_WORKDIR") ? getenv("T9C_WORKDIR") : "");
        fclose(f);
    }
    printf("9container: saved %s as localhost/9container-saved/%s — "
           "reopen on a host pane with: 9container open %s\n", ctr, name, name);
    return 0;
}

/* numbered pick over the saved registry; name written to out */
static int c9_pick_saved(char *out, size_t cap, const char *verb) {
    DIR *d = opendir(saved_dir());
    if (!d) return -1;
    static char names[64][256];
    struct dirent *e;
    int n = 0;
    while ((e = readdir(d)) && n < 64)
        if (e->d_name[0] != '.') { snprintf(names[n], 256, "%s", e->d_name); n++; }
    closedir(d);
    if (!n) return -1;
    fprintf(stderr, "Saved containers:\n");
    for (int i = 0; i < n; i++) fprintf(stderr, "  %2d) %s\n", i + 1, names[i]);
    fprintf(stderr, "%s which [1-%d]? ", verb, n);
    char buf[32];
    if (!fgets(buf, sizeof buf, stdin)) return -1;
    int pick = atoi(buf);
    if (pick < 1 || pick > n) return -1;
    snprintf(out, cap, "%s", names[pick - 1]);
    return 0;
}

static int c9_saved(void) {
    DIR *d = opendir(saved_dir());
    if (!d) { puts("9container: no saved containers."); return 0; }
    struct dirent *e;
    char path[512], line[256];
    int n = 0;
    while ((e = readdir(d))) {
        if (e->d_name[0] == '.') continue;
        snprintf(path, sizeof path, "%s/%s", saved_dir(), e->d_name);
        FILE *f = fopen(path, "r");
        char img[256] = "", work[256] = "";
        if (f) {
            while (fgets(line, sizeof line, f)) {
                if (!strncmp(line, "image=", 6))   snprintf(img, sizeof img, "%s", line + 6);
                if (!strncmp(line, "workdir=", 8)) snprintf(work, sizeof work, "%s", line + 8);
            }
            fclose(f);
        }
        img[strcspn(img, "\n")] = 0; work[strcspn(work, "\n")] = 0;
        printf("%-20s %s%s%s\n", e->d_name, img,
               *work ? "  workdir=" : "", work);
        n++;
    }
    closedir(d);
    if (!n) puts("9container: no saved containers.");
    return 0;
}

static int c9_delete(const char *sock, const char *name) {
    static char resp[65536];
    char req[512];
    snprintf(req, sizeof req,
        "DELETE /v1.40/images/localhost%%2F9container-saved%%2F%s "
        "HTTP/1.0\r\nHost: d\r\n\r\n", name);
    if (unix_request(sock, req, resp, sizeof resp)) {
        fputs("9container: cannot reach the host engine socket.\n", stderr);
        return 1;
    }
    int st; char *body = http_body(resp, &st);
    char path[512];
    snprintf(path, sizeof path, "%s/%s", saved_dir(), name);
    if (!body || st / 100 != 2) {
        if (st == 404) {          /* image already gone — still drop the entry */
            unlink(path);
            printf("9container: deleted localhost/9container-saved/%s (image already removed)\n", name);
            return 0;
        }
        fprintf(stderr, "9container: delete failed (engine %d): %.160s\n", st, body ? body : "");
        return 1;
    }
    unlink(path);
    printf("9container: deleted localhost/9container-saved/%s\n", name);
    return 0;
}

/* ---- open: spawn a saved container on the host engine and attach ---- */

/* append a JSON array element string (already-escaped content) */
static size_t jstr(char *o, size_t cap, const char *v) {
    size_t n = 0;
    if (n + 1 < cap) o[n++] = '"';
    for (const char *p = v; *p && n + 2 < cap; p++) {
        if (*p == '"' || *p == '\\') { if (n + 2 < cap) { o[n++] = '\\'; o[n++] = *p; } }
        else o[n++] = *p;
    }
    if (n + 1 < cap) o[n++] = '"';
    o[n] = 0;
    return n;
}

/* iterate "key":["e1","e2",...] — call cb(content) per element */
static void jarr_each(char *body, const char *key,
                      void (*cb)(const char *v, size_t len, void *ud), void *ud) {
    char *p = strstr(body, key);
    if (!p) return;
    p = strchr(p + strlen(key), '[');
    if (!p) return;
    p++;
    while (*p && *p != ']') {
        if (*p == '"') {
            const char *s = ++p;
            while (*p && !(*p == '"' && p[-1] != '\\')) p++;
            cb(s, p - s, ud);
            if (*p) p++;
        } else p++;
    }
}

struct acc { char *o; size_t cap, n; };
static void acc_env(const char *v, size_t len, void *ud) {
    struct acc *a = ud;
    char tmp[1024];
    if (len >= sizeof tmp) len = sizeof tmp - 1;
    memcpy(tmp, v, len); tmp[len] = 0;
    if (!strncmp(tmp, "T9C_CONTAINER=", 14) || !strncmp(tmp, "T9C_WORKDIR=", 12)
        || !strncmp(tmp, "T9C_SCRATCH=", 12)) return;
    a->n += jstr(a->o + a->n, a->cap - a->n, tmp);
    if (a->n + 1 < a->cap) a->o[a->n++] = ',';
}

static void acc_bind(const char *v, size_t len, void *ud) {
    struct acc *a = ud;
    char tmp[1024];
    if (len >= sizeof tmp) len = sizeof tmp - 1;
    memcpy(tmp, v, len); tmp[len] = 0;
    if (strstr(tmp, ":/work")) return;   /* replaced from the registry entry */
    a->n += jstr(a->o + a->n, a->cap - a->n, tmp);
    if (a->n + 1 < a->cap) a->o[a->n++] = ',';
}

static int c9_open(const char *sock, const char *name) {
    static char resp[1 << 20];
    char req[1024], path[512], line[256], image[256] = "", work[512] = "";

    /* registry entry -> image + original workdir */
    snprintf(path, sizeof path, "%s/%s", saved_dir(), name);
    FILE *f = fopen(path, "r");
    if (!f) { fprintf(stderr, "9container: no saved container %s.\n", name); return 1; }
    while (fgets(line, sizeof line, f)) {
        if (!strncmp(line, "image=", 6))   snprintf(image, sizeof image, "%s", line + 6);
        if (!strncmp(line, "workdir=", 8)) snprintf(work, sizeof work, "%s", line + 8);
    }
    fclose(f);
    image[strcspn(image, "\n")] = 0; work[strcspn(work, "\n")] = 0;
    if (!*image) { fputs("9container: saved entry has no image.\n", stderr); return 1; }

    /* clone this container's env + binds */
    const char *self = getenv("T9C_CONTAINER");
    char envs[8192] = "", binds[8192] = "";
    if (self && *self) {
        snprintf(req, sizeof req,
            "GET /v1.40/containers/%s/json HTTP/1.0\r\nHost: d\r\n\r\n", self);
        if (!unix_request(sock, req, resp, sizeof resp)) {
            int st; char *body = http_body(resp, &st);
            if (body && st / 100 == 2) {
                struct acc ae = { envs, sizeof envs, 0 };
                struct acc ab = { binds, sizeof binds, 0 };
                jarr_each(body, "\"Env\"", acc_env, &ae);
                jarr_each(body, "\"Binds\"", acc_bind, &ab);
                if (ae.n) envs[ae.n - 1] = 0;
                if (ab.n) binds[ab.n - 1] = 0;
            }
        }
    }
    char newname[64];
    snprintf(newname, sizeof newname, "t9c-%ld-%d", (long)getpid(), rand() % 30000 + 10000);

    static char body[32768];
    int bn = snprintf(body, sizeof body,
        "{\"Image\":\"%s\",\"Tty\":true,\"OpenStdin\":true,"
        "\"AttachStdin\":true,\"AttachStdout\":true,\"AttachStderr\":true,"
        "\"Hostname\":\"t9-%s\",\"Env\":[\"T9C_CONTAINER=%s\",\"TERM=%s\"",
        image, name, newname, getenv("TERM") ? getenv("TERM") : "xterm-256color");
    if (*work) bn += snprintf(body + bn, sizeof body - bn, ",\"T9C_WORKDIR=%s\"", work);
    if (*envs) bn += snprintf(body + bn, sizeof body - bn, ",%s", envs);
    bn += snprintf(body + bn, sizeof body - bn, "],\"HostConfig\":{\"AutoRemove\":true,\"Binds\":[");
    if (*work) bn += snprintf(body + bn, sizeof body - bn, "\"%s:/work\"", work);
    if (*binds) bn += snprintf(body + bn, sizeof body - bn, "%s%s", *work ? "," : "", binds);
    bn += snprintf(body + bn, sizeof body - bn, "]},\"Cmd\":[\"/bin/sh\"]}");

    /* create */
    snprintf(req, sizeof req,
        "POST /v1.40/containers/create?name=%s HTTP/1.0\r\nHost: d\r\n"
        "Content-Type: application/json\r\nContent-Length: %d\r\n\r\n%s",
        newname, bn, body);
    if (unix_request(sock, req, resp, sizeof resp))
        { fputs("9container: cannot reach the host engine socket.\n", stderr); return 1; }
    { int st; char *b = http_body(resp, &st);
      if (!b || st / 100 != 2) {
          fprintf(stderr, "9container: create failed (engine %d): %.200s\n", st, b ? b : "");
          return 1;
      }
      char id[128];
      if (jval(b, "\"Id\":\"", id, sizeof id, NULL))
          { fputs("9container: create returned no Id.\n", stderr); return 1; }
      /* start */
      snprintf(req, sizeof req,
          "POST /v1.40/containers/%s/start HTTP/1.0\r\nHost: d\r\nContent-Length: 0\r\n\r\n",
          id);
      if (unix_request(sock, req, resp, sizeof resp)) { fputs("9container: socket lost.\n", stderr); return 1; }
      b = http_body(resp, &st);
      if (st / 100 != 2 && st != 304) {
          fprintf(stderr, "9container: start failed (engine %d): %.200s\n", st, b ? b : "");
          return 1;
      }
      printf("9container: opened %s as %s — exit to return.\n", name, newname);

      /* attach: raw stream when Tty — forward stdin<->socket */
      snprintf(req, sizeof req,
          "POST /v1.40/containers/%s/attach?stream=1&stdin=1&stdout=1&stderr=1 "
          "HTTP/1.0\r\nHost: d\r\nContent-Length: 0\r\n\r\n", id);
      int s2 = socket(AF_UNIX, SOCK_STREAM, 0);
      struct sockaddr_un a = {.sun_family = AF_UNIX};
      snprintf(a.sun_path, sizeof a.sun_path, "%s", sock);
      if (s2 < 0 || connect(s2, (void *)&a, sizeof a) < 0)
          { fputs("9container: attach connect failed.\n", stderr); return 1; }
      if (send(s2, req, strlen(req), 0) < 0) { close(s2); return 1; }
      /* read headers */
      char h[4096]; int hn = 0, hdone = 0;
      while (!hdone && hn < (int)sizeof h - 1) {
          ssize_t r = recv(s2, h + hn, 1, 0);
          if (r <= 0) { close(s2); return 1; }
          hn += r; h[hn] = 0;
          if (strstr(h, "\r\n\r\n")) hdone = 1;
      }
      struct termios old, raw;
      int istty = isatty(0) && !tcgetattr(0, &old);
      if (istty) { raw = old; cfmakeraw(&raw); tcsetattr(0, TCSANOW, &raw); }
      struct pollfd pf[2] = {{0, POLLIN, 0}, {s2, POLLIN, 0}};
      char buf[8192];
      for (;;) {
          if (poll(pf, 2, -1) <= 0) break;
          if (pf[1].revents & (POLLHUP | POLLERR | POLLIN)) {
              ssize_t r = recv(s2, buf, sizeof buf, 0);
              if (r <= 0) break;
              ssize_t w = 0; while (w < r) { ssize_t x = write(1, buf + w, r - w); if (x <= 0) break; w += x; }
          }
          if (pf[0].revents & POLLIN) {
              ssize_t r = read(0, buf, sizeof buf);
              if (r <= 0) break;
              ssize_t w = 0; while (w < r) { ssize_t x = send(s2, buf + w, r - w, 0); if (x <= 0) goto out; w += x; }
          }
      }
out:
      if (istty) tcsetattr(0, TCSANOW, &old);
      close(s2);
    }
    return 0;
}

static int c9_dispatch(int argc, char **argv) {
    const char *sub = argc ? argv[0] : "";
    if (!strcmp(sub, "ls"))
        return c9_list(engine_sock());
    if (!strcmp(sub, "save")) {
        char picked[256];
        const char *name;
        if (argc >= 2) {
            if (!valid_name(argv[1]))
                { fputs("Usage: 9container save <name>   (saves THIS container)\n", stderr); return 2; }
            name = argv[1];
        } else if (c9_pick_saved(picked, sizeof picked, "Save over")) {
            fputs("9container: nothing saved to overwrite — give a name: 9container save <name>\n", stderr);
            return 1;
        } else name = picked;
        return c9_save(engine_sock(), name);
    }
    if (!strcmp(sub, "saved"))
        return c9_saved();
    if (!strcmp(sub, "delete")) {
        char picked[256];
        const char *name;
        if (argc >= 2) {
            if (!valid_name(argv[1]))
                { fputs("Usage: 9container delete <name>\n", stderr); return 2; }
            name = argv[1];
        } else if (c9_pick_saved(picked, sizeof picked, "Delete")) {
            fputs("9container: no saved containers.\n", stderr);
            return 1;
        } else name = picked;
        return c9_delete(engine_sock(), name);
    }
    if (!strcmp(sub, "images") || !*sub) {
        puts("9container: the image menu lives on the host — run 9container in a host pane.");
        return 0;
    }
    if (!strcmp(sub, "open")) {
        char picked[256];
        const char *name;
        if (argc >= 2) {
            if (!valid_name(argv[1]))
                { fputs("Usage: 9container open <name>\n", stderr); return 2; }
            name = argv[1];
        } else if (c9_pick_saved(picked, sizeof picked, "Open")) {
            fputs("9container: no saved containers.\n", stderr);
            return 1;
        } else name = picked;
        return c9_open(engine_sock(), name);
    }
    if (!strcmp(sub, "pull") || !strcmp(sub, "install")) {
        fprintf(stderr, "9container: %s needs a host pane.\n", sub);
        return 1;
    }
    fprintf(stderr, "9container: containers cannot nest — open %s from a host pane.\n"
                    "Inside: 9container ls | save <n> | saved | delete <n>\n",
            sub);
    return 1;
}

int main(int argc, char **argv) {
    const char *name = base(argv[0]);
    int argi = 1;
    if (!strcmp(name, "9cmd")) {          /* 9cmd <name> [action] form */
        if (argc < 2)
            return usage("9cmd", (const struct act[]){{"<name>",0},{0,0}});
        name = argv[argi++];
    }
    if (!strcmp(name, "9container"))      /* engine ops via the host socket */
        return c9_dispatch(argc - argi, argv + argi);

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

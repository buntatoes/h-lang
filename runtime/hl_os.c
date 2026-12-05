#define _DEFAULT_SOURCE
#include "hl_runtime.h"

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

static int32_t mode_to_kind(mode_t mode) {
    mode_t fmt = mode & S_IFMT;
    if (fmt == S_IFREG) return 1;
    if (fmt == S_IFDIR) return 2;
    if (fmt == S_IFLNK) return 3;
    return 4;
}

int32_t hl_run_cmd(const char *cmd) {
    if (!cmd) return -1;
    int status = system(cmd);
    if (status == -1) return -1;
    if (WIFEXITED(status)) return (int32_t)WEXITSTATUS(status);
    if (WIFSIGNALED(status)) return 128 + (int32_t)WTERMSIG(status);
    return 128;
}

int32_t hl_file_exists(const char *path) {
    if (!path) return 0;
    return access(path, F_OK) == 0 ? 1 : 0;
}

int32_t hl_is_executable(const char *path) {
    if (!path) return 0;
    struct stat st;
    if (stat(path, &st) != 0) return 0;
    if (!S_ISREG(st.st_mode)) return 0;
    return access(path, X_OK) == 0 ? 1 : 0;
}

int32_t hl_path_kind(const char *path) {
    if (!path) return 0;
    struct stat st;
    if (stat(path, &st) != 0) return 0;
    return mode_to_kind(st.st_mode);
}

int32_t hl_lpath_kind(const char *path) {
    if (!path) return 0;
    struct stat st;
    if (lstat(path, &st) != 0) return 0;
    return mode_to_kind(st.st_mode);
}

int64_t hl_file_size(const char *path) {
    if (!path) return -1;
    struct stat st;
    if (stat(path, &st) != 0) return -1;
    return (int64_t)st.st_size;
}

int32_t hl_mkdir(const char *path, int32_t mode) {
    if (!path) return -1;
    return mkdir(path, (mode_t)mode) == 0 ? 0 : -1;
}

const char **hl_list_dir(const char *path, uint8_t **out_kinds, size_t *out_count) {
    if (!path) return NULL;
    DIR *d = opendir(path);
    if (!d) return NULL;

    size_t cap = 16;
    size_t count = 0;
    const char **names = (const char **)hl_gc_alloc(cap * sizeof(const char *));
    uint8_t *kinds = (uint8_t *)hl_gc_alloc_atomic(cap);
    size_t plen = strlen(path);

    struct dirent *ent;
    while ((ent = readdir(d)) != NULL) {
        const char *nm = ent->d_name;
        if (nm[0] == '.' && (nm[1] == '\0' || (nm[1] == '.' && nm[2] == '\0'))) {
            continue;
        }
        size_t nlen = strlen(nm);
        uint8_t k = 4;
#ifdef _DIRENT_HAVE_D_TYPE
        if (ent->d_type == DT_REG) {
            k = 1;
        } else if (ent->d_type == DT_DIR) {
            k = 2;
        } else if (ent->d_type == DT_LNK) {
            k = 3;
        } else if (ent->d_type == DT_UNKNOWN) {
            size_t flen = plen + 1 + nlen;
            char *full = (char *)malloc(flen + 1);
            if (full) {
                memcpy(full, path, plen);
                full[plen] = '/';
                memcpy(full + plen + 1, nm, nlen);
                full[flen] = '\0';
                int32_t lk = hl_lpath_kind(full);
                k = lk > 0 ? (uint8_t)lk : 4;
                free(full);
            }
        }
#else
        {
            size_t flen = plen + 1 + nlen;
            char *full = (char *)malloc(flen + 1);
            if (full) {
                memcpy(full, path, plen);
                full[plen] = '/';
                memcpy(full + plen + 1, nm, nlen);
                full[flen] = '\0';
                int32_t lk = hl_lpath_kind(full);
                k = lk > 0 ? (uint8_t)lk : 4;
                free(full);
            }
        }
#endif
        if (count >= cap) {
            size_t new_cap = cap * 2;
            const char **new_names = (const char **)hl_gc_alloc(new_cap * sizeof(const char *));
            uint8_t *new_kinds = (uint8_t *)hl_gc_alloc_atomic(new_cap);
            memcpy(new_names, names, count * sizeof(const char *));
            memcpy(new_kinds, kinds, count);
            names = new_names;
            kinds = new_kinds;
            cap = new_cap;
        }
        names[count] = hl_str_from_bytes(nm, nlen);
        kinds[count] = k;
        count += 1;
    }
    closedir(d);

    if (out_kinds) *out_kinds = kinds;
    if (out_count) *out_count = count;
    return names;
}

static char **build_exec_argv(const char *prog, const char *const *args, size_t argc) {
    char **exec_argv = (char **)malloc((argc + 2) * sizeof(char *));
    if (!exec_argv) return NULL;
    exec_argv[0] = (char *)prog;
    for (size_t i = 0; i < argc; i++) {
        exec_argv[i + 1] = (char *)((args && args[i]) ? args[i] : "");
    }
    exec_argv[argc + 1] = NULL;
    return exec_argv;
}

static int32_t read_exec_errno(int fd) {
    int32_t child_err = 0;
    uint8_t *p = (uint8_t *)&child_err;
    size_t got = 0;
    while (got < sizeof(child_err)) {
        ssize_t n = read(fd, p + got, sizeof(child_err) - got);
        if (n > 0) {
            got += (size_t)n;
        } else if (n == 0) {
            break;
        } else if (errno != EINTR) {
            break;
        }
    }
    if (got == sizeof(child_err) && child_err > 0) {
        return child_err;
    }
    return 0;
}

static void write_exec_errno(int fd, int32_t err) {
    const uint8_t *p = (const uint8_t *)&err;
    size_t sent = 0;
    while (sent < sizeof(err)) {
        ssize_t n = write(fd, p + sent, sizeof(err) - sent);
        if (n > 0) {
            sent += (size_t)n;
        } else if (n < 0 && errno == EINTR) {
            continue;
        } else {
            break;
        }
    }
}

int32_t hl_wait_pid(int32_t pid, int32_t *out_status) {
    if (pid <= 0) return -1;
    int raw = 0;
    pid_t r;
    do {
        r = waitpid((pid_t)pid, &raw, 0);
    } while (r < 0 && errno == EINTR);
    if (r < 0) return -1;

    int32_t code = 128;
    if (WIFEXITED(raw)) {
        code = (int32_t)WEXITSTATUS(raw);
    } else if (WIFSIGNALED(raw)) {
        code = 128 + (int32_t)WTERMSIG(raw);
    }
    if (out_status) *out_status = code;
    return 0;
}

int32_t hl_kill_pid(int32_t pid, int32_t sig) {
    if (pid <= 0) return -1;
    return kill((pid_t)pid, sig) == 0 ? 0 : -1;
}

int32_t hl_spawn_argv(const char *prog, const char *const *args, size_t argc) {
    if (!prog || prog[0] == '\0') return -EINVAL;

    char **exec_argv = build_exec_argv(prog, args, argc);
    if (!exec_argv) return -ENOMEM;

    int err_pipe[2];
    if (pipe(err_pipe) != 0) {
        int e = errno;
        free(exec_argv);
        return -(e > 0 ? e : EIO);
    }
    (void)fcntl(err_pipe[1], F_SETFD, FD_CLOEXEC);

    fflush(NULL);
    pid_t pid = fork();
    if (pid < 0) {
        int e = errno;
        close(err_pipe[0]);
        close(err_pipe[1]);
        free(exec_argv);
        return -(e > 0 ? e : EAGAIN);
    }

    if (pid == 0) {
        close(err_pipe[0]);
        execvp(prog, exec_argv);
        int32_t e = errno > 0 ? errno : ENOENT;
        write_exec_errno(err_pipe[1], e);
        close(err_pipe[1]);
        _exit(127);
    }

    free(exec_argv);
    close(err_pipe[1]);
    int32_t child_err = read_exec_errno(err_pipe[0]);
    close(err_pipe[0]);

    if (child_err > 0) {
        int32_t ignored = 0;
        (void)hl_wait_pid((int32_t)pid, &ignored);
        return -child_err;
    }
    return (int32_t)pid;
}

typedef struct HlByteBuf {
    uint8_t *data;
    size_t len;
    size_t cap;
} HlByteBuf;

static int buf_append(HlByteBuf *b, const uint8_t *src, size_t n) {
    if (n == 0) return 0;
    if (b->len + n > b->cap) {
        size_t new_cap = b->cap == 0 ? 4096 : b->cap * 2;
        while (new_cap < b->len + n) {
            new_cap *= 2;
        }
        uint8_t *nd = (uint8_t *)realloc(b->data, new_cap);
        if (!nd) return -1;
        b->data = nd;
        b->cap = new_cap;
    }
    memcpy(b->data + b->len, src, n);
    b->len += n;
    return 0;
}

int32_t hl_capture_argv(
    const char *prog,
    const char *const *args,
    size_t argc,
    const char **out_stdout,
    size_t *out_stdout_len,
    const char **out_stderr,
    size_t *out_stderr_len,
    int32_t *out_status
) {
    if (out_stdout) *out_stdout = "";
    if (out_stdout_len) *out_stdout_len = 0;
    if (out_stderr) *out_stderr = "";
    if (out_stderr_len) *out_stderr_len = 0;
    if (out_status) *out_status = -1;

    if (!prog || prog[0] == '\0') return -EINVAL;

    char **exec_argv = build_exec_argv(prog, args, argc);
    if (!exec_argv) return -ENOMEM;

    int out_pipe[2] = { -1, -1 };
    int err_pipe[2] = { -1, -1 };
    int exec_pipe[2] = { -1, -1 };

    if (pipe(out_pipe) != 0 || pipe(err_pipe) != 0 || pipe(exec_pipe) != 0) {
        int e = errno;
        if (out_pipe[0] >= 0) close(out_pipe[0]);
        if (out_pipe[1] >= 0) close(out_pipe[1]);
        if (err_pipe[0] >= 0) close(err_pipe[0]);
        if (err_pipe[1] >= 0) close(err_pipe[1]);
        if (exec_pipe[0] >= 0) close(exec_pipe[0]);
        if (exec_pipe[1] >= 0) close(exec_pipe[1]);
        free(exec_argv);
        return -(e > 0 ? e : EIO);
    }
    (void)fcntl(exec_pipe[1], F_SETFD, FD_CLOEXEC);

    fflush(NULL);
    pid_t pid = fork();
    if (pid < 0) {
        int e = errno;
        close(out_pipe[0]);
        close(out_pipe[1]);
        close(err_pipe[0]);
        close(err_pipe[1]);
        close(exec_pipe[0]);
        close(exec_pipe[1]);
        free(exec_argv);
        return -(e > 0 ? e : EAGAIN);
    }

    if (pid == 0) {
        close(out_pipe[0]);
        close(err_pipe[0]);
        close(exec_pipe[0]);
        (void)dup2(out_pipe[1], STDOUT_FILENO);
        (void)dup2(err_pipe[1], STDERR_FILENO);
        close(out_pipe[1]);
        close(err_pipe[1]);

        execvp(prog, exec_argv);
        int32_t e = errno > 0 ? errno : ENOENT;
        write_exec_errno(exec_pipe[1], e);
        close(exec_pipe[1]);
        _exit(127);
    }

    free(exec_argv);
    close(out_pipe[1]);
    close(err_pipe[1]);
    close(exec_pipe[1]);

    int32_t child_err = read_exec_errno(exec_pipe[0]);
    close(exec_pipe[0]);
    if (child_err > 0) {
        close(out_pipe[0]);
        close(err_pipe[0]);
        int32_t ignored = 0;
        (void)hl_wait_pid((int32_t)pid, &ignored);
        return -child_err;
    }

    HlByteBuf obuf = { NULL, 0, 0 };
    HlByteBuf ebuf = { NULL, 0, 0 };
    int out_open = 1;
    int err_open = 1;
    uint8_t chunk[4096];

    while (out_open || err_open) {
        struct pollfd pfds[2];
        pfds[0].fd = out_open ? out_pipe[0] : -1;
        pfds[0].events = POLLIN;
        pfds[0].revents = 0;
        pfds[1].fd = err_open ? err_pipe[0] : -1;
        pfds[1].events = POLLIN;
        pfds[1].revents = 0;

        int pr = poll(pfds, 2, -1);
        if (pr < 0) {
            if (errno == EINTR) continue;
            break;
        }

        if (out_open && (pfds[0].revents & (POLLIN | POLLHUP | POLLERR | POLLNVAL))) {
            ssize_t n = read(out_pipe[0], chunk, sizeof(chunk));
            if (n > 0) {
                (void)buf_append(&obuf, chunk, (size_t)n);
            } else if (n == 0 || errno != EINTR) {
                close(out_pipe[0]);
                out_open = 0;
            }
        }
        if (err_open && (pfds[1].revents & (POLLIN | POLLHUP | POLLERR | POLLNVAL))) {
            ssize_t n = read(err_pipe[0], chunk, sizeof(chunk));
            if (n > 0) {
                (void)buf_append(&ebuf, chunk, (size_t)n);
            } else if (n == 0 || errno != EINTR) {
                close(err_pipe[0]);
                err_open = 0;
            }
        }
    }

    if (out_open) close(out_pipe[0]);
    if (err_open) close(err_pipe[0]);

    int32_t status_code = 0;
    int32_t wrc = hl_wait_pid((int32_t)pid, &status_code);

    const char *out_s = hl_str_from_bytes((const char *)obuf.data, obuf.len);
    const char *err_s = hl_str_from_bytes((const char *)ebuf.data, ebuf.len);
    free(obuf.data);
    free(ebuf.data);

    if (out_stdout) *out_stdout = out_s;
    if (out_stdout_len) *out_stdout_len = obuf.len;
    if (out_stderr) *out_stderr = err_s;
    if (out_stderr_len) *out_stderr_len = ebuf.len;
    if (out_status) *out_status = status_code;
    return wrc == 0 ? 0 : -EIO;
}

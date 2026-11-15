#include "CSafeFS.h"
#include <sys/stat.h>
#include <sys/attr.h>
#include <sys/wait.h>
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

// Only SafeFS.c is compiled with wrapper macros. This file calls real syscalls.
// No SMB session, authentication, mount, user model, or production state is used.
static int rename_error, sync_error, rename_calls, fallback_calls, capability_mode;
static int root;
#define REQUIRE(x) do { if (!(x)) { fprintf(stderr, "FAIL line %d: %s (errno=%d)\n", __LINE__, #x, errno); exit(1); } } while (0)

int contract_renameatx_np(int a, const char *from, int b, const char *to, unsigned flags) {
    rename_calls++;
    REQUIRE(flags == RENAME_EXCL);
    if (rename_error) { errno = rename_error; return -1; }
    return renameatx_np(a, from, b, to, flags);
}
int contract_rename(const char *a, const char *b) {
    (void)a; (void)b; fallback_calls++; errno = EIO; return -1;
}
int contract_renameat(int a, const char *b, int c, const char *d) {
    (void)a; (void)b; (void)c; (void)d; fallback_calls++; errno = EIO; return -1;
}
int contract_renamex_np(const char *a, const char *b, unsigned flags) {
    (void)a; (void)b; (void)flags; fallback_calls++; errno = EIO; return -1;
}
int contract_fsync(int fd) {
    if (sync_error) { errno = sync_error; return -1; }
    return fsync(fd);
}
int contract_fgetattrlist(int fd, void *request, void *buffer, size_t size, unsigned long flags) {
    if (!capability_mode) return fgetattrlist(fd, request, buffer, size, flags);
    if (capability_mode == 1) { errno = EIO; return -1; }
    struct { uint32_t length; vol_capabilities_attr_t value; } result = {0};
    REQUIRE(size == sizeof(result));
    result.length = sizeof(result);
    if (capability_mode != 2) result.value.valid[VOL_CAPABILITIES_INTERFACES] = VOL_CAP_INT_RENAME_EXCL;
    if (capability_mode >= 4) result.value.capabilities[VOL_CAPABILITIES_INTERFACES] = VOL_CAP_INT_RENAME_EXCL;
    if (capability_mode == 4) result.length--;
    memcpy(buffer, &result, sizeof(result));
    return 0;
}
static void write_text(const char *path, const char *value) {
    int fd = openat(root, path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
    REQUIRE(fd >= 0);
    REQUIRE(write(fd, value, strlen(value)) == (ssize_t)strlen(value));
    REQUIRE(close(fd) == 0);
}
static void expect_text(const char *path, const char *value) {
    char data[128] = {0};
    int fd = openat(root, path, O_RDONLY | O_NOFOLLOW);
    REQUIRE(fd >= 0);
    ssize_t n = read(fd, data, sizeof(data));
    REQUIRE(n == (ssize_t)strlen(value));
    REQUIRE(memcmp(data, value, (size_t)n) == 0);
    REQUIRE(close(fd) == 0);
}
static MSStat stamp(const char *path) {
    MSStat result; REQUIRE(ms_stat(root, path, &result) == 0); return result;
}
static void expect_same(const char *path, MSStat before) {
    MSStat after = stamp(path);
    REQUIRE(before.device == after.device && before.inode == after.inode);
    REQUIRE(before.mode == after.mode && before.size == after.size);
    REQUIRE(before.seconds == after.seconds && before.nanos == after.nanos);
}
static void expect_absent(const char *path) {
    MSStat unused; REQUIRE(ms_stat(root, path, &unused) < 0 && errno == ENOENT);
}
static void payload(const char *name, const char *text) {
    char member[256];
    REQUIRE(mkdirat(root, name, 0700) == 0);
    snprintf(member, sizeof(member), "%s/member", name); write_text(member, text);
}
static void unsupported(int is_directory) {
    const char *source = is_directory ? "unsupported-dir" : "unsupported-file";
    const char *target = is_directory ? "unsupported-dir-final" : "unsupported-file-final";
    if (is_directory) payload(source, "original"); else write_text(source, "original");
    MSStat before = stamp(source);
    rename_error = ENOTSUP; rename_calls = fallback_calls = 0;
    REQUIRE(ms_rename(root, source, root, target) == -1 && errno == ENOTSUP);
    REQUIRE(rename_calls == 1 && fallback_calls == 0);
    expect_same(source, before); expect_absent(target);
    expect_text(is_directory ? "unsupported-dir/member" : source, "original");
    rename_error = 0;
    printf("{\"case\":\"ENOTSUP_%s_no_fallback\",\"status\":\"PASS\"}\n", is_directory ? "directory" : "file");
}
static void capability_results(void) {
    const char *names[] = {"", "query_error", "unreported_bit", "explicitly_unsupported", "malformed_response", "explicitly_supported"};
    for (int mode = 1; mode <= 5; mode++) {
        capability_mode = mode;
        int result = ms_exclusive_rename_capability(root);
        REQUIRE(result == (mode == 5 ? 1 : (mode == 3 ? 0 : -1)));
        if (mode == 1) REQUIRE(errno == EIO);
        if (mode == 2 || mode == 4) REQUIRE(errno == ENOTSUP);
        printf("{\"case\":\"capability_%s\",\"support_result\":%d,\"status\":\"PASS\"}\n", names[mode], result);
    }
    capability_mode = 0;
}
static void conflict(int kind) {
    char source[64], target[64], child[96];
    snprintf(source, sizeof(source), "conflict-source-%d", kind);
    snprintf(target, sizeof(target), "conflict-final-%d", kind);
    payload(source, "source"); MSStat source_before = stamp(source);
    // This is the preflight observation; another process wins before publish.
    expect_absent(target);
    pid_t pid = fork(); REQUIRE(pid >= 0);
    if (pid == 0) {
        if (kind <= 1) {
            REQUIRE(mkdirat(root, target, 0700) == 0);
            if (kind == 1) { snprintf(child, sizeof(child), "%s/foreign", target); write_text(child, "foreign"); }
        } else if (kind == 2) write_text(target, "foreign");
        else REQUIRE(symlinkat(source, root, target) == 0);
        _exit(0);
    }
    int status; REQUIRE(waitpid(pid, &status, 0) == pid && WIFEXITED(status) && WEXITSTATUS(status) == 0);
    MSStat target_before = stamp(target);
    rename_calls = fallback_calls = 0;
    REQUIRE(ms_rename(root, source, root, target) == -1);
    REQUIRE(rename_calls == 1 && fallback_calls == 0);
    expect_same(source, source_before); expect_same(target, target_before);
    snprintf(child, sizeof(child), "%s/member", source); expect_text(child, "source");
    if (kind == 1) { snprintf(child, sizeof(child), "%s/foreign", target); expect_text(child, "foreign"); }
    if (kind == 2) expect_text(target, "foreign");
    if (kind == 3) {
        char link[96] = {0}; ssize_t n = readlinkat(root, target, link, sizeof(link));
        REQUIRE(n == (ssize_t)strlen(source) && !memcmp(link, source, (size_t)n));
    }
    const char *names[] = {"empty_directory", "nonempty_directory", "file", "symlink"};
    printf("{\"case\":\"late_conflict_%s_preserved\",\"status\":\"PASS\"}\n", names[kind]);
}
static void concurrent_publish(void) {
    enum { count = 16 }; pid_t children[count]; int gate[2];
    REQUIRE(pipe(gate) == 0); expect_absent("race-final");
    for (int i = 0; i < count; i++) {
        char name[64], value[32]; snprintf(name, sizeof(name), "race-payload-%d", i);
        snprintf(value, sizeof(value), "contender-%d", i); payload(name, value);
        children[i] = fork(); REQUIRE(children[i] >= 0);
        if (children[i] == 0) {
            close(gate[1]); char token; REQUIRE(read(gate[0], &token, 1) == 1); close(gate[0]);
            int result = ms_rename(root, name, root, "race-final");
            _exit(result == 0 ? 0 : (errno == EEXIST ? 10 : 20));
        }
    }
    close(gate[0]); const char tokens[count] = {0}; REQUIRE(write(gate[1], tokens, sizeof(tokens)) == sizeof(tokens)); close(gate[1]);
    int winners = 0, winner = -1;
    for (int i = 0; i < count; i++) {
        int status; REQUIRE(waitpid(children[i], &status, 0) == children[i] && WIFEXITED(status));
        REQUIRE(WEXITSTATUS(status) == 0 || WEXITSTATUS(status) == 10);
        if (WEXITSTATUS(status) == 0) { winners++; winner = i; }
    }
    REQUIRE(winners == 1);
    for (int i = 0; i < count; i++) {
        char name[64], member[96], value[32]; snprintf(name, sizeof(name), "race-payload-%d", i);
        snprintf(value, sizeof(value), "contender-%d", i);
        if (i == winner) { expect_absent(name); expect_text("race-final/member", value); }
        else { snprintf(member, sizeof(member), "%s/member", name); expect_text(member, value); }
    }
    printf("{\"case\":\"concurrent_publish\",\"contenders\":16,\"winners\":1,\"losers_preserved\":15,\"status\":\"PASS\"}\n");
}
static void ambiguous_sync_failure(void) {
    payload("sync-source", "complete"); MSStat before = stamp("sync-source");
    sync_error = EIO;
    REQUIRE(ms_rename(root, "sync-source", root, "sync-final") == -1 && errno == EIO);
    sync_error = 0;
    // A failed wrapper result does not prove that the rename failed. Recovery
    // must reconcile identities/content before any cleanup or cancellation.
    expect_absent("sync-source"); expect_same("sync-final", before); expect_text("sync-final/member", "complete");
    printf("{\"case\":\"post_rename_fsync_error_requires_reconciliation\",\"status\":\"PASS\"}\n");
}
int main(int argc, char **argv) {
    REQUIRE(argc == 2); root = ms_root(argv[1]); REQUIRE(root >= 0);
    MSVolume volume; REQUIRE(ms_volume(root, &volume) == 0);
    if (strcmp(volume.type, "apfs")) { fprintf(stderr, "NOT TESTED: fixture must be on APFS\n"); return 77; }
    capability_results(); unsupported(1); unsupported(0);
    for (int i = 0; i < 4; i++) conflict(i);
    concurrent_publish(); ambiguous_sync_failure();
    REQUIRE(close(root) == 0);
    return 0;
}

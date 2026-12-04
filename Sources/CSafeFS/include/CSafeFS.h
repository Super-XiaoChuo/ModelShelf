#ifndef M_S_F_S
#define M_S_F_S
#include <stdint.h>
#include <stddef.h>
typedef struct { uint64_t device, inode, size; int64_t seconds, nanos; uint32_t mode, links; } MSStat;
typedef struct { char type[32], source[1024], mount[1024]; uint64_t available, total; } MSVolume;
int ms_root(const char *path);
int ms_open(int root, const char *path, int writing, int exclusive);
int ms_directory(int root, const char *path, int create);
int ms_stat(int root, const char *path, MSStat *result);
int ms_fstat(int fd, MSStat *result);
int ms_volume(int fd, MSVolume *result);
// The 16-byte UUID of the volume holding fd (any folder on it, not only its
// root). -1 when the volume has none: smbfs fails with EINVAL; an all-zero
// reply gives ENOTSUP.
int ms_volume_uuid(int fd, unsigned char result[16]);
// 1 supported, 0 explicitly unsupported, -1 unknown/error (errno set).
int ms_exclusive_rename_capability(int fd);
int ms_mkdir(int root, const char *path);
int ms_rename(int src, const char *from, int dst, const char *to);
// Exclusive directory creation: fails with EEXIST when anything has the name.
int ms_mkdir_exclusive(int root, const char *path);
// Rename into a directory owned by the calling task. Uses RENAME_EXCL when the
// volume has it (and allow_exclusive != 0); otherwise verifies the destination
// name is absent and uses plain rename. Only for task-owned destinations.
int ms_rename_owned(int src, const char *from, int dst, const char *to, int allow_exclusive);
// Regular files only. Without RENAME_EXCL the destination name is first claimed
// with O_CREAT|O_EXCL, then the caller's own empty claim is replaced.
int ms_rename_claiming_file(int src, const char *from, int dst, const char *to, int allow_exclusive);
int ms_unlink(int root, const char *path, int directory);
int ms_time(int fd, int64_t seconds, int64_t nanos);
int ms_time_path(int root, const char *path, int64_t seconds, int64_t nanos);
int ms_sync(int fd);
int ms_has_ancestor(int fd, uint64_t device, uint64_t inode);
#endif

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
// 1 supported, 0 explicitly unsupported, -1 unknown/error (errno set).
int ms_exclusive_rename_capability(int fd);
int ms_mkdir(int root, const char *path);
int ms_rename(int src, const char *from, int dst, const char *to);
int ms_unlink(int root, const char *path, int directory);
int ms_time(int fd, int64_t seconds, int64_t nanos);
int ms_sync(int fd);
int ms_has_ancestor(int fd, uint64_t device, uint64_t inode);
#endif

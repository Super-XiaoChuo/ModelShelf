#include "CSafeFS.h"
#include <sys/stat.h>
#include <sys/mount.h>
#include <sys/attr.h>
#include <stdio.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <string.h>
#include <stdlib.h>
#include <limits.h>

static int component(const char *s) { return *s && strcmp(s,".") && strcmp(s,".."); }
int ms_root(const char *path) {
    if (*path != '/') { errno = EINVAL; return -1; }
    int fd = open("/", O_RDONLY|O_DIRECTORY|O_CLOEXEC);
    char *copy = strdup(path), *save = NULL;
    for(char *p=strtok_r(copy,"/",&save); p; p=strtok_r(NULL,"/",&save)) {
        if (!component(p)) { close(fd); free(copy); errno=EINVAL; return -1; }
        int next=openat(fd,p,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
        int err=errno; close(fd); fd=next;
        if(fd<0) { free(copy); errno=err; return -1; }
    }
    free(copy); return fd;
}
int ms_directory(int root,const char *path,int create) {
    // dup shares the directory stream offset with root. Each enumeration must
    // start with an independent open description, including the root itself.
    if (!*path) return openat(root,".",O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
    if (*path=='/') {errno=EINVAL; return -1;}
    char *copy=strdup(path), *save=NULL;
    int fd=dup(root);
    for(char *p=strtok_r(copy,"/",&save); p; p=strtok_r(NULL,"/",&save)) {
        if(!component(p)) {close(fd); free(copy); errno=EINVAL; return -1;}
        if(create && mkdirat(fd,p,0700)<0 && errno!=EEXIST) {int e=errno; close(fd); free(copy); errno=e; return -1;}
        int n=openat(fd,p,O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC),e=errno;
        close(fd); fd=n;
        if(fd<0) {free(copy); errno=e; return -1;}
    }
    free(copy);return fd;
}
static int parent(int root,const char *path,char *leaf) {
    if(!*path || *path=='/' || strlen(path)>=PATH_MAX) {errno=EINVAL;return -1;}
    char copy[PATH_MAX];strcpy(copy,path);
    char *slash=strrchr(copy,'/');
    strcpy(leaf,slash?slash+1:copy);
    if(!component(leaf)) {errno=EINVAL;return -1;}
    if(slash) *slash=0;
    return ms_directory(root,slash?copy:"",0);
}
int ms_open(int root,const char *path,int writing,int exclusive) {
    char leaf[PATH_MAX];int p=parent(root,path,leaf);if(p<0)return -1;
    int flags=O_CLOEXEC|O_NOFOLLOW|O_NONBLOCK|(writing?(O_WRONLY|O_CREAT|(exclusive?O_EXCL:O_TRUNC)):O_RDONLY);
    int fd=openat(p,leaf,flags,0600),e=errno;close(p);
    if(fd>=0) {struct stat s;if(fstat(fd,&s)<0 || !S_ISREG(s.st_mode)) {close(fd);errno=EINVAL;return -1;}}
    errno=e;return fd;
}
static void fill(struct stat *s,MSStat *r) {
    r->device=s->st_dev;r->inode=s->st_ino;r->size=s->st_size;r->seconds=s->st_mtimespec.tv_sec;
    r->nanos=s->st_mtimespec.tv_nsec;r->mode=s->st_mode;r->links=s->st_nlink;
}
int ms_stat(int root,const char *path,MSStat *r) {
    struct stat s;if(!*path){if(fstat(root,&s))return -1;fill(&s,r);return 0;}
    char leaf[PATH_MAX];int p=parent(root,path,leaf);if(p<0)return -1;
    int v=fstatat(p,leaf,&s,AT_SYMLINK_NOFOLLOW),e=errno;close(p);errno=e;if(!v)fill(&s,r);return v;
}
int ms_fstat(int fd,MSStat *r){struct stat s;int v=fstat(fd,&s);if(!v)fill(&s,r);return v;}
int ms_volume(int fd,MSVolume *r){struct statfs s;if(fstatfs(fd,&s))return -1;
    strlcpy(r->type,s.f_fstypename,sizeof(r->type));strlcpy(r->source,s.f_mntfromname,sizeof(r->source));strlcpy(r->mount,s.f_mntonname,sizeof(r->mount));
    r->available=s.f_bavail*(uint64_t)s.f_bsize;r->total=s.f_blocks*(uint64_t)s.f_bsize;return 0;}
int ms_volume_uuid(int fd, unsigned char out[16]) {
    struct attrlist request = {0};
    request.bitmapcount = ATTR_BIT_MAP_COUNT;
    request.volattr = ATTR_VOL_INFO | ATTR_VOL_UUID;
    struct { uint32_t length; unsigned char uuid[16]; } result = {0};
    if (fgetattrlist(fd, &request, &result, sizeof(result), 0) < 0) return -1;
    static const unsigned char zero[16] = {0};
    if (result.length != sizeof(result) || !memcmp(result.uuid, zero, 16)) { errno = ENOTSUP; return -1; }
    memcpy(out, result.uuid, 16);
    return 0;
}
int ms_mkdir(int root,const char *path){int fd=ms_directory(root,path,1);if(fd<0)return -1;close(fd);return 0;}
int ms_exclusive_rename_capability(int fd) {
    struct attrlist request = {0};
    request.bitmapcount = ATTR_BIT_MAP_COUNT;
    request.volattr = ATTR_VOL_INFO | ATTR_VOL_CAPABILITIES;
    struct { uint32_t length; vol_capabilities_attr_t value; } result = {0};
    if (fgetattrlist(fd, &request, &result, sizeof(result), 0) < 0) return -1;
    if (result.length != sizeof(result) ||
        !(result.value.valid[VOL_CAPABILITIES_INTERFACES] & VOL_CAP_INT_RENAME_EXCL)) {
        errno = ENOTSUP; return -1;
    }
    return !!(result.value.capabilities[VOL_CAPABILITIES_INTERFACES] & VOL_CAP_INT_RENAME_EXCL);
}
int ms_rename(int src,const char *from,int dst,const char *to){
    char a[PATH_MAX],b[PATH_MAX];int x=parent(src,from,a);if(x<0)return -1;
    int y=parent(dst,to,b);if(y<0){int e=errno;close(x);errno=e;return -1;}
    int r=renameatx_np(x,a,y,b,RENAME_EXCL),e=errno;
    if(!r && fsync(x)<0){r=-1;e=errno;}
    if(!r && fsync(y)<0){r=-1;e=errno;}
    close(x);close(y);errno=e;return r;
}
int ms_mkdir_exclusive(int root,const char *path){
    char l[PATH_MAX];int p=parent(root,path,l);if(p<0)return -1;
    int r=mkdirat(p,l,0700),e=errno;
    if(!r && fsync(p)<0){r=-1;e=errno;}
    close(p);errno=e;return r;
}
static int finish_rename(int x,int y,int r,int e){
    if(!r && fsync(x)<0){r=-1;e=errno;}
    if(!r && fsync(y)<0){r=-1;e=errno;}
    close(x);close(y);errno=e;return r;
}
static int exclusive_unavailable(int e){return e==ENOTSUP||e==EINVAL;}
int ms_rename_owned(int src,const char *from,int dst,const char *to,int allow_exclusive){
    char a[PATH_MAX],b[PATH_MAX];int x=parent(src,from,a);if(x<0)return -1;
    int y=parent(dst,to,b);if(y<0){int e=errno;close(x);errno=e;return -1;}
    int r=-1,e=ENOTSUP;
    if(allow_exclusive){r=renameatx_np(x,a,y,b,RENAME_EXCL);e=errno;}
    if(r<0 && exclusive_unavailable(e)){
        struct stat s;
        if(fstatat(y,b,&s,AT_SYMLINK_NOFOLLOW)==0){r=-1;e=EEXIST;}
        else if(errno!=ENOENT){r=-1;e=errno;}
        else {r=renameat(x,a,y,b);e=errno;}
    }
    return finish_rename(x,y,r,e);
}
int ms_rename_claiming_file(int src,const char *from,int dst,const char *to,int allow_exclusive){
    char a[PATH_MAX],b[PATH_MAX];int x=parent(src,from,a);if(x<0)return -1;
    int y=parent(dst,to,b);if(y<0){int e=errno;close(x);errno=e;return -1;}
    int r=-1,e=ENOTSUP;
    if(allow_exclusive){r=renameatx_np(x,a,y,b,RENAME_EXCL);e=errno;}
    if(r<0 && exclusive_unavailable(e)){
        struct stat from_stat,claim,now;
        if(fstatat(x,a,&from_stat,AT_SYMLINK_NOFOLLOW)<0){e=errno;return finish_rename(x,y,-1,e);}
        if(!S_ISREG(from_stat.st_mode)){return finish_rename(x,y,-1,EINVAL);}
        int c=openat(y,b,O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW|O_CLOEXEC,0600);
        if(c<0){e=errno;return finish_rename(x,y,-1,e);}
        if(fstat(c,&claim)<0){e=errno;close(c);return finish_rename(x,y,-1,e);}
        close(c);
        // Replace only the empty claim this call created.
        if(fstatat(y,b,&now,AT_SYMLINK_NOFOLLOW)<0 || now.st_ino!=claim.st_ino || now.st_size!=0 || !S_ISREG(now.st_mode)){
            return finish_rename(x,y,-1,EBUSY);
        }
        r=renameat(x,a,y,b);e=errno;
        if(r<0){
            int saved=e;
            if(fstatat(y,b,&now,AT_SYMLINK_NOFOLLOW)==0 && now.st_ino==claim.st_ino && now.st_size==0) unlinkat(y,b,0);
            e=saved;
        }
    }
    return finish_rename(x,y,r,e);
}
int ms_unlink(int root,const char *path,int directory){char l[PATH_MAX];int p=parent(root,path,l);if(p<0)return -1;
    int r=unlinkat(p,l,directory?AT_REMOVEDIR:0),e=errno;
    if(!r && fsync(p)<0){r=-1;e=errno;}close(p);errno=e;return r;}
int ms_time(int fd,int64_t seconds,int64_t nanos){struct timespec t[2]={{0,UTIME_OMIT},{seconds,nanos}};return futimens(fd,t);}
int ms_time_path(int root,const char *path,int64_t seconds,int64_t nanos){
    char l[PATH_MAX];int p=parent(root,path,l);if(p<0)return -1;
    struct timespec t[2]={{0,UTIME_OMIT},{seconds,nanos}};
    int r=utimensat(p,l,t,AT_SYMLINK_NOFOLLOW),e=errno;close(p);errno=e;return r;
}
int ms_sync(int fd){return fsync(fd);}
int ms_has_ancestor(int root, uint64_t device, uint64_t inode) {
    int current=dup(root); if(current<0)return -1;
    for(int depth=0; depth<4096; depth++) {
        struct stat s,p; if(fstat(current,&s)<0){int e=errno;close(current);errno=e;return -1;}
        if((uint64_t)s.st_dev==device && (uint64_t)s.st_ino==inode){close(current);return 1;}
        int next=openat(current,"..",O_RDONLY|O_DIRECTORY|O_NOFOLLOW|O_CLOEXEC);
        if(next<0){int e=errno;close(current);errno=e;return -1;}
        if(fstat(next,&p)<0){int e=errno;close(current);close(next);errno=e;return -1;}
        close(current);current=next;
        if(s.st_dev==p.st_dev && s.st_ino==p.st_ino){close(current);return 0;}
    }
    close(current);errno=ELOOP;return -1;
}

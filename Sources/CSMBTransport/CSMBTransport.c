#include "CSMBTransport.h"
#include <errno.h>
#include <limits.h>
#include <poll.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <smb2/smb2.h>
#include <smb2/libsmb2.h>
#include <smb2/libsmb2-raw.h>
#include <smb2/smb2-errors.h>

struct ms_smb_connection { struct smb2_context *ctx; uint8_t guid[16]; };
struct ms_smb_handle { ms_smb_connection *connection; smb2_file_id wire_id; ms_smb_entry entry; };
struct reply {
    bool done, received;
    uint32_t status;
    int local_error;
    unsigned kind;
    struct smb2_create_reply create;
    uint64_t internal_id;
    struct smb2_file_all_info all;
    uint32_t volume_serial, count;
};
enum { REPLY_STATUS, REPLY_CREATE, REPLY_INTERNAL, REPLY_VOLUME, REPLY_ALL, REPLY_READ, REPLY_WRITE };

static int fail(ms_smb_error *e, int code, const char *message) {
    if (e) { memset(e, 0, sizeof(*e)); e->code = code; snprintf(e->message, sizeof(e->message), "%s", message); }
    return code;
}
static void clear_error(ms_smb_error *e) { if (e) memset(e, 0, sizeof(*e)); }
static bool nonzero(const uint8_t *p, size_t n) { for (size_t i=0;i<n;i++) if(p[i]) return true; return false; }
static uint64_t get64(const uint8_t *p) { uint64_t n=0; for(unsigned i=0;i<8;i++) n|=(uint64_t)p[i]<<(8*i); return n; }
static bool safe_path(const char *p, bool allow_root) {
    if (!p || strlen(p)>32760) return false;
    if (!*p) return allow_root;
    if (*p=='/' || *p=='\\') return false;
    const char *start=p;
    for (;;) {
        unsigned char c=(unsigned char)*p;
        if(c=='\\' || c==':' || c=='*' || c=='?' || (c && c<32)) return false;
        if (!c || c=='/') {
            size_t n=(size_t)(p-start);
            if (!n || (n==1 && start[0]=='.') || (n==2 && start[0]=='.'&&start[1]=='.')) return false;
            if (!c) break;
            start=p+1;
        }
        p++;
    }
    return true;
}
static bool connected(ms_smb_connection *c, ms_smb_error *e) {
    if (!c || !c->ctx) { fail(e,-ENOTCONN,"SMB connection unavailable; reconnect and reconcile required"); return false; }
    return true;
}
static uint64_t monotonic_millis(void) {
    struct timespec t; clock_gettime(CLOCK_MONOTONIC,&t);
    return (uint64_t)t.tv_sec*1000+(uint64_t)t.tv_nsec/1000000;
}
static void callback(struct smb2_context *ctx, int status, void *data, void *opaque) {
    struct reply *r=opaque;
    if(r->done) return;
    r->done=true; r->status=(uint32_t)status;
    /* libsmb2 synthesizes IO_TIMEOUT/SHUTDOWN callbacks without a wire reply.
     * Never mistake those for a server rejection of a mutating request. */
    if((uint32_t)status==SMB2_STATUS_IO_TIMEOUT ||
       (uint32_t)status==SMB2_STATUS_SHUTDOWN ||
       (uint32_t)status==SMB2_STATUS_CANCELLED) {
        r->received=false; r->local_error=-ETIMEDOUT; return;
    }
    r->received=(status==0 || (uint32_t)status>=0x80000000u) && !(status<0 && status>-4096);
    if (!r->received) { r->local_error=status<0?status:-EIO; return; }
    if (status) return;
    if(r->kind==REPLY_CREATE) { if(data) r->create=*(struct smb2_create_reply *)data; else r->local_error=-EPROTO; }
    else if(r->kind==REPLY_READ) { if(data) r->count=((struct smb2_read_reply *)data)->data_length; else r->local_error=-EPROTO; }
    else if(r->kind==REPLY_WRITE) { if(data) r->count=((struct smb2_write_reply *)data)->count; else r->local_error=-EPROTO; }
    else if(r->kind==REPLY_INTERNAL || r->kind==REPLY_VOLUME || r->kind==REPLY_ALL) {
        struct smb2_query_info_reply *q=data;
        if(!q || !q->output_buffer) { r->local_error=-EPROTO; return; }
        if(r->kind==REPLY_INTERNAL) {
            if(q->output_buffer_length!=8) r->local_error=-EPROTO;
            else r->internal_id=get64(q->output_buffer);
        } else if(r->kind==REPLY_VOLUME) r->volume_serial=((struct smb2_file_fs_volume_info *)q->output_buffer)->volume_serial_number;
        else r->all=*(struct smb2_file_all_info *)q->output_buffer;
        smb2_free_data(ctx,q->output_buffer);
    }
}
/* A failing transport is destroyed before the callback stack expires. This
 * prevents a later service/teardown callback using an expired stack address. */
static int run(ms_smb_connection *c, struct smb2_pdu *pdu, struct reply *r, ms_smb_error *e) {
    clear_error(e);
    if(!pdu) return fail(e,-ENOMEM,"SMB request could not be allocated; no request sent");
    smb2_queue_pdu(c->ctx,pdu);
    uint64_t deadline=monotonic_millis()+15000;
    int local=0;
    while(!r->done) {
        if(monotonic_millis()>=deadline) { local=-ETIMEDOUT; break; }
        struct pollfd p={.fd=smb2_get_fd(c->ctx),.events=smb2_which_events(c->ctx)};
        if(p.fd<0) { local=-ENOTCONN; break; }
        int rc=poll(&p,1,100);
        if(rc<0) { if(errno==EINTR) continue; local=-errno; break; }
        if(smb2_service(c->ctx,rc?p.revents:0)<0 && !r->done) { local=-EIO; break; }
    }
    if(local) {
        struct smb2_context *ctx=c->ctx; c->ctx=NULL;
        smb2_destroy_context(ctx);
        return fail(e,local,"SMB transport interrupted; mutation outcome may be unknown");
    }
    if(r->local_error) {
        int rc=fail(e,r->local_error,"SMB response unavailable or malformed; outcome unknown");
        if(e) e->nt_status=r->status;
        /* Stop use of any handle after an unproven response. */
        struct smb2_context *ctx=c->ctx; c->ctx=NULL;
        smb2_destroy_context(ctx);
        return rc;
    }
    if(e) { e->response_received=r->received; e->nt_status=r->status; }
    if(r->status) {
        int code=-nterror_to_errno(r->status); if(!code) code=-EIO;
        if(e) { e->code=code; snprintf(e->message,sizeof(e->message),"SMB response 0x%08x",r->status); }
        return code;
    }
    return 0;
}
ms_smb_connection *ms_smb_connect(const char *server,const char *share,const char *user,const char *password,const char *domain,const uint8_t *expected,ms_smb_error *e) {
    clear_error(e);
    if(!server || !*server || !share || !*share || !user || !password || !domain) { fail(e,-EINVAL,"SMB explicit connection configuration required"); return NULL; }
    /* init_context/set_user otherwise read a credential file implicitly. Do
     * not read or mutate that environment setting in a running desktop app. */
    const char *credential_file=getenv("NTLM_USER_FILE");
    if(credential_file && *credential_file) { fail(e,-EPERM,"Implicit SMB credential-file lookup is disabled"); return NULL; }
    ms_smb_connection *c=calloc(1,sizeof(*c));
    if(!c) { fail(e,-ENOMEM,"SMB allocation failed"); return NULL; }
    c->ctx=smb2_init_context();
    if(!c->ctx) { free(c); fail(e,-ENOMEM,"SMB context allocation failed"); return NULL; }
    smb2_set_user(c->ctx,user); smb2_set_password(c->ctx,password); smb2_set_domain(c->ctx,domain);
    smb2_set_authentication(c->ctx,SMB2_SEC_NTLMSSP); smb2_set_version(c->ctx,SMB2_VERSION_0302);
    smb2_set_timeout(c->ctx,10);
    if(expected) smb2_set_expected_server_guid(c->ctx,expected);
    int rc=smb2_connect_share(c->ctx,server,share,user);
    if(rc<0) { fail(e,rc,"SMB connection failed or server identity changed"); ms_smb_disconnect(c); return NULL; }
    memcpy(c->guid,smb2_get_server_guid(c->ctx),16);
    if(!nonzero(c->guid,16) || (expected && memcmp(c->guid,expected,16))) { fail(e,-ESTALE,"SMB server identity unavailable or changed"); ms_smb_disconnect(c); return NULL; }
    return c;
}
void ms_smb_disconnect(ms_smb_connection *c) { if(c) { if(c->ctx) smb2_destroy_context(c->ctx); free(c); } }
int ms_smb_server_guid(ms_smb_connection *c,uint8_t out[16],ms_smb_error *e) {
    clear_error(e); if(!out) return fail(e,-EINVAL,"Missing GUID output"); if(!connected(c,e)) return -ENOTCONN; memcpy(out,c->guid,16); return 0;
}
static int query(ms_smb_handle *h,uint8_t type,uint8_t cls,unsigned kind,struct reply *r,ms_smb_error *e) {
    if(!h || !connected(h->connection,e)) return -ENOTCONN;
    memset(r,0,sizeof(*r)); r->kind=kind;
    struct smb2_query_info_request q={0}; q.info_type=type; q.file_info_class=cls; q.output_buffer_length=65536;
    memcpy(q.file_id,h->wire_id,16);
    /* Passthrough is needed only for the unsupported INTERNAL decoder. It
     * must not remain enabled: SET_INFO otherwise expects raw wire bytes. */
    smb2_set_passthrough(h->connection->ctx,kind==REPLY_INTERNAL);
    int rc=run(h->connection,smb2_cmd_query_info_async(h->connection->ctx,&q,callback,r),r,e);
    if(h->connection->ctx) smb2_set_passthrough(h->connection->ctx,0);
    return rc;
}
int ms_smb_handle_entry(ms_smb_handle *h,ms_smb_entry *out,ms_smb_error *e) {
    if(!h || !out) return fail(e,-EINVAL,"Missing SMB handle or entry");
    struct reply r;
    if(query(h,SMB2_0_INFO_FILE,SMB2_FILE_INTERNAL_INFORMATION,REPLY_INTERNAL,&r,e)<0) return e?e->code:-EIO;
    uint64_t id=r.internal_id;
    if(query(h,SMB2_0_INFO_FILESYSTEM,SMB2_FILE_FS_VOLUME_INFORMATION,REPLY_VOLUME,&r,e)<0) return e?e->code:-EIO;
    uint32_t volume=r.volume_serial;
    if(query(h,SMB2_0_INFO_FILE,SMB2_FILE_ALL_INFORMATION,REPLY_ALL,&r,e)<0) return e?e->code:-EIO;
    h->entry.identity.file_id=id; h->entry.identity.volume_serial=volume;
    memcpy(h->entry.identity.server_guid,h->connection->guid,16);
    h->entry.size=r.all.standard.end_of_file;
    h->entry.attributes=r.all.basic.file_attributes;
    h->entry.link_count=r.all.standard.number_of_links;
    h->entry.kind=(r.all.basic.file_attributes&SMB2_FILE_ATTRIBUTE_REPARSE_POINT)?2:(r.all.standard.directory?1:0);
    h->entry.modification_time=((uint64_t)r.all.basic.last_write_time.tv_sec+11644473600ULL)*10000000+(uint64_t)r.all.basic.last_write_time.tv_usec*10;
    if(!id || !volume || !h->entry.identity.creation_time) return fail(e,-ENOTSUP,"Stable SMB object identity unavailable");
    *out=h->entry; return 0;
}
ms_smb_handle *ms_smb_open(ms_smb_connection *c,const char *path,uint32_t flags,ms_smb_entry *out,ms_smb_error *e) {
    clear_error(e); if(!connected(c,e)) return NULL;
    if(!safe_path(path,true) || (flags&~15u) || (!*path && (flags&(MS_SMB_OPEN_CREATE_EXCLUSIVE|MS_SMB_OPEN_DELETE)))) { fail(e,-EINVAL,"Unsafe SMB relative path or flags"); return NULL; }
    ms_smb_handle *h=calloc(1,sizeof(*h)); if(!h) { fail(e,-ENOMEM,"SMB handle allocation failed"); return NULL; }
    h->connection=c;
    struct smb2_create_request q={0}; q.name=path; q.impersonation_level=SMB2_IMPERSONATION_IMPERSONATION;
    q.desired_access=SMB2_FILE_READ_ATTRIBUTES|SMB2_FILE_READ_DATA;
    if(flags&MS_SMB_OPEN_WRITE) q.desired_access|=SMB2_FILE_WRITE_DATA;
    if(flags&MS_SMB_OPEN_DELETE) q.desired_access|=SMB2_DELETE;
    q.share_access=SMB2_FILE_SHARE_READ|SMB2_FILE_SHARE_WRITE|SMB2_FILE_SHARE_DELETE;
    /* Source cleanup validates contents and disposes through this one handle.
     * Deny concurrent SMB writers for the entire verification/delete window. */
    if(flags&MS_SMB_OPEN_DELETE) q.share_access&=~SMB2_FILE_SHARE_WRITE;
    q.create_disposition=(flags&MS_SMB_OPEN_CREATE_EXCLUSIVE)?SMB2_FILE_CREATE:SMB2_FILE_OPEN;
    q.create_options=SMB2_FILE_OPEN_REPARSE_POINT;
    if(flags&MS_SMB_OPEN_DIRECTORY) q.create_options|=SMB2_FILE_DIRECTORY_FILE;
    else if(flags&MS_SMB_OPEN_CREATE_EXCLUSIVE) q.create_options|=SMB2_FILE_NON_DIRECTORY_FILE;
    struct reply r={.kind=REPLY_CREATE};
    if(run(c,smb2_cmd_create_async(c->ctx,&q,callback,&r),&r,e)<0) { free(h); return NULL; }
    memcpy(h->wire_id,r.create.file_id,16); h->entry.identity.creation_time=r.create.creation_time;
    h->entry.size=r.create.end_of_file; h->entry.modification_time=r.create.last_write_time; h->entry.attributes=r.create.file_attributes;
    h->entry.kind=(r.create.file_attributes&SMB2_FILE_ATTRIBUTE_REPARSE_POINT)?2:((r.create.file_attributes&SMB2_FILE_ATTRIBUTE_DIRECTORY)?1:0);
    ms_smb_entry entry;
    if(h->entry.kind==2) fail(e,-ELOOP,"SMB reparse-point object is unsafe");
    if(h->entry.kind==2 || ms_smb_handle_entry(h,&entry,e)<0) {
        ms_smb_error saved; if(e) saved=*e; ms_smb_close(h,NULL); if(e) *e=saved; return NULL;
    }
    if(out) *out=entry;
    return h;
}
int ms_smb_close(ms_smb_handle *h,ms_smb_error *e) {
    clear_error(e); if(!h) return fail(e,-EINVAL,"Missing SMB handle");
    int rc=-ENOTCONN;
    if(connected(h->connection,e)) {
        struct smb2_close_request q={0}; memcpy(q.file_id,h->wire_id,16);
        struct reply r={0}; rc=run(h->connection,smb2_cmd_close_async(h->connection->ctx,&q,callback,&r),&r,e);
    }
    free(h); return rc;
}
int64_t ms_smb_read(ms_smb_handle *h,uint64_t offset,uint8_t *bytes,uint32_t count,ms_smb_error *e) {
    if(!h || (!bytes&&count)) return fail(e,-EINVAL,"Invalid SMB read buffer");
    if(!connected(h->connection,e)) return -ENOTCONN; if(!count) { clear_error(e); return 0; }
    uint32_t maximum=smb2_get_max_read_size(h->connection->ctx);
    if(!maximum) return fail(e,-EPROTO,"SMB negotiated read limit is unavailable");
    if(count>maximum) count=maximum;
    if(offset>UINT64_MAX-count) return fail(e,-EOVERFLOW,"SMB read range overflow");
    struct smb2_read_request q={0}; q.offset=offset;q.length=count;q.buf=bytes;memcpy(q.file_id,h->wire_id,16);
    struct reply r={.kind=REPLY_READ};
    int rc=run(h->connection,smb2_cmd_read_async(h->connection->ctx,&q,callback,&r),&r,e);
    if(rc<0 && r.received && r.status==SMB2_STATUS_END_OF_FILE) { clear_error(e); return 0; }
    if(rc<0) return rc; if(r.count>count) return fail(e,-EPROTO,"SMB read exceeded requested bytes"); return r.count;
}
int64_t ms_smb_write(ms_smb_handle *h,uint64_t offset,const uint8_t *bytes,uint32_t count,ms_smb_error *e) {
    if(!h || (!bytes&&count)) return fail(e,-EINVAL,"Invalid SMB write buffer");
    if(!connected(h->connection,e)) return -ENOTCONN; if(!count) { clear_error(e); return 0; }
    uint32_t maximum=smb2_get_max_write_size(h->connection->ctx);
    if(!maximum) return fail(e,-EPROTO,"SMB negotiated write limit is unavailable");
    if(count>maximum) count=maximum;
    if(offset>UINT64_MAX-count) return fail(e,-EOVERFLOW,"SMB write range overflow");
    struct smb2_write_request q={0}; q.offset=offset;q.length=count;q.buf=(uint8_t *)bytes;memcpy(q.file_id,h->wire_id,16);
    struct reply r={.kind=REPLY_WRITE};
    int rc=run(h->connection,smb2_cmd_write_async(h->connection->ctx,&q,0,callback,&r),&r,e);
    if(rc<0) return rc; if(!r.count || r.count>count) return fail(e,-EPROTO,"SMB write byte count invalid"); return r.count;
}
int ms_smb_flush(ms_smb_handle *h,ms_smb_error *e) {
    if(!h || !connected(h->connection,e)) return -ENOTCONN;
    struct smb2_flush_request q={0};memcpy(q.file_id,h->wire_id,16);struct reply r={0};
    return run(h->connection,smb2_cmd_flush_async(h->connection->ctx,&q,callback,&r),&r,e);
}
static bool same_identity(const ms_smb_identity *a,const ms_smb_identity *b) {
    return a&&b&&a->file_id&&a->volume_serial&&a->creation_time&&nonzero(a->server_guid,16)&&
    !memcmp(a->server_guid,b->server_guid,16)&&a->file_id==b->file_id&&a->volume_serial==b->volume_serial&&a->creation_time==b->creation_time;
}
static int check_identity(ms_smb_handle *h,const ms_smb_identity *expected,ms_smb_error *e) {
    ms_smb_entry entry; if(ms_smb_handle_entry(h,&entry,e)<0) return -1;
    if(!same_identity(expected,&entry.identity)) { fail(e,-ESTALE,"SMB object identity changed; mutation refused"); return -1; } return 0;
}
static int classify(int rc,const struct reply *r) {
    if(rc==0) return MS_SMB_MUTATION_APPLIED;
    return r->received && r->status!=0 ? MS_SMB_MUTATION_REJECTED : MS_SMB_MUTATION_UNKNOWN;
}
int ms_smb_rename_no_replace(ms_smb_handle *h,const char *destination,const ms_smb_identity *expected,ms_smb_error *e) {
    if(!safe_path(destination,false)) { fail(e,-EINVAL,"Unsafe SMB rename destination"); return MS_SMB_MUTATION_REJECTED; }
    if(check_identity(h,expected,e)<0) return MS_SMB_MUTATION_REJECTED;
    /* Match libsmb2's high-level rename preprocessing. Its SET_INFO encoder
     * does not correctly convert separators in the UTF-16 name buffer. */
    char *wire_name=strdup(destination);
    if(!wire_name) { fail(e,-ENOMEM,"SMB rename allocation failed; no request sent"); return MS_SMB_MUTATION_REJECTED; }
    for(char *p=wire_name;*p;p++) if(*p=='/') *p='\\';
    struct smb2_file_rename_info info={.replace_if_exist=0,.file_name=(const uint8_t *)wire_name};
    struct smb2_set_info_request q={0};q.info_type=SMB2_0_INFO_FILE;q.file_info_class=SMB2_FILE_RENAME_INFORMATION;q.input_data=&info;memcpy(q.file_id,h->wire_id,16);
    struct reply r={0};
    struct smb2_pdu *pdu=smb2_cmd_set_info_async(h->connection->ctx,&q,callback,&r);
    free(wire_name);
    int rc=run(h->connection,pdu,&r,e);
    return classify(rc,&r);
}
int ms_smb_remove_expected(ms_smb_handle *h,const ms_smb_identity *expected,ms_smb_error *e) {
    if(!h) { fail(e,-EINVAL,"Missing SMB delete handle"); return MS_SMB_MUTATION_REJECTED; }
    if(check_identity(h,expected,e)<0) { ms_smb_error saved;if(e)saved=*e;ms_smb_close(h,NULL);if(e)*e=saved;return MS_SMB_MUTATION_REJECTED; }
    struct smb2_file_disposition_info info={.delete_pending=1};struct smb2_set_info_request q={0};
    q.info_type=SMB2_0_INFO_FILE;q.file_info_class=SMB2_FILE_DISPOSITION_INFORMATION;q.input_data=&info;memcpy(q.file_id,h->wire_id,16);
    struct reply r={0};int rc=run(h->connection,smb2_cmd_set_info_async(h->connection->ctx,&q,callback,&r),&r,e);
    int result=classify(rc,&r);ms_smb_error saved;if(e)saved=*e;
    ms_smb_error close_error;int close_rc=ms_smb_close(h,&close_error);
    if(result==MS_SMB_MUTATION_APPLIED && close_rc<0) { if(e)*e=close_error;return MS_SMB_MUTATION_UNKNOWN; }
    if(e)*e=saved;return result;
}
void ms_smb_free_names(char **names,size_t count) { if(names) { for(size_t i=0;i<count;i++) free(names[i]);free(names); } }
int ms_smb_list(ms_smb_connection *c,const char *path,char ***out,size_t *count,ms_smb_error *e) {
    clear_error(e);if(!connected(c,e))return -ENOTCONN;
    if(!out||!count||!safe_path(path,true))return fail(e,-EINVAL,"Invalid SMB directory request");
    *out=NULL;*count=0;struct smb2dir *dir=smb2_opendir(c->ctx,path);
    if(!dir)return fail(e,-EIO,"SMB directory enumeration failed");
    char **names=NULL;size_t n=0;struct smb2dirent *entry;
    while((entry=smb2_readdir(c->ctx,dir))) {
        if(!strcmp(entry->name,".")||!strcmp(entry->name,".."))continue;
        if(!safe_path(entry->name,false)||strchr(entry->name,'/')||n>=1000000) { ms_smb_free_names(names,n);smb2_closedir(c->ctx,dir);return fail(e,-EPROTO,"Unsafe or excessive SMB directory listing"); }
        char **next=realloc(names,(n+1)*sizeof(*names));if(!next) { ms_smb_free_names(names,n);smb2_closedir(c->ctx,dir);return fail(e,-ENOMEM,"SMB directory allocation failed"); }
        names=next;names[n]=strdup(entry->name);if(!names[n]) { ms_smb_free_names(names,n);smb2_closedir(c->ctx,dir);return fail(e,-ENOMEM,"SMB directory name allocation failed"); }n++;
    }
    smb2_closedir(c->ctx,dir);*out=names;*count=n;return 0;
}
int ms_smb_available_bytes(ms_smb_connection *c,const char *path,uint64_t *out,ms_smb_error *e) {
    clear_error(e);if(!connected(c,e))return -ENOTCONN;
    if(!out||!safe_path(path,true))return fail(e,-EINVAL,"Invalid SMB free-space request");
    struct smb2_statvfs fs={0};int rc=smb2_statvfs(c->ctx,path,&fs);if(rc<0)return fail(e,rc,"SMB free-space query failed");
    if(!fs.f_frsize||fs.f_bavail>UINT64_MAX/fs.f_frsize)return fail(e,-EOVERFLOW,"SMB free-space result invalid");
    *out=fs.f_bavail*fs.f_frsize;return 0;
}

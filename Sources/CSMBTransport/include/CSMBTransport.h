#ifndef MODELSHELF_C_SMB_TRANSPORT_H
#define MODELSHELF_C_SMB_TRANSPORT_H
#include <stddef.h>
#include <stdint.h>
#ifdef __cplusplus
extern "C" {
#endif

/* Blocking, serial-use transport. A connection and its handles must stay on
 * one worker. No automatic reconnect, rename replay, credential discovery or
 * path-based delete is performed. All paths are relative to the SMB share. */
typedef struct ms_smb_connection ms_smb_connection;
typedef struct ms_smb_handle ms_smb_handle;
typedef struct {
    int32_t code;                 /* 0 or negative errno-style local status */
    uint32_t nt_status;           /* exact SMB response status when received */
    int32_t response_received;    /* 0 means operation may be indeterminate */
    char message[256];            /* no credentials or user paths included */
} ms_smb_error;
typedef struct {
    uint8_t server_guid[16];
    uint32_t volume_serial;       /* FileFsVolumeInformation, never synthesized */
    uint64_t file_id;             /* FileInternalInformation.IndexNumber */
    uint64_t creation_time;       /* CREATE response FILETIME, 100 ns since 1601 */
} ms_smb_identity;
typedef struct {
    ms_smb_identity identity;
    uint64_t size;
    uint64_t modification_time;   /* FILETIME */
    uint32_t attributes;
    uint32_t kind;                /* 0 regular file, 1 directory, 2 unsafe */
    uint32_t link_count;          /* FILE_STANDARD_INFORMATION.NumberOfLinks */
} ms_smb_entry;
enum { MS_SMB_OPEN_WRITE = 1, MS_SMB_OPEN_CREATE_EXCLUSIVE = 2,
       MS_SMB_OPEN_DIRECTORY = 4, MS_SMB_OPEN_DELETE = 8 };
enum { MS_SMB_MUTATION_APPLIED = 0, MS_SMB_MUTATION_REJECTED = 1,
       MS_SMB_MUTATION_UNKNOWN = 2 };

ms_smb_connection *ms_smb_connect(const char *server, const char *share,
    const char *user, const char *password, const char *domain,
    const uint8_t *expected_server_guid, ms_smb_error *error);
void ms_smb_disconnect(ms_smb_connection *connection);
int ms_smb_server_guid(ms_smb_connection *, uint8_t out_guid[16], ms_smb_error *);
ms_smb_handle *ms_smb_open(ms_smb_connection *, const char *path,
    uint32_t flags, ms_smb_entry *out_entry, ms_smb_error *);
int ms_smb_handle_entry(ms_smb_handle *, ms_smb_entry *, ms_smb_error *);
int ms_smb_close(ms_smb_handle *, ms_smb_error *);
int64_t ms_smb_read(ms_smb_handle *, uint64_t offset, uint8_t *bytes,
    uint32_t count, ms_smb_error *);
int64_t ms_smb_write(ms_smb_handle *, uint64_t offset, const uint8_t *bytes,
    uint32_t count, ms_smb_error *);
int ms_smb_flush(ms_smb_handle *, ms_smb_error *);
/* The same handle is queried, compared and then mutated. expected must be
 * nonzero and match. The caller binds this proof to its validated namespace
 * and supported service profile before invoking any mutating operation. */
int ms_smb_rename_no_replace(ms_smb_handle *, const char *destination,
    const ms_smb_identity *expected, ms_smb_error *);
/* SET_INFO FileDispositionInformation followed by CLOSE. Consumes handle,
 * including on failure. The caller must never call ms_smb_close afterward. */
int ms_smb_remove_expected(ms_smb_handle *, const ms_smb_identity *expected,
    ms_smb_error *);
/* Enumeration returns owned UTF-8 names; caller frees with ms_smb_free_names.
 * Entries are re-opened/query-verified by the caller, not trusted by name. */
int ms_smb_list(ms_smb_connection *, const char *path,
    char ***out_names, size_t *out_count, ms_smb_error *);
void ms_smb_free_names(char **names, size_t count);
int ms_smb_available_bytes(ms_smb_connection *, const char *path,
    uint64_t *out_bytes, ms_smb_error *);

#ifdef __cplusplus
}
#endif
#endif

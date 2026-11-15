# SMB object identity contract

This bridge uses real SMB 3.0.2 requests. It does not invent an ownership receipt,
compare file contents as ownership, or reuse a CREATE FileId after disconnect.

The supported integration profile is `modelshelf-isolated-v3`. Its server holds
an actual backing file descriptor for every object whose identity is queried
until the server process exits. Therefore its native 64-bit filesystem ID cannot
be reused within that server epoch. Its actual NEGOTIATE ServerGuid is fresh on
each process start. The client binds this field to the configured share and the
previously captured root identity. A different server, volume or root, missing
identity data, and all unverified service profiles must fail closed in the Swift
adapter. This is a tested service contract, not a general guarantee for NAS SMB
servers. The server GUID is a protocol namespace value, not a certificate.

For each newly opened object, the bridge obtains:

- `FileInternalInformation.IndexNumber`: an actual 64-bit filesystem identifier.
- `FileFsVolumeInformation.VolumeSerialNumber`: the actual 32-bit volume value.
- The original CREATE response's creation timestamp in native FILETIME units.
- The connection's actual 16-byte NEGOTIATE ServerGuid.

The Swift binding must persist the exact share, approved root, root identity and
profile together with that object identity. A stored identity alone does not
grant mutation authority. Content validation remains a separate requirement.

Rename and removal query and compare the identity on the same handle subsequently
used for SET_INFO. Rename sends `ReplaceIfExists = false`; it does not preflight
and then overwrite. It is one SET_INFO request, with no automatic retry. A
successful SET_INFO reply is distinguished from a later CLOSE error. Removal
sends FileDispositionInformation on the verified handle, then closes it. Failure
of the final CLOSE is unknown, not success. A connection loss or missing mutation
reply is unknown and requires the caller's persisted recovery state.

The C API is blocking and serial. A connection and its handles must use one worker.
Outstanding handles must be released before their connection. Transport failure
invalidates the connection; the bridge never reconnects or replays operations.
It rejects implicit `NTLM_USER_FILE` lookup before creating any SMB context and
accepts only explicit in-memory authentication values. Error messages omit
credentials and paths.

Directory durable handles were deliberately not implemented: standard durable-v2
request processing skips directories. APFS has no native 128-bit file ID, so the
bridge does not fabricate a FileIdInformation value by concatenating inode and
timestamp. Native IDs can be reused by arbitrary filesystems; only the explicit
validated profile above supplies the required epoch/no-reuse guarantee.

Official references:

- [MS-SMB2 durable-v2 request handling](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-smb2/33e6800a-adf5-4221-af27-7e089b9e81d1)
- [MS-FSCC FileIdInformation](https://learn.microsoft.com/en-us/openspecs/windows_protocols/ms-fscc/e4185a8a-ed8d-4f98-ab55-ca34dc8916e6)
- [Microsoft file-identity lifetime caveat](https://learn.microsoft.com/en-us/windows/win32/api/fileapi/ns-fileapi-by_handle_file_information)

Validation at initial handoff: strict Clang syntax/warning checks passed.
Runtime protocol verification is performed by the parent-owned isolated v3 runner;
this document does not claim those tests, arbitrary NAS compatibility, or A08
overall completion based on compilation.

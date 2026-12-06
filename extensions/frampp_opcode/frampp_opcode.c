#ifdef HAVE_CONFIG_H
# include "config.h"
#endif

#include "php.h"
#include "php_ini.h"
#include "ext/standard/info.h"
#include "Zend/zend_API.h"
#include "Zend/zend_compile.h"
#include "Zend/zend_exceptions.h"
#include "Zend/zend_hash.h"
#include "Zend/zend_system_id.h"
#include "Zend/zend_virtual_cwd.h"
#include "php_frampp_opcode.h"

#include <openssl/evp.h>
#include <openssl/rand.h>

#ifndef ZEND_WIN32
# include <errno.h>
# include <fcntl.h>
# include <limits.h>
# include <stdint.h>
# include <stddef.h>
# include <stdio.h>
# include <stdlib.h>
# include <string.h>
# include <sys/stat.h>
# include <sys/types.h>
# include <time.h>
# include <unistd.h>
# include <utime.h>
#endif

#define FRAMPP_OPCODE_MAGIC "FRAMPPOC"
#define FRAMPP_OPCODE_FORMAT 1
#define FRAMPP_OPCODE_ABI 1
#define FRAMPP_OPCODE_STUB "<?php /* FRAMPP-OPC-STUB */ throw new RuntimeException('FRAMPP protected opcode failed to load');\n"
#define FRAMPP_OPCODE_DEFAULT_MAX (256U * 1024U * 1024U)
#define FRAMPP_OPCACHE_SYSTEM_ID_OFFSET 8

ZEND_DECLARE_MODULE_GLOBALS(frampp_opcode)

#ifndef ZEND_WIN32
typedef struct _zend_persistent_script zend_persistent_script;
extern zend_persistent_script *zend_file_cache_script_load(zend_file_handle *file_handle);
extern zend_op_array *zend_accel_load_script(zend_persistent_script *persistent_script, bool from_shared_memory);

#pragma pack(push, 1)
typedef struct {
    char magic[8];
    uint32_t format;
    uint32_t header_size;
    uint64_t source_mtime;
    uint64_t source_size;
    uint64_t payload_size;
    char php_version[16];
    char frampp_version[16];
    char architecture[16];
    char system_id[32];
    unsigned char source_sha256[32];
    unsigned char path_sha256[32];
    unsigned char build_id[32];
    unsigned char nonce[12];
    unsigned char tag[16];
} frampp_opcode_header;
#pragma pack(pop)

static zend_op_array *(*frampp_original_compile_file)(zend_file_handle *, int) = NULL;
#ifndef ZEND_WIN32
static zend_bool frampp_compile_hook_installed = 0;
# ifdef ZTS
static MUTEX_T frampp_compile_hook_mutex;
# endif
#endif

static const char *frampp_arch(void)
{
#if defined(__x86_64__) || defined(_M_X64)
    return "linux-x86_64";
#elif defined(__aarch64__) || defined(_M_ARM64)
    return "linux-aarch64";
#else
    return "linux-unsupported";
#endif
}

static int frampp_copy_string(char *dst, size_t dst_size, const char *src)
{
    size_t len;
    if (dst_size == 0) {
        return FAILURE;
    }
    len = strlen(src);
    if (len >= dst_size) {
        return FAILURE;
    }
    memcpy(dst, src, len + 1);
    return SUCCESS;
}

static char *frampp_strndup(const char *start, size_t len)
{
    char *result = emalloc(len + 1);
    memcpy(result, start, len);
    result[len] = '\0';
    return result;
}

static char *frampp_absolute_path(zend_string *path)
{
    char *expanded;
    char resolved[MAXPATHLEN];

    if (path == NULL || ZSTR_LEN(path) == 0) {
        return NULL;
    }
    expanded = expand_filepath(ZSTR_VAL(path), NULL);
    if (expanded == NULL) {
        return NULL;
    }
    if (VCWD_REALPATH(expanded, resolved) != NULL) {
        efree(expanded);
        return estrdup(resolved);
    }
    return expanded;
}

static int frampp_app_paths(
    const char *source,
    char **runtime_root,
    char **app_root,
    char **relative_path,
    char **artifact_path,
    char **key_path,
    char **version_path
)
{
    const char *apps = strstr(source, "/apps/");
    const char *app_start;
    const char *app_end;
    size_t root_len;
    size_t app_len;
    const char *rel;
    const char *artifact_dir;

    if (apps == NULL) {
        return FAILURE;
    }
    artifact_dir = FRAMPP_OPCODE_G(artifact_dir);
    if (artifact_dir == NULL || artifact_dir[0] == '\0') {
        artifact_dir = "var/opcode/artifacts";
    }
    if (artifact_dir[0] == '/' || strstr(artifact_dir, "..") != NULL) {
        return FAILURE;
    }
    app_start = apps + 6;
    app_end = strchr(app_start, '/');
    if (app_end == NULL || app_end == app_start) {
        return FAILURE;
    }

    root_len = (size_t)(apps - source);
    app_len = (size_t)(app_end - source);
    rel = app_end + 1;
    if (*rel == '\0') {
        return FAILURE;
    }

    *runtime_root = frampp_strndup(source, root_len);
    *app_root = frampp_strndup(source, app_len);
    *relative_path = estrdup(rel);
    spprintf(artifact_path, 0, "%s/%s/%s.fpoc", *app_root, artifact_dir, rel);
    spprintf(key_path, 0, "%s/var/opcode/opcode.key", *app_root);
    spprintf(version_path, 0, "%s/etc/VERSION", *runtime_root);
    return SUCCESS;
}

static int frampp_read_version(const char *version_path, char version[16])
{
    int fd;
    ssize_t n;
    char buf[64];
    char *start;
    char *end;

    fd = open(version_path, O_RDONLY);
    if (fd < 0) {
        return FAILURE;
    }
    n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n <= 0) {
        return FAILURE;
    }
    buf[n] = '\0';
    start = buf;
    while (*start == ' ' || *start == '\t' || *start == '\r' || *start == '\n') {
        start++;
    }
    end = start + strlen(start);
    while (end > start && (end[-1] == ' ' || end[-1] == '\t' || end[-1] == '\r' || end[-1] == '\n')) {
        end--;
    }
    if ((size_t)(end - start) == 0 || (size_t)(end - start) >= 16) {
        return FAILURE;
    }
    memcpy(version, start, (size_t)(end - start));
    version[end - start] = '\0';
    return SUCCESS;
}

static int frampp_sha256(const unsigned char *data, size_t len, unsigned char out[32])
{
    unsigned int out_len = 0;
    return EVP_Digest(data, len, out, &out_len, EVP_sha256(), NULL) == 1 && out_len == 32
        ? SUCCESS : FAILURE;
}

static int frampp_sha256_file(const char *path, unsigned char out[32])
{
    int fd;
    unsigned char buf[8192];
    ssize_t n;
    EVP_MD_CTX *ctx = NULL;
    unsigned int out_len = 0;
    int result = FAILURE;

    fd = open(path, O_RDONLY);
    if (fd < 0) {
        return FAILURE;
    }
    ctx = EVP_MD_CTX_new();
    if (ctx == NULL || EVP_DigestInit_ex(ctx, EVP_sha256(), NULL) != 1) {
        goto done;
    }
    while ((n = read(fd, buf, sizeof(buf))) > 0) {
        if (EVP_DigestUpdate(ctx, buf, (size_t)n) != 1) {
            goto done;
        }
    }
    if (n < 0 || EVP_DigestFinal_ex(ctx, out, &out_len) != 1 || out_len != 32) {
        goto done;
    }
    result = SUCCESS;
done:
    if (ctx != NULL) {
        EVP_MD_CTX_free(ctx);
    }
    close(fd);
    return result;
}

static int frampp_compute_build_id(const char *version, unsigned char out[32])
{
    char input[512];
    int len;

    len = snprintf(
        input,
        sizeof(input),
        "FRAMPP-OPC\nformat=%d\nloader-abi=%d\nphp=%s\nframpp=%s\narch=%s\n",
        FRAMPP_OPCODE_FORMAT,
        FRAMPP_OPCODE_ABI,
        PHP_VERSION,
        version,
        frampp_arch()
    );
    if (len <= 0 || (size_t)len >= sizeof(input)) {
        return FAILURE;
    }
    return frampp_sha256((const unsigned char *)input, (size_t)len, out);
}

static int frampp_parse_key(const char *path, unsigned char key[32])
{
    int fd;
    ssize_t n;
    char buf[129];
    size_t i;

    fd = open(path, O_RDONLY);
    if (fd < 0) {
        return FAILURE;
    }
    n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n < 64) {
        return FAILURE;
    }
    while (n > 64 && (buf[n - 1] == '\r' || buf[n - 1] == '\n' || buf[n - 1] == ' ' || buf[n - 1] == '\t')) {
        n--;
    }
    if (n != 64) {
        return FAILURE;
    }
    for (i = 0; i < 32; i++) {
        int hi;
        int lo;
        char a = buf[i * 2];
        char b = buf[i * 2 + 1];
        hi = (a >= '0' && a <= '9') ? a - '0' : (a >= 'a' && a <= 'f') ? a - 'a' + 10 : (a >= 'A' && a <= 'F') ? a - 'A' + 10 : -1;
        lo = (b >= '0' && b <= '9') ? b - '0' : (b >= 'a' && b <= 'f') ? b - 'a' + 10 : (b >= 'A' && b <= 'F') ? b - 'A' + 10 : -1;
        if (hi < 0 || lo < 0) {
            return FAILURE;
        }
        key[i] = (unsigned char)((hi << 4) | lo);
    }
    return SUCCESS;
}

static int frampp_read_file(const char *path, unsigned char **data, size_t *size)
{
    int fd;
    struct stat st;
    unsigned char *buf;
    ssize_t n;

    fd = open(path, O_RDONLY);
    if (fd < 0) {
        return FAILURE;
    }
    if (fstat(fd, &st) != 0 || st.st_size <= 0 || (uint64_t)st.st_size > FRAMPP_OPCODE_DEFAULT_MAX) {
        close(fd);
        return FAILURE;
    }
    buf = emalloc((size_t)st.st_size);
    n = read(fd, buf, (size_t)st.st_size);
    close(fd);
    if (n != st.st_size) {
        efree(buf);
        return FAILURE;
    }
    *data = buf;
    *size = (size_t)st.st_size;
    return SUCCESS;
}

static int frampp_mkdir_p(const char *path)
{
    char *copy = estrdup(path);
    char *p;
    int result = SUCCESS;

    for (p = copy + 1; *p; p++) {
        if (*p == '/') {
            *p = '\0';
            if (mkdir(copy, 0700) != 0 && errno != EEXIST) {
                result = FAILURE;
                break;
            }
            *p = '/';
        }
    }
    if (result == SUCCESS && mkdir(copy, 0700) != 0 && errno != EEXIST) {
        result = FAILURE;
    }
    efree(copy);
    return result;
}

static int frampp_mkdir_parent(const char *path)
{
    char *copy = estrdup(path);
    char *slash = strrchr(copy, '/');
    int result;
    if (slash == NULL || slash == copy) {
        efree(copy);
        return FAILURE;
    }
    *slash = '\0';
    result = frampp_mkdir_p(copy);
    efree(copy);
    return result;
}

static int frampp_write_atomic(const char *path, const unsigned char *data, size_t size)
{
    char *tmp;
    int fd;
    ssize_t written;
    size_t offset = 0;

    if (frampp_mkdir_parent(path) != SUCCESS) {
        return FAILURE;
    }
    spprintf(&tmp, 0, "%s.tmp.%ld", path, (long)getpid());
    unlink(tmp);
    fd = open(tmp, O_CREAT | O_EXCL | O_WRONLY, 0600);
    if (fd < 0) {
        efree(tmp);
        return FAILURE;
    }
    while (offset < size) {
        written = write(fd, data + offset, size - offset);
        if (written <= 0) {
            close(fd);
            unlink(tmp);
            efree(tmp);
            return FAILURE;
        }
        offset += (size_t)written;
    }
    if (fsync(fd) != 0) {
        close(fd);
        unlink(tmp);
        efree(tmp);
        return FAILURE;
    }
    close(fd);
    if (rename(tmp, path) != 0) {
        unlink(tmp);
        efree(tmp);
        return FAILURE;
    }
    efree(tmp);
    return SUCCESS;
}

static int frampp_encrypt_payload(
    const unsigned char key[32],
    const unsigned char *plain,
    size_t plain_len,
    frampp_opcode_header *header,
    unsigned char **cipher
)
{
    EVP_CIPHER_CTX *ctx = NULL;
    unsigned char *out;
    int len = 0;
    int total = 0;

    if (plain_len > (size_t)INT_MAX) {
        return FAILURE;
    }
    out = emalloc(plain_len);
    ctx = EVP_CIPHER_CTX_new();
    if (ctx == NULL ||
        RAND_bytes(header->nonce, sizeof(header->nonce)) != 1 ||
        EVP_EncryptInit_ex(ctx, EVP_aes_256_gcm(), NULL, NULL, NULL) != 1 ||
        EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_IVLEN, sizeof(header->nonce), NULL) != 1 ||
        EVP_EncryptInit_ex(ctx, NULL, NULL, key, header->nonce) != 1 ||
        EVP_EncryptUpdate(ctx, NULL, &len, (const unsigned char *)header, offsetof(frampp_opcode_header, tag)) != 1 ||
        EVP_EncryptUpdate(ctx, out, &len, plain, (int)plain_len) != 1) {
        goto fail;
    }
    total = len;
    if (EVP_EncryptFinal_ex(ctx, out + total, &len) != 1) {
        goto fail;
    }
    total += len;
    if ((size_t)total != plain_len ||
        EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_GET_TAG, sizeof(header->tag), header->tag) != 1) {
        goto fail;
    }
    EVP_CIPHER_CTX_free(ctx);
    *cipher = out;
    return SUCCESS;
fail:
    if (ctx != NULL) {
        EVP_CIPHER_CTX_free(ctx);
    }
    efree(out);
    return FAILURE;
}

static int frampp_decrypt_payload(
    const unsigned char key[32],
    const frampp_opcode_header *header,
    const unsigned char *cipher,
    size_t cipher_len,
    unsigned char **plain
)
{
    EVP_CIPHER_CTX *ctx = NULL;
    unsigned char *out;
    frampp_opcode_header aad = *header;
    int len = 0;
    int total = 0;

    if (cipher_len > (size_t)INT_MAX) {
        return FAILURE;
    }
    memset(aad.tag, 0, sizeof(aad.tag));
    out = emalloc(cipher_len);
    ctx = EVP_CIPHER_CTX_new();
    if (ctx == NULL ||
        EVP_DecryptInit_ex(ctx, EVP_aes_256_gcm(), NULL, NULL, NULL) != 1 ||
        EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_IVLEN, sizeof(header->nonce), NULL) != 1 ||
        EVP_DecryptInit_ex(ctx, NULL, NULL, key, header->nonce) != 1 ||
        EVP_DecryptUpdate(ctx, NULL, &len, (const unsigned char *)&aad, offsetof(frampp_opcode_header, tag)) != 1 ||
        EVP_DecryptUpdate(ctx, out, &len, cipher, (int)cipher_len) != 1) {
        goto fail;
    }
    total = len;
    if (EVP_CIPHER_CTX_ctrl(ctx, EVP_CTRL_GCM_SET_TAG, sizeof(header->tag), (void *)header->tag) != 1 ||
        EVP_DecryptFinal_ex(ctx, out + total, &len) != 1) {
        goto fail;
    }
    total += len;
    if ((size_t)total != cipher_len) {
        goto fail;
    }
    EVP_CIPHER_CTX_free(ctx);
    *plain = out;
    return SUCCESS;
fail:
    if (ctx != NULL) {
        EVP_CIPHER_CTX_free(ctx);
    }
    efree(out);
    return FAILURE;
}

static int frampp_fill_header(
    const char *source,
    const char *version,
    const struct stat *st,
    size_t payload_size,
    frampp_opcode_header *header
)
{
    unsigned char path_hash[32];
    unsigned char build_id[32];

    memset(header, 0, sizeof(*header));
    memcpy(header->magic, FRAMPP_OPCODE_MAGIC, 8);
    header->format = FRAMPP_OPCODE_FORMAT;
    header->header_size = sizeof(*header);
    header->source_mtime = (uint64_t)st->st_mtime;
    header->source_size = (uint64_t)st->st_size;
    header->payload_size = payload_size;
    if (frampp_copy_string(header->php_version, sizeof(header->php_version), PHP_VERSION) != SUCCESS ||
        frampp_copy_string(header->frampp_version, sizeof(header->frampp_version), version) != SUCCESS ||
        frampp_copy_string(header->architecture, sizeof(header->architecture), frampp_arch()) != SUCCESS) {
        return FAILURE;
    }
    memcpy(header->system_id, zend_system_id, 32);
    if (frampp_sha256((const unsigned char *)source, strlen(source), path_hash) != SUCCESS ||
        frampp_compute_build_id(version, build_id) != SUCCESS) {
        return FAILURE;
    }
    memcpy(header->path_sha256, path_hash, 32);
    memcpy(header->build_id, build_id, 32);
    return SUCCESS;
}

static int frampp_validate_header(
    const frampp_opcode_header *header,
    const char *source,
    const char *version
)
{
    unsigned char path_hash[32];
    unsigned char build_id[32];

    if (memcmp(header->magic, FRAMPP_OPCODE_MAGIC, 8) != 0 ||
        header->format != FRAMPP_OPCODE_FORMAT ||
        header->header_size != sizeof(*header) ||
        header->payload_size == 0 ||
        header->payload_size > FRAMPP_OPCODE_DEFAULT_MAX ||
        strcmp(header->php_version, PHP_VERSION) != 0 ||
        strcmp(header->frampp_version, version) != 0 ||
        strcmp(header->architecture, frampp_arch()) != 0) {
        return FAILURE;
    }
    if (frampp_sha256((const unsigned char *)source, strlen(source), path_hash) != SUCCESS ||
        frampp_compute_build_id(version, build_id) != SUCCESS ||
        memcmp(header->path_sha256, path_hash, 32) != 0 ||
        memcmp(header->build_id, build_id, 32) != 0) {
        return FAILURE;
    }
    return SUCCESS;
}

static int frampp_read_header(const char *artifact, frampp_opcode_header *header)
{
    int fd;
    ssize_t n;
    fd = open(artifact, O_RDONLY);
    if (fd < 0) {
        return FAILURE;
    }
    n = read(fd, header, sizeof(*header));
    close(fd);
    return n == sizeof(*header) ? SUCCESS : FAILURE;
}

static int frampp_is_stub(const char *source)
{
    int fd;
    char buf[64];
    ssize_t n;
    const char *marker = "FRAMPP-OPC-STUB";
    fd = open(source, O_RDONLY);
    if (fd < 0) {
        return 1;
    }
    n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n <= 0) {
        return 1;
    }
    buf[n] = '\0';
    return strstr(buf, marker) != NULL;
}

static int frampp_ensure_stub(const char *source, uint64_t mtime)
{
    struct stat st;
    int fd;
    struct utimbuf times;
    if (stat(source, &st) == 0) {
        return SUCCESS;
    }
    if (frampp_mkdir_parent(source) != SUCCESS) {
        return FAILURE;
    }
    fd = open(source, O_CREAT | O_EXCL | O_WRONLY, 0644);
    if (fd < 0) {
        return FAILURE;
    }
    if (write(fd, FRAMPP_OPCODE_STUB, strlen(FRAMPP_OPCODE_STUB)) != (ssize_t)strlen(FRAMPP_OPCODE_STUB)) {
        close(fd);
        return FAILURE;
    }
    close(fd);
    times.actime = (time_t)mtime;
    times.modtime = (time_t)mtime;
    return utime(source, &times) == 0 ? SUCCESS : FAILURE;
}

static char *frampp_bin_path(const char *source)
{
    char *result;
    const char *cache;
    size_t cache_len;
    if (FRAMPP_OPCODE_G(cache_dir) == NULL || FRAMPP_OPCODE_G(cache_dir)[0] == '\0') {
        return NULL;
    }
    cache = FRAMPP_OPCODE_G(cache_dir);
    cache_len = strlen(cache);
    while (cache_len > 1 && cache[cache_len - 1] == '/') {
        cache_len--;
    }
    spprintf(&result, 0, "%.*s/%.32s%s.bin", (int)cache_len, cache, zend_system_id, source);
    return result;
}

static int frampp_artifact_to_bin(
    const char *artifact,
    const char *source,
    const char *version,
    char **bin_path
)
{
    frampp_opcode_header header;
    unsigned char *artifact_data = NULL;
    unsigned char *plain = NULL;
    unsigned char key[32];
    char *artifact_path = NULL;
    char *key_path = NULL;
    char *runtime_root = NULL;
    char *app_root = NULL;
    char *relative = NULL;
    char *version_path = NULL;
    size_t artifact_size = 0;
    int result = FAILURE;

    if (frampp_read_header(artifact, &header) != SUCCESS ||
        frampp_validate_header(&header, source, version) != SUCCESS ||
        frampp_app_paths(source, &runtime_root, &app_root, &relative, &artifact_path, &key_path, &version_path) != SUCCESS) {
        goto done;
    }
    if (frampp_parse_key(key_path, key) != SUCCESS ||
        frampp_read_file(artifact, &artifact_data, &artifact_size) != SUCCESS ||
        artifact_size != sizeof(header) + (size_t)header.payload_size ||
        frampp_decrypt_payload(key, &header, artifact_data + sizeof(header), (size_t)header.payload_size, &plain) != SUCCESS) {
        goto done;
    }
    /*
     * PHP's zend_system_id includes the loaded function/module registry and can
     * differ between the CLI used for generation and the FrankenPHP Web SAPI.
     * The payload was authenticated in .fpoc with the generator's ID.  Only
     * after successful AES-GCM verification, adapt the decrypted transient
     * OPcache metainfo to the current SAPI so both executables can load it.
     */
    if (header.payload_size < FRAMPP_OPCACHE_SYSTEM_ID_OFFSET + 32 ||
        memcmp(plain, "OPCACHE", 8) != 0) {
        goto done;
    }
    memcpy(plain + FRAMPP_OPCACHE_SYSTEM_ID_OFFSET, zend_system_id, 32);
    *bin_path = frampp_bin_path(source);
    if (*bin_path == NULL || frampp_write_atomic(*bin_path, plain, (size_t)header.payload_size) != SUCCESS) {
        if (*bin_path != NULL) {
            efree(*bin_path);
            *bin_path = NULL;
        }
        goto done;
    }
    result = SUCCESS;
done:
    if (artifact_data != NULL) {
        efree(artifact_data);
    }
    if (plain != NULL) {
        efree(plain);
    }
    if (runtime_root != NULL) efree(runtime_root);
    if (app_root != NULL) efree(app_root);
    if (relative != NULL) efree(relative);
    if (artifact_path != NULL) efree(artifact_path);
    if (key_path != NULL) efree(key_path);
    if (version_path != NULL) efree(version_path);
    return result;
}

static zend_op_array *frampp_compile_file(zend_file_handle *file_handle, int type)
{
    char *source = NULL;
    char *runtime_root = NULL;
    char *app_root = NULL;
    char *relative = NULL;
    char *artifact_path = NULL;
    char *key_path = NULL;
    char *version_path = NULL;
    char version[16];
    char *bin_path = NULL;
    struct stat source_stat;
    frampp_opcode_header header;
    zend_persistent_script *persistent_script;
    zend_op_array *op_array = NULL;
    const char *failure_stage = "artifact";
    int has_artifact = 0;
    int has_real_source = 0;

    if (!FRAMPP_OPCODE_G(enable) || file_handle == NULL || file_handle->filename == NULL) {
        return frampp_original_compile_file(file_handle, type);
    }
    if (file_handle->opened_path != NULL) {
        source = frampp_absolute_path(file_handle->opened_path);
    } else {
        source = frampp_absolute_path(file_handle->filename);
    }
    if (source == NULL || strstr(source, "/apps/") == NULL) {
        if (source != NULL) efree(source);
        return frampp_original_compile_file(file_handle, type);
    }
    has_real_source = stat(source, &source_stat) == 0 && !frampp_is_stub(source);
    if (frampp_app_paths(source, &runtime_root, &app_root, &relative, &artifact_path, &key_path, &version_path) != SUCCESS ||
        frampp_read_version(version_path, version) != SUCCESS) {
        failure_stage = "metadata";
        goto fallback_or_fail;
    }

    if (frampp_read_header(artifact_path, &header) != SUCCESS) {
        failure_stage = "artifact-read";
        has_artifact = 0;
    } else if (frampp_validate_header(&header, source, version) != SUCCESS) {
        failure_stage = "artifact-header";
        has_artifact = 0;
    } else {
        has_artifact = 1;
    }

    if (has_artifact && has_real_source &&
        ((uint64_t)source_stat.st_mtime > header.source_mtime ||
         (uint64_t)source_stat.st_size != header.source_size)) {
        has_artifact = 0;
    }

    if (has_artifact) {
        failure_stage = "decrypt";
        if (frampp_artifact_to_bin(artifact_path, source, version, &bin_path) == SUCCESS) {
            if (frampp_ensure_stub(source, header.source_mtime) != SUCCESS ||
                (file_handle->opened_path == NULL &&
                 (zend_stream_open_function == NULL || zend_stream_open_function(file_handle) != SUCCESS))) {
                failure_stage = "open-stub";
                unlink(bin_path);
                efree(bin_path);
                bin_path = NULL;
                goto fallback_or_fail;
            }
            failure_stage = "opcache-load";
            {
                zend_string *compile_path = file_handle->opened_path;
                zend_string *cache_lookup_path = zend_string_init(source, strlen(source), 0);
                file_handle->opened_path = cache_lookup_path;
                persistent_script = zend_file_cache_script_load(file_handle);
                file_handle->opened_path = compile_path;
                zend_string_release(cache_lookup_path);
            }
            if (persistent_script != NULL) {
                if (file_handle->opened_path != NULL) {
                    zend_hash_add_empty_element(&EG(included_files), file_handle->opened_path);
                }
                failure_stage = "accel-load";
                op_array = zend_accel_load_script(persistent_script, 1);
                if (op_array != NULL) {
                    unlink(bin_path);
                    efree(bin_path);
                    goto cleanup_return;
                }
            }

            /*
             * zend_file_cache_script_load() is an OPcache-internal fast path.
             * OPcache's normal compile hook also establishes the locks,
             * shared-memory protection and compiler context around the same
             * native file-cache load.  Retry through that hook before failing
             * so a private-API context mismatch cannot reject a valid .fpoc.
             */
            failure_stage = "opcache-native-load";
            op_array = frampp_original_compile_file(file_handle, type);
            if (bin_path != NULL) {
                unlink(bin_path);
                efree(bin_path);
                bin_path = NULL;
            }
            if (op_array != NULL) {
                goto cleanup_return;
            }
        }
    }

fallback_or_fail:
    if (bin_path != NULL) {
        unlink(bin_path);
        efree(bin_path);
    }
    if (has_real_source && FRAMPP_OPCODE_G(allow_source_fallback)) {
        char *fallback_bin = frampp_bin_path(source);
        if (fallback_bin != NULL) {
            unlink(fallback_bin);
            efree(fallback_bin);
        }
        op_array = frampp_original_compile_file(file_handle, type);
        goto cleanup_return;
    }
    php_error_docref(
        NULL,
        E_WARNING,
        "FRAMPP opcode loader rejected protected script at stage %s source=%s artifact=%s",
        failure_stage,
        source != NULL ? source : "(unresolved)",
        artifact_path != NULL ? artifact_path : "(unresolved)"
    );
    zend_error(E_ERROR, "FRAMPP protected script is unavailable or does not match this runtime");
    op_array = NULL;

cleanup_return:
    if (source != NULL) efree(source);
    if (runtime_root != NULL) efree(runtime_root);
    if (app_root != NULL) efree(app_root);
    if (relative != NULL) efree(relative);
    if (artifact_path != NULL) efree(artifact_path);
    if (key_path != NULL) efree(key_path);
    if (version_path != NULL) efree(version_path);
    return op_array;
}
#endif

PHP_FUNCTION(frampp_opcode_build_id)
{
#ifdef ZEND_WIN32
    RETURN_FALSE;
#else
    zend_string *source_arg;
    char *source;
    char *runtime_root = NULL;
    char *app_root = NULL;
    char *relative = NULL;
    char *artifact_path = NULL;
    char *key_path = NULL;
    char *version_path = NULL;
    char version[16];
    unsigned char build_id[32];
    char hex[65];
    int i;

    ZEND_PARSE_PARAMETERS_START(1, 1)
        Z_PARAM_STR(source_arg)
    ZEND_PARSE_PARAMETERS_END();

    source = frampp_absolute_path(source_arg);
    if (source == NULL ||
        frampp_app_paths(source, &runtime_root, &app_root, &relative, &artifact_path, &key_path, &version_path) != SUCCESS ||
        frampp_read_version(version_path, version) != SUCCESS ||
        frampp_compute_build_id(version, build_id) != SUCCESS) {
        if (source != NULL) efree(source);
        if (runtime_root != NULL) efree(runtime_root);
        if (app_root != NULL) efree(app_root);
        if (relative != NULL) efree(relative);
        if (artifact_path != NULL) efree(artifact_path);
        if (key_path != NULL) efree(key_path);
        if (version_path != NULL) efree(version_path);
        RETURN_FALSE;
    }
    for (i = 0; i < 32; i++) {
        snprintf(hex + i * 2, 3, "%02x", build_id[i]);
    }
    efree(source);
    efree(runtime_root);
    efree(app_root);
    efree(relative);
    efree(artifact_path);
    efree(key_path);
    efree(version_path);
    RETURN_STRING(hex);
#endif
}

PHP_FUNCTION(frampp_opcode_bin_path)
{
#ifdef ZEND_WIN32
    RETURN_FALSE;
#else
    zend_string *source_arg;
    char *source;
    char *bin;
    ZEND_PARSE_PARAMETERS_START(1, 1)
        Z_PARAM_STR(source_arg)
    ZEND_PARSE_PARAMETERS_END();
    source = frampp_absolute_path(source_arg);
    if (source == NULL) {
        RETURN_FALSE;
    }
    bin = frampp_bin_path(source);
    efree(source);
    if (bin == NULL) {
        RETURN_FALSE;
    }
    RETVAL_STRING(bin);
    efree(bin);
#endif
}

PHP_FUNCTION(frampp_opcode_seal)
{
#ifdef ZEND_WIN32
    RETURN_FALSE;
#else
    zend_string *bin_arg;
    zend_string *artifact_arg;
    zend_string *source_arg;
    zend_string *key_arg;
    char *source = NULL;
    char *runtime_root = NULL;
    char *app_root = NULL;
    char *relative = NULL;
    char *derived_artifact = NULL;
    char *derived_key = NULL;
    char *version_path = NULL;
    char version[16];
    unsigned char *payload = NULL;
    unsigned char *cipher = NULL;
    unsigned char *output = NULL;
    unsigned char key[32];
    struct stat st;
    frampp_opcode_header header;
    size_t payload_size = 0;
    size_t output_size;
    int result = FAILURE;

    RETVAL_FALSE;
    ZEND_PARSE_PARAMETERS_START(4, 4)
        Z_PARAM_STR(bin_arg)
        Z_PARAM_STR(artifact_arg)
        Z_PARAM_STR(source_arg)
        Z_PARAM_STR(key_arg)
    ZEND_PARSE_PARAMETERS_END();

    source = frampp_absolute_path(source_arg);
    if (source == NULL ||
        frampp_app_paths(source, &runtime_root, &app_root, &relative, &derived_artifact, &derived_key, &version_path) != SUCCESS ||
        frampp_read_version(version_path, version) != SUCCESS ||
        stat(source, &st) != 0 ||
        frampp_parse_key(ZSTR_VAL(key_arg), key) != SUCCESS ||
        frampp_read_file(ZSTR_VAL(bin_arg), &payload, &payload_size) != SUCCESS ||
        frampp_fill_header(source, version, &st, payload_size, &header) != SUCCESS ||
        frampp_sha256_file(source, header.source_sha256) != SUCCESS ||
        frampp_encrypt_payload(key, payload, payload_size, &header, &cipher) != SUCCESS) {
        goto done;
    }
    output_size = sizeof(header) + payload_size;
    output = emalloc(output_size);
    memcpy(output, &header, sizeof(header));
    memcpy(output + sizeof(header), cipher, payload_size);
    if (frampp_write_atomic(ZSTR_VAL(artifact_arg), output, output_size) != SUCCESS) {
        goto done;
    }

    array_init(return_value);
    add_assoc_string(return_value, "artifact", ZSTR_VAL(artifact_arg));
    add_assoc_string(return_value, "source", source);
    add_assoc_long(return_value, "source_mtime", (zend_long)st.st_mtime);
    add_assoc_long(return_value, "source_size", (zend_long)st.st_size);
    add_assoc_long(return_value, "payload_size", (zend_long)payload_size);
    {
        char sha[65];
        char build[65];
        int i;
        for (i = 0; i < 32; i++) {
            snprintf(sha + i * 2, 3, "%02x", header.source_sha256[i]);
            snprintf(build + i * 2, 3, "%02x", header.build_id[i]);
        }
        add_assoc_string(return_value, "source_sha256", sha);
        add_assoc_string(return_value, "build_id", build);
    }
    add_assoc_string(return_value, "php_version", PHP_VERSION);
    add_assoc_string(return_value, "frampp_version", version);
    add_assoc_string(return_value, "architecture", frampp_arch());
    result = SUCCESS;
done:
    if (source != NULL) efree(source);
    if (runtime_root != NULL) efree(runtime_root);
    if (app_root != NULL) efree(app_root);
    if (relative != NULL) efree(relative);
    if (derived_artifact != NULL) efree(derived_artifact);
    if (derived_key != NULL) efree(derived_key);
    if (version_path != NULL) efree(version_path);
    if (payload != NULL) efree(payload);
    if (cipher != NULL) efree(cipher);
    if (output != NULL) efree(output);
    (void) result;
#endif
}

PHP_FUNCTION(frampp_opcode_verify)
{
#ifdef ZEND_WIN32
    RETURN_FALSE;
#else
    zend_string *artifact_arg;
    zend_string *source_arg;
    zend_string *key_arg;
    char *source = NULL;
    char *runtime_root = NULL;
    char *app_root = NULL;
    char *relative = NULL;
    char *artifact_path = NULL;
    char *key_path = NULL;
    char *version_path = NULL;
    char version[16];
    unsigned char key[32];
    unsigned char *artifact_data = NULL;
    unsigned char *plain = NULL;
    frampp_opcode_header header;
    size_t artifact_size = 0;
    int ok = 0;

    ZEND_PARSE_PARAMETERS_START(3, 3)
        Z_PARAM_STR(artifact_arg)
        Z_PARAM_STR(source_arg)
        Z_PARAM_STR(key_arg)
    ZEND_PARSE_PARAMETERS_END();

    source = frampp_absolute_path(source_arg);
    if (source != NULL &&
        frampp_app_paths(source, &runtime_root, &app_root, &relative, &artifact_path, &key_path, &version_path) == SUCCESS &&
        frampp_read_version(version_path, version) == SUCCESS &&
        frampp_read_header(ZSTR_VAL(artifact_arg), &header) == SUCCESS &&
        frampp_validate_header(&header, source, version) == SUCCESS &&
        frampp_parse_key(ZSTR_VAL(key_arg), key) == SUCCESS &&
        frampp_read_file(ZSTR_VAL(artifact_arg), &artifact_data, &artifact_size) == SUCCESS &&
        artifact_size == sizeof(header) + (size_t)header.payload_size &&
        frampp_decrypt_payload(
            key,
            &header,
            artifact_data + sizeof(header),
            (size_t)header.payload_size,
            &plain
        ) == SUCCESS &&
        header.payload_size >= FRAMPP_OPCACHE_SYSTEM_ID_OFFSET + 32 &&
        memcmp(plain, "OPCACHE", 8) == 0) {
        ok = 1;
    }

    if (source != NULL) efree(source);
    if (runtime_root != NULL) efree(runtime_root);
    if (app_root != NULL) efree(app_root);
    if (relative != NULL) efree(relative);
    if (artifact_path != NULL) efree(artifact_path);
    if (key_path != NULL) efree(key_path);
    if (version_path != NULL) efree(version_path);
    if (artifact_data != NULL) efree(artifact_data);
    if (plain != NULL) efree(plain);

    if (!ok) {
        RETURN_FALSE;
    }
    array_init(return_value);
    add_assoc_string(return_value, "php_version", header.php_version);
    add_assoc_string(return_value, "frampp_version", header.frampp_version);
    add_assoc_string(return_value, "architecture", header.architecture);
    add_assoc_long(return_value, "source_mtime", (zend_long)header.source_mtime);
    add_assoc_long(return_value, "source_size", (zend_long)header.source_size);
    add_assoc_long(return_value, "payload_size", (zend_long)header.payload_size);
#endif
}

PHP_FUNCTION(frampp_opcode_status)
{
    ZEND_PARSE_PARAMETERS_NONE();
    array_init(return_value);
#ifdef ZEND_WIN32
    add_assoc_bool(return_value, "supported", 0);
    add_assoc_bool(return_value, "enabled", 0);
#else
    add_assoc_bool(return_value, "supported", 1);
    add_assoc_bool(return_value, "enabled", FRAMPP_OPCODE_G(enable));
    add_assoc_bool(return_value, "allow_source_fallback", FRAMPP_OPCODE_G(allow_source_fallback));
    add_assoc_string(return_value, "cache_dir", FRAMPP_OPCODE_G(cache_dir) != NULL ? FRAMPP_OPCODE_G(cache_dir) : "");
    add_assoc_string(return_value, "artifact_dir", FRAMPP_OPCODE_G(artifact_dir) != NULL ? FRAMPP_OPCODE_G(artifact_dir) : "var/opcode/artifacts");
    add_assoc_string(return_value, "php_version", PHP_VERSION);
    add_assoc_string(return_value, "architecture", frampp_arch());
    add_assoc_string(return_value, "system_id", zend_system_id);
    add_assoc_string(return_value, "stub_marker", "FRAMPP-OPC-STUB");
#endif
}

ZEND_BEGIN_ARG_WITH_RETURN_TYPE_MASK_EX(arginfo_frampp_opcode_build_id, 0, 1, MAY_BE_STRING|MAY_BE_FALSE)
    ZEND_ARG_TYPE_INFO(0, source, IS_STRING, 0)
ZEND_END_ARG_INFO()

ZEND_BEGIN_ARG_WITH_RETURN_TYPE_MASK_EX(arginfo_frampp_opcode_bin_path, 0, 1, MAY_BE_STRING|MAY_BE_FALSE)
    ZEND_ARG_TYPE_INFO(0, source, IS_STRING, 0)
ZEND_END_ARG_INFO()

ZEND_BEGIN_ARG_WITH_RETURN_TYPE_MASK_EX(arginfo_frampp_opcode_seal, 0, 4, MAY_BE_ARRAY|MAY_BE_FALSE)
    ZEND_ARG_TYPE_INFO(0, bin, IS_STRING, 0)
    ZEND_ARG_TYPE_INFO(0, artifact, IS_STRING, 0)
    ZEND_ARG_TYPE_INFO(0, source, IS_STRING, 0)
    ZEND_ARG_TYPE_INFO(0, key, IS_STRING, 0)
ZEND_END_ARG_INFO()

ZEND_BEGIN_ARG_WITH_RETURN_TYPE_MASK_EX(arginfo_frampp_opcode_verify, 0, 3, MAY_BE_ARRAY|MAY_BE_FALSE)
    ZEND_ARG_TYPE_INFO(0, artifact, IS_STRING, 0)
    ZEND_ARG_TYPE_INFO(0, source, IS_STRING, 0)
    ZEND_ARG_TYPE_INFO(0, key, IS_STRING, 0)
ZEND_END_ARG_INFO()

ZEND_BEGIN_ARG_WITH_RETURN_TYPE_INFO_EX(arginfo_frampp_opcode_status, 0, 0, IS_ARRAY, 0)
ZEND_END_ARG_INFO()

static const zend_function_entry frampp_opcode_functions[] = {
    PHP_FE(frampp_opcode_build_id, arginfo_frampp_opcode_build_id)
    PHP_FE(frampp_opcode_bin_path, arginfo_frampp_opcode_bin_path)
    PHP_FE(frampp_opcode_seal, arginfo_frampp_opcode_seal)
    PHP_FE(frampp_opcode_verify, arginfo_frampp_opcode_verify)
    PHP_FE(frampp_opcode_status, arginfo_frampp_opcode_status)
    PHP_FE_END
};

PHP_INI_BEGIN()
    STD_PHP_INI_BOOLEAN("frampp_opcode.enable", "1", PHP_INI_SYSTEM, OnUpdateBool, enable, zend_frampp_opcode_globals, frampp_opcode_globals)
    STD_PHP_INI_BOOLEAN("frampp_opcode.allow_source_fallback", "1", PHP_INI_SYSTEM, OnUpdateBool, allow_source_fallback, zend_frampp_opcode_globals, frampp_opcode_globals)
    STD_PHP_INI_ENTRY("frampp_opcode.cache_dir", "", PHP_INI_SYSTEM, OnUpdateString, cache_dir, zend_frampp_opcode_globals, frampp_opcode_globals)
    STD_PHP_INI_ENTRY("frampp_opcode.artifact_dir", "var/opcode/artifacts", PHP_INI_SYSTEM, OnUpdateString, artifact_dir, zend_frampp_opcode_globals, frampp_opcode_globals)
PHP_INI_END()

static PHP_GINIT_FUNCTION(frampp_opcode)
{
#if defined(COMPILE_DL_FRAMPP_OPCODE) && defined(ZTS)
    ZEND_TSRMLS_CACHE_UPDATE();
#endif
    memset(frampp_opcode_globals, 0, sizeof(*frampp_opcode_globals));
}

PHP_MINIT_FUNCTION(frampp_opcode)
{
    REGISTER_INI_ENTRIES();
#ifndef ZEND_WIN32
# ifdef ZTS
    frampp_compile_hook_mutex = tsrm_mutex_alloc();
# endif
#endif
    return SUCCESS;
}

PHP_RINIT_FUNCTION(frampp_opcode)
{
#ifndef ZEND_WIN32
# ifdef ZTS
    tsrm_mutex_lock(frampp_compile_hook_mutex);
# endif
    if (!frampp_compile_hook_installed) {
        frampp_original_compile_file = zend_compile_file;
        zend_compile_file = frampp_compile_file;
        frampp_compile_hook_installed = 1;
    }
# ifdef ZTS
    tsrm_mutex_unlock(frampp_compile_hook_mutex);
# endif
#endif
    return SUCCESS;
}

PHP_MSHUTDOWN_FUNCTION(frampp_opcode)
{
#ifndef ZEND_WIN32
    if (frampp_original_compile_file != NULL) {
        zend_compile_file = frampp_original_compile_file;
    }
    frampp_compile_hook_installed = 0;
# ifdef ZTS
    tsrm_mutex_free(frampp_compile_hook_mutex);
# endif
#endif
    UNREGISTER_INI_ENTRIES();
    return SUCCESS;
}

PHP_MINFO_FUNCTION(frampp_opcode)
{
    php_info_print_table_start();
    php_info_print_table_header(2, "FRAMPP opcode", "enabled");
    php_info_print_table_row(2, "Version", PHP_FRAMPP_OPCODE_VERSION);
#ifndef ZEND_WIN32
    php_info_print_table_row(2, "Architecture", frampp_arch());
    php_info_print_table_row(2, "PHP", PHP_VERSION);
    php_info_print_table_row(2, "System ID", zend_system_id);
#endif
    php_info_print_table_end();
    DISPLAY_INI_ENTRIES();
}

zend_module_entry frampp_opcode_module_entry = {
    STANDARD_MODULE_HEADER,
    "frampp_opcode",
    frampp_opcode_functions,
    PHP_MINIT(frampp_opcode),
    PHP_MSHUTDOWN(frampp_opcode),
    PHP_RINIT(frampp_opcode),
    NULL,
    PHP_MINFO(frampp_opcode),
    PHP_FRAMPP_OPCODE_VERSION,
    PHP_MODULE_GLOBALS(frampp_opcode),
    PHP_GINIT(frampp_opcode),
    NULL,
    NULL,
    STANDARD_MODULE_PROPERTIES_EX
};

#ifdef COMPILE_DL_FRAMPP_OPCODE
# ifdef ZTS
ZEND_TSRMLS_CACHE_DEFINE()
# endif
ZEND_GET_MODULE(frampp_opcode)
#endif

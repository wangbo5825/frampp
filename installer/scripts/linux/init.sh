#!/usr/bin/env bash
#
# FRAMPP Linux 运行时初始化（XAMPP 风格，自包含，无系统包管理依赖）
#
# 职责：
#   - 从缓存目录解压/复制组件（安装包场景下组件已就位，自动跳过）
#   - 生成随机密钥（var/secrets.json）
#   - 由模板生成 etc/php.ini / etc/redis.conf / etc/Caddyfile（无 BOM）
#   - 初始化 MySQL 数据目录并创建只读账号 frampp_ro
#   - 写入 var/runtime.json（供控制面板发现运行时）
#
# 用法：
#   init.sh --runtime-dir <dir> [--cache-dir <dir>] [--skip-db-init]
#
set -euo pipefail

ROOT=""
CACHE_DIR=""
RUNTIME_DIR=""
SKIP_DB_INIT=0

while [[ $# -gt 0 ]]; do
    case "$1" in
        --root) ROOT="$2"; shift 2 ;;
        --cache-dir) CACHE_DIR="$2"; shift 2 ;;
        --runtime-dir) RUNTIME_DIR="$2"; shift 2 ;;
        --skip-db-init) SKIP_DB_INIT=1; shift ;;
        -h|--help)
            echo "Usage / 用法: init.sh --runtime-dir <dir> [--cache-dir <dir>] [--skip-db-init]"
            exit 0
            ;;
        *) echo "unknown argument / 未知参数: $1" >&2; exit 2 ;;
    esac
done

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ -z "$ROOT" ]]; then ROOT="$(cd "$SCRIPT_DIR/../../.." && pwd)"; fi
if [[ -z "$CACHE_DIR" ]]; then CACHE_DIR="$ROOT/dist/binaries"; fi
if [[ -z "$RUNTIME_DIR" ]]; then RUNTIME_DIR="$ROOT/dist/runtime-linux"; fi

# 目标架构（决定版本清单、组件缓存名与 runtime.json 的 platform 字段）
case "$(uname -m)" in
    aarch64|arm64) FRAMPP_ARCH="aarch64" ;;
    *)             FRAMPP_ARCH="x86_64" ;;
esac
FRAMPP_PLATFORM="linux-$FRAMPP_ARCH"
if [[ "$FRAMPP_ARCH" == "aarch64" ]]; then
    MYSQL_CACHE_FILE="mysql-8.0.46-linux-glibc2.28-aarch64.tar.xz"
    PYTHON_CACHE_FILE="cpython-3.13.15-linux-aarch64-install_only_stripped.tar.gz"
else
    MYSQL_CACHE_FILE="mysql-8.0.46-linux-glibc2.17-x86_64-minimal.tar.xz"
    PYTHON_CACHE_FILE="cpython-3.13.15-linux-x86_64-install_only_stripped.tar.gz"
fi

# 版本清单：安装包内自带；开发场景回退到仓库
VERSIONS_FILE="${FRAMPP_VERSIONS_FILE:-}"
if [[ -z "$VERSIONS_FILE" ]]; then
    if [[ -f "$RUNTIME_DIR/share/versions-$FRAMPP_PLATFORM.json" ]]; then
        VERSIONS_FILE="$RUNTIME_DIR/share/versions-$FRAMPP_PLATFORM.json"
    elif [[ -f "$RUNTIME_DIR/installer/config/versions-$FRAMPP_PLATFORM.json" ]]; then
        VERSIONS_FILE="$RUNTIME_DIR/installer/config/versions-$FRAMPP_PLATFORM.json"
    else
        VERSIONS_FILE="$ROOT/installer/config/versions-$FRAMPP_PLATFORM.json"
    fi
fi

# 端口（与控制面板 / Windows 安装一致）
HTTP_PORT=8080
PANEL_PORT=8081
MYSQL_PORT=3306
REDIS_PORT=6379

step() { printf '\033[36m==> %s\033[0m\n' "$*"; }
warn() { printf '\033[33mWARN: %s\033[0m\n' "$*" >&2; }

php_cli() { # php_cli <args...>; 0.8.3+ uses standalone CLI, 0.8.2 fallback retained
    local php_bin="$RUNTIME_DIR/modules/frankenphp/php"
    if [[ -x "$php_bin" ]]; then
        "$php_bin" "$@"
    else
        "$RUNTIME_DIR/modules/frankenphp/frankenphp" php-cli "$@"
    fi
}

gen_hex() { # gen_hex <bytes>
    local n="$1"
    if command -v openssl >/dev/null 2>&1; then
        openssl rand -hex "$n"
    else
        head -c "$n" /dev/urandom | od -An -tx1 | tr -d ' \n'
    fi
}

json_version() { # json_version <file> <component> -> version
    awk -v c="$2" '
        $0 ~ "\"" c "\"[[:space:]]*:[[:space:]]*\\{" { in_c=1; next }
        in_c && /"version"/ {
            v=$0; sub(/^.*"version"[[:space:]]*:[[:space:]]*"/, "", v);
            sub(/".*$/, "", v); print v; exit
        }
    ' "$1"
}

json_component_field() { # json_component_field <file> <component> <field>
    awk -v c="$2" -v f="$3" '
        $0 ~ "\"" c "\"[[:space:]]*:[[:space:]]*\\{" { in_c=1; next }
        in_c && $0 ~ "\"" f "\"[[:space:]]*:" {
            v=$0; sub("^.*\"" f "\"[[:space:]]*:[[:space:]]*\"", "", v);
            sub("\".*$", "", v); print v; exit
        }
    ' "$1"
}

fill_template() { # fill_template <tpl> <out> <KEY> <VAL> ...
    local tpl="$1" out="$2"; shift 2
    local content
    content="$(cat "$tpl")"
    # Bash 5.2 treats '&' specially in parameter-expansion replacements.
    shopt -u patsub_replacement 2>/dev/null || true
    while [[ $# -gt 0 ]]; do
        local k="$1" v="$2"; shift 2
        local placeholder="{{${k}}}"
        content="${content//"$placeholder"/"$v"}"
    done
    printf '%s\n' "$content" > "$out"
}

mkdir -p "$RUNTIME_DIR"
RUNTIME_DIR="$(cd "$RUNTIME_DIR" && pwd)"

# 1. 布局
step "Preparing runtime layout / 准备运行时布局: $RUNTIME_DIR"
mkdir -p \
    "$RUNTIME_DIR/modules/frankenphp" \
    "$RUNTIME_DIR/modules/mysql" \
    "$RUNTIME_DIR/modules/redis" \
    "$RUNTIME_DIR/modules/python" \
    "$RUNTIME_DIR/modules/composer" \
    "$RUNTIME_DIR/modules/agent" \
    "$RUNTIME_DIR/modules/control-panel/web" \
    "$RUNTIME_DIR/modules/templates" \
    "$RUNTIME_DIR/bin" \
    "$RUNTIME_DIR/etc" \
    "$RUNTIME_DIR/etc/caddy.d" \
    "$RUNTIME_DIR/logs" \
    "$RUNTIME_DIR/var/mysql" \
    "$RUNTIME_DIR/var/redis"

# v0.8.2 应用目录结构：apps/<app>/{htdocs,config,src,var}
# 只有 apps/<app>/htdocs 是 Web 根；config/src/var 位于其上一级，不会被 Caddy 直接提供。
DEFAULT_APP="$RUNTIME_DIR/apps/default"
DEFAULT_HTDOCS="$DEFAULT_APP/htdocs"
mkdir -p "$DEFAULT_APP/htdocs" "$DEFAULT_APP/config" "$DEFAULT_APP/src" "$DEFAULT_APP/var"

# 旧布局兼容：把根目录 htdocs/ 迁移为 apps/default/htdocs。
# - 裸机安装：迁移后 htdocs 变为相对符号链接（旧路径继续可用）
# - Docker / bind mount：保留 htdocs 目录（卷挂载点不能替换），只复制内容
if [[ -L "$RUNTIME_DIR/htdocs" ]]; then
    :
elif [[ -d "$RUNTIME_DIR/htdocs" ]]; then
    if [[ -n "$(ls -A "$RUNTIME_DIR/htdocs" 2>/dev/null || true)" ]]; then
        step "migrating legacy htdocs to apps/default/htdocs / 迁移旧 htdocs ..."
        cp -a "$RUNTIME_DIR/htdocs/." "$DEFAULT_HTDOCS/" 2>/dev/null || \
            warn "legacy htdocs migration failed / 旧 htdocs 迁移失败"
        keep_mount=0
        if [[ -f /.dockerenv ]]; then
            keep_mount=1
        elif command -v mountpoint >/dev/null 2>&1 && mountpoint -q "$RUNTIME_DIR/htdocs"; then
            keep_mount=1
        fi
        if [[ "$keep_mount" -eq 0 ]]; then
            rm -rf "$RUNTIME_DIR/htdocs"
            ln -s "apps/default/htdocs" "$RUNTIME_DIR/htdocs" 2>/dev/null || mkdir -p "$RUNTIME_DIR/htdocs"
        fi
    else
        rmdir "$RUNTIME_DIR/htdocs" 2>/dev/null || true
        ln -s "apps/default/htdocs" "$RUNTIME_DIR/htdocs" 2>/dev/null || mkdir -p "$RUNTIME_DIR/htdocs"
    fi
else
    ln -s "apps/default/htdocs" "$RUNTIME_DIR/htdocs" 2>/dev/null || mkdir -p "$RUNTIME_DIR/htdocs"
fi

# 2. 组件就位（安装包场景全部已存在；开发/构建场景从缓存补齐）
COMPONENT_DIR="$SCRIPT_DIR/../../config"
FRANKENPHP_VERSION="$(json_version "$VERSIONS_FILE" frankenphp)"
FRANKENPHP_PHP_VERSION="$(json_component_field "$VERSIONS_FILE" frankenphp phpVersion)"
FRANKENPHP_CACHE_FILE="$(json_component_field "$VERSIONS_FILE" frankenphp cacheFile)"
MYSQL_VERSION="$(json_version "$VERSIONS_FILE" mysql)"
REDIS_VERSION="$(json_version "$VERSIONS_FILE" redis)"
COMPOSER_VERSION="$(json_version "$VERSIONS_FILE" composer)"
PYTHON_VERSION="$(json_version "$VERSIONS_FILE" python)"

extract_nested() { # 提升顶层单目录，保持扁平布局
    local dir="$1"
    local entries
    entries=("$dir"/*)
    if [[ ${#entries[@]} -eq 1 && -d "${entries[0]}" ]]; then
        local nested="${entries[0]}"
        cp -a "$nested/." "$dir/"
        rm -rf "$nested"
    fi
}

if [[ -d "$CACHE_DIR" ]]; then
    # FrankenPHP：源码 -> 定制编译（精简扩展 + Souin + UPX；已有二进制则跳过）
    if [[ ! -x "$RUNTIME_DIR/modules/frankenphp/frankenphp" ]]; then
        step "Building FrankenPHP $FRANKENPHP_VERSION (custom build / 定制构建)..."
        FRAMPP_PHP_VERSION="$FRANKENPHP_PHP_VERSION" \
        bash "$SCRIPT_DIR/build-frankenphp.sh" \
            "$CACHE_DIR/$FRANKENPHP_CACHE_FILE" \
            "$RUNTIME_DIR/modules/frankenphp" \
            "$FRANKENPHP_VERSION"
    fi

    # MySQL 8.0：官方通用包 -> 裁剪（x86_64 glibc 2.17 minimal / aarch64 glibc 2.28）
    if [[ ! -x "$RUNTIME_DIR/modules/mysql/bin/mysqld" ]]; then
        step "Trimming MySQL $MYSQL_VERSION ($FRAMPP_ARCH / 裁剪)..."
        FRAMPP_TARGET_ARCH="$FRAMPP_ARCH" \
        bash "$SCRIPT_DIR/trim-mysql.sh" \
            "$CACHE_DIR/$MYSQL_CACHE_FILE" \
            "$RUNTIME_DIR/modules/mysql" \
            "$MYSQL_VERSION"
    fi

    # Redis：官方源码 -> 静态编译（已有二进制则跳过）
    if [[ ! -x "$RUNTIME_DIR/modules/redis/redis-server" ]]; then
        step "Building Redis $REDIS_VERSION (static / 静态)..."
        mkdir -p "$RUNTIME_DIR/modules/redis"
        bash "$SCRIPT_DIR/build-redis.sh" \
            "$CACHE_DIR/redis-8.10.1.tar.gz" \
            "$RUNTIME_DIR/modules/redis" \
            "$REDIS_VERSION"
    fi

    # Python：独立精简运行时（install_only_stripped + 二次精简）
    if [[ ! -x "$RUNTIME_DIR/modules/python/bin/python3" ]]; then
        step "Preparing Python $PYTHON_VERSION (standalone runtime / 精简独立运行时)..."
        bash "$SCRIPT_DIR/build-python.sh" \
            "$CACHE_DIR/$PYTHON_CACHE_FILE" \
            "$RUNTIME_DIR/modules/python" \
            "$PYTHON_VERSION"
    fi
fi

# 3. Composer / Adminer（单文件组件）
if [[ ! -f "$RUNTIME_DIR/modules/composer/composer.phar" && -f "$CACHE_DIR/composer.phar" ]]; then
    cp "$CACHE_DIR/composer.phar" "$RUNTIME_DIR/modules/composer/composer.phar"
fi
if [[ ! -f "$DEFAULT_HTDOCS/adminer.php" ]]; then
    if [[ -f "$CACHE_DIR/adminer-6.0.1.php" ]]; then
        cp "$CACHE_DIR/adminer-6.0.1.php" "$DEFAULT_HTDOCS/adminer.php"
    elif [[ -f "$RUNTIME_DIR/share/adminer.php" ]]; then
        cp "$RUNTIME_DIR/share/adminer.php" "$DEFAULT_HTDOCS/adminer.php"
    fi
fi

# 4. 项目模板 / 默认站点首页
TPL_SRC=""
if [[ -d "$RUNTIME_DIR/share/templates/project-minimal" ]]; then
    TPL_SRC="$RUNTIME_DIR/share/templates"
elif [[ -d "$COMPONENT_DIR/../templates/project-minimal" ]]; then
    TPL_SRC="$COMPONENT_DIR/../templates"
elif [[ -d "$RUNTIME_DIR/installer/templates/project-minimal" ]]; then
    TPL_SRC="$RUNTIME_DIR/installer/templates"
fi
if [[ -n "$TPL_SRC" ]]; then
    if [[ ! -d "$RUNTIME_DIR/modules/templates/project-minimal" ]]; then
        cp -a "$TPL_SRC/project-minimal" "$RUNTIME_DIR/modules/templates/"
    fi
    if [[ ! -f "$DEFAULT_HTDOCS/index.php" ]]; then
        cp "$TPL_SRC/htdocs/index.php" "$DEFAULT_HTDOCS/index.php"
    fi
fi

# 5. 随机密钥（仅首次生成）
SECRETS_FILE="$RUNTIME_DIR/var/secrets.json"
if [[ ! -f "$SECRETS_FILE" ]]; then
    step "Generating secrets / 生成随机密钥 ..."
    cat > "$SECRETS_FILE" <<EOF
{
    "mysql_root_password": "$(gen_hex 24)",
    "mysql_readonly_password": "$(gen_hex 24)",
    "redis_password": "$(gen_hex 24)",
    "panel_token": "$(gen_hex 16)",
    "panel_admin_password": "$(gen_hex 16)"
}
EOF
elif ! grep -q '"mysql_root_password"' "$SECRETS_FILE"; then
    # 升级兼容：0.6.0 及更早只有 mariadb_* 键，补充 mysql_* 密钥
    step "Upgraded runtime: adding MySQL secrets / 升级运行时：补充 MySQL 密钥 ..."
    FRAMPP_SECRETS_FILE="$SECRETS_FILE" \
    FRAMPP_ROOT_PW="$(gen_hex 24)" \
    FRAMPP_RO_PW="$(gen_hex 24)" \
        php_cli -r '
            $f = getenv("FRAMPP_SECRETS_FILE");
            $d = json_decode((string) file_get_contents($f), true);
            $d["mysql_root_password"] = getenv("FRAMPP_ROOT_PW");
            $d["mysql_readonly_password"] = getenv("FRAMPP_RO_PW");
            file_put_contents($f, json_encode($d, JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . PHP_EOL);
        ' || warn "failed to add MySQL secrets / MySQL 密钥补充失败"
fi

# 读取密钥（供配置模板 / 数据库初始化使用）
secret() { # secret <key>
    awk -v k="$1" '
        $0 ~ "\"" k "\"[[:space:]]*:" {
            v=$0; sub(/^.*:[[:space:]]*"/, "", v); sub(/".*$/, "", v); print v; exit
        }
    ' "$SECRETS_FILE"
}
ROOT_PW="$(secret mysql_root_password)"
RO_PW="$(secret mysql_readonly_password)"
REDIS_PW="$(secret redis_password)"

json_value() { # json_value <file> <key>
    awk -v k="$2" '
        $0 ~ "\"" k "\"[[:space:]]*:" {
            v=$0; sub(/^.*:[[:space:]]*"/, "", v); sub(/".*$/, "", v); print v; exit
        }
    ' "$1"
}

# 6. 配置文件（模板 -> 运行时）
step "Generating configs / 生成配置 ..."
TPL_DIR="$RUNTIME_DIR/share/templates"
if [[ ! -f "$TPL_DIR/php.ini.linux.template" && -d "$COMPONENT_DIR/../templates" ]]; then
    TPL_DIR="$COMPONENT_DIR/../templates"
fi
if [[ ! -f "$TPL_DIR/php.ini.linux.template" && -d "$RUNTIME_DIR/installer/templates" ]]; then
    TPL_DIR="$RUNTIME_DIR/installer/templates"
fi

json_bool() { # json_bool <file> <key>
    awk -v k="$2" '
        $0 ~ "\"" k "\"[[:space:]]*:" {
            v=$0
            sub(/^.*:[[:space:]]*/, "", v)
            sub(/[,}[:space:]].*$/, "", v)
            print v
            exit
        }
    ' "$1"
}

SECURITY_CONFIG="$RUNTIME_DIR/etc/security.json"
if [[ ! -f "$SECURITY_CONFIG" ]]; then
    cp "$TPL_DIR/security.json.template" "$SECURITY_CONFIG"
    step "Security config generated / 已生成安全配置: $SECURITY_CONFIG"
fi
SECURITY_SCHEMA="$(json_bool "$SECURITY_CONFIG" schema)"
[[ -z "$SECURITY_SCHEMA" ]] && SECURITY_SCHEMA=1
if [[ "$SECURITY_SCHEMA" != "1" ]]; then
    echo "Unsupported security config schema / 不支持的安全配置版本: $SECURITY_SCHEMA" >&2
    exit 1
fi
SERVER_HEADER="$(json_value "$SECURITY_CONFIG" serverHeader)"
SESSION_NAME="$(json_value "$SECURITY_CONFIG" sessionName)"
[[ -z "$SESSION_NAME" ]] && SESSION_NAME="app_session"
STRIP_PHP_HEADERS="$(json_bool "$SECURITY_CONFIG" stripPhpHeaders)"
STRIP_FRAMEWORK_HEADERS="$(json_bool "$SECURITY_CONFIG" stripFrameworkHeaders)"
DENY_DIRECT_PHP="$(json_bool "$SECURITY_CONFIG" denyDirectPhp)"
DENY_PROTECTED_ARTIFACTS="$(json_bool "$SECURITY_CONFIG" denyProtectedArtifacts)"
[[ -z "$STRIP_PHP_HEADERS" ]] && STRIP_PHP_HEADERS=true
[[ -z "$STRIP_FRAMEWORK_HEADERS" ]] && STRIP_FRAMEWORK_HEADERS=true
[[ -z "$DENY_DIRECT_PHP" ]] && DENY_DIRECT_PHP=false
[[ -z "$DENY_PROTECTED_ARTIFACTS" ]] && DENY_PROTECTED_ARTIFACTS=true
if ((${#SERVER_HEADER} > 64)) || [[ "$SERVER_HEADER" == *$'\n'* ]] || \
    [[ "$SERVER_HEADER" == *'"'* ]] || [[ "$SERVER_HEADER" == *'\'* ]]; then
    echo "security.json: serverHeader contains unsafe characters / 包含不安全字符" >&2
    exit 1
fi
if [[ ! "$SESSION_NAME" =~ ^[A-Za-z][A-Za-z0-9_-]{0,63}$ ]]; then
    echo "security.json: sessionName is invalid / 会话 Cookie 名无效" >&2
    exit 1
fi
for bool_name in STRIP_PHP_HEADERS STRIP_FRAMEWORK_HEADERS DENY_DIRECT_PHP DENY_PROTECTED_ARTIFACTS; do
    bool_value="${!bool_name}"
    if [[ "$bool_value" != "true" && "$bool_value" != "false" ]]; then
        echo "security.json: $bool_name must be true or false / 必须是布尔值" >&2
        exit 1
    fi
done

security_indent=$'\t\t'
SERVER_HEADER_LINE="${security_indent}-Server"
if [[ -n "$SERVER_HEADER" ]]; then
    SERVER_HEADER_LINE="${security_indent}Server \"${SERVER_HEADER}\""
fi
PHP_HEADER_REMOVALS=""
if [[ "$STRIP_PHP_HEADERS" == "true" ]]; then
    PHP_HEADER_REMOVALS="${security_indent}-X-Powered-By
${security_indent}-X-Powered-By-PHP
${security_indent}-Via"
fi
FRAMEWORK_HEADER_REMOVALS=""
if [[ "$STRIP_FRAMEWORK_HEADERS" == "true" ]]; then
    FRAMEWORK_HEADER_REMOVALS="${security_indent}-X-Runtime
${security_indent}-X-Debug-Token
${security_indent}-X-Debug-Token-Link
${security_indent}-X-AspNet-Version
${security_indent}-X-AspNetMvc-Version
${security_indent}-X-Generator"
fi
DIRECT_PHP_BLOCK=""
if [[ "$DENY_DIRECT_PHP" == "true" ]]; then
    DIRECT_PHP_BLOCK=$'\t@frampp_direct_php path *.php\n\thandle @frampp_direct_php {\n\t\trespond "Not Found" 404\n\t}'
fi
PROTECTED_ARTIFACT_BLOCK=""
if [[ "$DENY_PROTECTED_ARTIFACTS" == "true" ]]; then
    PROTECTED_ARTIFACT_BLOCK=$'\t@frampp_protected_artifacts path *.fpoc *.far *.key\n\thandle @frampp_protected_artifacts {\n\t\trespond "Not Found" 404\n\t}'
fi

# 传输模式：默认 tcp；已存在的运行时保留其模式（sock 为 unix socket，仅 Linux）
MODE="tcp"
if [[ -f "$RUNTIME_DIR/var/runtime.json" ]]; then
    MODE="$(json_value "$RUNTIME_DIR/var/runtime.json" mode)"
    [[ -z "$MODE" ]] && MODE="tcp"
fi
RUN_DIR="$RUNTIME_DIR/var/run"
ADMIN_ADDR="127.0.0.1:2019"
UNIX_SOCKET_CONF=""
MYSQL_SOCKET=""
REDIS_LISTEN_PORT="$REDIS_PORT"
if [[ "$MODE" == "sock" ]]; then
    mkdir -p "$RUN_DIR"
    ADMIN_ADDR="unix//$RUN_DIR/admin.sock"
    UNIX_SOCKET_CONF="unixsocket $RUN_DIR/redis.sock
unixsocketperm 700"
    MYSQL_SOCKET="$RUN_DIR/mysql.sock"
    REDIS_LISTEN_PORT="0"
fi

fill_template "$TPL_DIR/php.ini.linux.template" "$RUNTIME_DIR/etc/php.ini" \
    MYSQL_SOCKET "$MYSQL_SOCKET" \
    SESSION_NAME "$SESSION_NAME" \
    OPCACHE_FILE_CACHE "$RUNTIME_DIR/var/opcache"
mkdir -p "$RUNTIME_DIR/var/opcache"
chmod 700 "$RUNTIME_DIR/var/opcache"

fill_template "$TPL_DIR/redis.conf.template" "$RUNTIME_DIR/etc/redis.conf" \
    REDIS_PASSWORD "$REDIS_PW" \
    DATA_DIR "$RUNTIME_DIR/var/redis" \
    LOG_FILE "$RUNTIME_DIR/logs/redis.log" \
    UNIX_SOCKET_CONF "$UNIX_SOCKET_CONF" \
    REDIS_PORT "$REDIS_LISTEN_PORT"

# IP 访问控制（Linux 定制构建内置 caddy-access-filter v1.2.1）
ACCESS_CONFIG="$RUNTIME_DIR/etc/access.json"
ACCESS_RULES="$RUNTIME_DIR/etc/access-filter.rules"
if [[ ! -f "$ACCESS_CONFIG" ]]; then
    cat > "$ACCESS_CONFIG" <<EOF
{
    "enabled": true,
    "supported": true,
    "default_action": "allow",
    "geoip_db": "",
    "geoip_format": ""
}
EOF
fi
if [[ ! -f "$ACCESS_RULES" ]]; then
    printf '# FRAMPP IP 访问规则 / IP access rules\n# 格式 / format: <IP|CIDR|code:XX> <allow|block>\n' > "$ACCESS_RULES"
fi
CADDY_D="$RUNTIME_DIR/etc/caddy.d"
if [[ ! -f "$CADDY_D/00-default.caddy" ]]; then
    printf '# 在此目录放置额外的站点配置（*.caddy）\n# Place additional site configs (*.caddy) in this directory.\n' \
        > "$CADDY_D/00-default.caddy"
fi

ACCESS_ENABLED="$(json_value "$ACCESS_CONFIG" enabled)"
ACCESS_DEFAULT="$(json_value "$ACCESS_CONFIG" default_action)"
[[ -z "$ACCESS_DEFAULT" ]] && ACCESS_DEFAULT="allow"
GEOIP_DB="$(json_value "$ACCESS_CONFIG" geoip_db)"
GEOIP_FORMAT="$(json_value "$ACCESS_CONFIG" geoip_format)"

ACCESS_CADDY="$RUNTIME_DIR/etc/access-filter.caddy"
if [[ "$ACCESS_ENABLED" == "true" ]]; then
    {
        echo "access {"
        echo "    name frampp_access"
        echo "    rules file $ACCESS_RULES"
        echo "    default_action $ACCESS_DEFAULT"
        if [[ -n "$GEOIP_DB" ]]; then
            echo "    geoip {"
            echo "        database $GEOIP_DB"
            echo "        format ${GEOIP_FORMAT:-mmdb}"
            echo "    }"
        fi
        echo "}"
    } > "$ACCESS_CADDY"
    ACCESS_IMPORT="import $ACCESS_CADDY"
else
    printf '# access-filter disabled\n' > "$ACCESS_CADDY"
    ACCESS_IMPORT="# access-filter disabled"
fi

# pogo_scheduler v0.2.0（Linux 定制构建）：默认关闭；编辑 etc/scheduler.caddy 后重启 FrankenPHP 生效。
# Scheduler events are written to logs/frankenphp.log (Caddy logger).
SCHEDULER_CADDY="$RUNTIME_DIR/etc/scheduler.caddy"
if [[ ! -f "$SCHEDULER_CADDY" ]]; then
    cat > "$SCHEDULER_CADDY" <<'EOF'
# FRAMPP scheduler (pogo_scheduler v0.2.0, Linux custom build only)
# Default: disabled (comments only). Uncomment the block and restart FrankenPHP.
# 默认关闭（仅注释）；取消注释并重启 FrankenPHP 后生效。
# Each job has an independent schedule and overlap policy.
# 每个 job 使用独立的时间表与重叠策略。
#
# HTTP jobs are recommended: no shell, handled by the PHP worker pipeline.
# pogo_scheduler {
#     shutdown_grace 30s
#
#     job heartbeat {
#         mode http
#         url http://127.0.0.1:8080/scheduler/heartbeat
#         header User-Agent "Mozilla/5.0 (compatible; Application)"
#         interval 1m
#         timeout 30s
#         overlap skip
#     }
#
#     job nightly {
#         mode http
#         url http://127.0.0.1:8080/scheduler/nightly
#         header User-Agent "Mozilla/5.0 (compatible; Application)"
#         schedule "0 3 * * *"
#         timeout 10m
#         overlap skip
#     }
# }
#
# Command jobs remain available but are disabled by default:
# 命令任务仍受支持，但默认示例中不启用：
#     job cleanup {
#         mode command
#         command /opt/frampp/modules/frankenphp/php /opt/frampp/apps/default/bin/console cleanup
#         dir /opt/frampp
#         interval 5m
#         timeout 2m
#         overlap skip
#     }
#
# v0.1.0 top-level single-job syntax remains compatible. Do not mix top-level
# job options with `job` blocks. v0.1.0 顶层单任务语法仍兼容，不可混用。
EOF
fi
SCHEDULER_IMPORT="import $SCHEDULER_CADDY"

CADDY_PANEL_ROOT="$RUNTIME_DIR/modules/caddy-panel/public"
fill_template "$TPL_DIR/Caddyfile.template" "$RUNTIME_DIR/etc/global.caddy" \
    HTDOCS "$DEFAULT_HTDOCS" \
    PANEL_ROOT "$RUNTIME_DIR/modules/control-panel/web" \
    CADDY_PANEL_ROOT "$CADDY_PANEL_ROOT" \
    LOGS_DIR "$RUNTIME_DIR/logs" \
    ACCESS_IMPORT "$ACCESS_IMPORT" \
    SCHEDULER_IMPORT "$SCHEDULER_IMPORT" \
    ADMIN_ADDR "$ADMIN_ADDR" \
    SERVER_HEADER_LINE "$SERVER_HEADER_LINE" \
    PHP_HEADER_REMOVALS "$PHP_HEADER_REMOVALS" \
    FRAMEWORK_HEADER_REMOVALS "$FRAMEWORK_HEADER_REMOVALS" \
    DIRECT_PHP_BLOCK "$DIRECT_PHP_BLOCK" \
    PROTECTED_ARTIFACT_BLOCK "$PROTECTED_ARTIFACT_BLOCK" \
    SESSION_NAME "$SESSION_NAME"
{
    printf '# Assembled by FRAMPP / caddy-panel (global + caddy.d)\n\n' > "$RUNTIME_DIR/etc/Caddyfile"
    cat "$RUNTIME_DIR/etc/global.caddy" >> "$RUNTIME_DIR/etc/Caddyfile"
    if ls "$CADDY_D"/*.caddy >/dev/null 2>&1; then
        printf '\nimport "%s/*.caddy"\n' "$CADDY_D" >> "$RUNTIME_DIR/etc/Caddyfile"
    fi
}

# caddy-panel（v0.8.0）：8081 管理界面子路由 /panel 的初始化（预置 bootstrap / config / 管理员）
if [[ -d "$RUNTIME_DIR/modules/caddy-panel" && -f "$RUNTIME_DIR/modules/caddy-panel/bin/panel" ]]; then
    PANEL_MOD="$RUNTIME_DIR/modules/caddy-panel"
    cat > "$PANEL_MOD/public/panel.bootstrap.php" <<EOF
<?php
define('APP_ROOT', '$RUNTIME_DIR/modules/caddy-panel');
define('PANEL_BASE', '/panel/');
EOF
    if [[ "$MODE" == "sock" ]]; then
        PANEL_ADMIN_API="unix://$RUN_DIR/admin.sock"
    else
        PANEL_ADMIN_API="http://127.0.0.1:2019"
    fi
    PANEL_ADMIN_PW="$(secret panel_admin_password)"
    if [[ -z "$PANEL_ADMIN_PW" ]]; then
        PANEL_ADMIN_PW="$(gen_hex 16)"
        FRAMPP_SECRETS_FILE="$SECRETS_FILE" FRAMPP_PANEL_PW="$PANEL_ADMIN_PW" \
            php_cli -r '
                $f = getenv("FRAMPP_SECRETS_FILE");
                $d = json_decode((string) file_get_contents($f), true);
                if (!isset($d["panel_admin_password"])) {
                    $d["panel_admin_password"] = getenv("FRAMPP_PANEL_PW");
                    file_put_contents($f, json_encode($d, JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . PHP_EOL);
                }
            '
    fi
    cat > "$PANEL_MOD/config.php" <<EOF
<?php
// caddy-panel 配置（由 FRAMPP init 生成；管理界面 http://127.0.0.1:8081/panel）
return array (
  'auth' => array (
    'allow_local_auto_login' => true,
    'setup_token' => '',
  ),
  'caddy' => array (
    'admin_api' => '$PANEL_ADMIN_API',
    'caddyfile' => '$RUNTIME_DIR/etc/Caddyfile',
    'fragments_dir' => '$RUNTIME_DIR/etc/caddy.d',
    'global_file' => '$RUNTIME_DIR/etc/global.caddy',
    'data_dir' => '',
    'log_file' => '$RUNTIME_DIR/logs/frankenphp-access.log',
  ),
  'panel' => array (
    'name' => 'caddy-panel',
    'listen' => '127.0.0.1:8080',
  ),
);
EOF
    if [[ ! -f "$PANEL_MOD/var/installed" ]]; then
        PANEL_ADMIN_PW="$PANEL_ADMIN_PW" PANEL_ADMIN_API="$PANEL_ADMIN_API" \
            php_cli "$PANEL_MOD/bin/panel" install \
                --username=admin --password="$PANEL_ADMIN_PW" --admin-api="$PANEL_ADMIN_API" || \
            warn "caddy-panel init failed / caddy-panel 初始化失败"
    fi
fi

# 运行时命令包装与符号链接
RUNTIME_BIN_SRC="$RUNTIME_DIR/installer/runtime/bin"
if [[ ! -d "$RUNTIME_BIN_SRC" && -d "$ROOT/installer/runtime/bin" ]]; then
    RUNTIME_BIN_SRC="$ROOT/installer/runtime/bin"
fi
# 安装包内 bin/ 已直接携带包装器；开发/旧布局下补齐缺失的命令
if [[ -d "$RUNTIME_BIN_SRC" ]]; then
    for _f in frampp php composer python pip env uninstall framppd install-systemd frampp-mcp; do
        if [[ ! -f "$RUNTIME_DIR/bin/$_f" && -f "$RUNTIME_BIN_SRC/$_f" ]]; then
            cp -f "$RUNTIME_BIN_SRC/$_f" "$RUNTIME_DIR/bin/"
        fi
    done
fi
ln -sfn "$RUNTIME_DIR/modules/frankenphp/frankenphp" "$RUNTIME_DIR/bin/frankenphp" 2>/dev/null || true
ln -sfn "$RUNTIME_DIR/modules/mysql/bin/mysql" "$RUNTIME_DIR/bin/mysql" 2>/dev/null || true
ln -sfn "$RUNTIME_DIR/modules/mysql/bin/mysqladmin" "$RUNTIME_DIR/bin/mysqladmin" 2>/dev/null || true
ln -sfn "$RUNTIME_DIR/modules/mysql/bin/mysqldump" "$RUNTIME_DIR/bin/mysqldump" 2>/dev/null || true
ln -sfn "$RUNTIME_DIR/modules/mysql/bin/mysqlcheck" "$RUNTIME_DIR/bin/mysqlcheck" 2>/dev/null || true
ln -sfn "$RUNTIME_DIR/modules/redis/redis-cli" "$RUNTIME_DIR/bin/redis-cli" 2>/dev/null || true
# LAMPP 风格根目录总控命令：frampp -> bin/frampp（打包阶段已创建；解压/手工拷贝时兜底）
ln -sfn "$RUNTIME_DIR/bin/frampp" "$RUNTIME_DIR/frampp" 2>/dev/null || true

# systemd 单元（安装后可用 bin/install-systemd 安装）
SYSTEMD_TPL="$RUNTIME_DIR/share/templates/frampp.service.template"
if [[ ! -f "$SYSTEMD_TPL" && -f "$RUNTIME_DIR/installer/runtime/frampp.service.template" ]]; then
    SYSTEMD_TPL="$RUNTIME_DIR/installer/runtime/frampp.service.template"
fi
if [[ ! -f "$SYSTEMD_TPL" && -f "$ROOT/installer/runtime/frampp.service.template" ]]; then
    SYSTEMD_TPL="$ROOT/installer/runtime/frampp.service.template"
fi
if [[ -f "$SYSTEMD_TPL" ]]; then
    sed -e "s|__FRAMPP_HOME__|$RUNTIME_DIR|g" \
        -e "s|__FRAMPP_USER__|$(id -un)|g" \
        -e "s|__FRAMPP_GROUP__|$(id -gn)|g" \
        "$SYSTEMD_TPL" \
        > "$RUNTIME_DIR/etc/frampp.service"
fi

# 可执行位（解压 umask 差异兜底）
chmod +x \
    "$RUNTIME_DIR/modules/frankenphp/frankenphp" \
    "$RUNTIME_DIR/modules/redis/redis-server" \
    "$RUNTIME_DIR/modules/redis/redis-cli" \
    "$RUNTIME_DIR/bin"/* \
    "$RUNTIME_DIR/bin/init.sh" \
    "$RUNTIME_DIR/bin/docker-entrypoint.sh" \
    "$RUNTIME_DIR/bin/docker-healthcheck.sh" 2>/dev/null || true
if [[ -d "$RUNTIME_DIR/modules/mysql/bin" ]]; then
    chmod +x "$RUNTIME_DIR/modules/mysql/bin"/* 2>/dev/null || true
fi
if [[ -d "$RUNTIME_DIR/modules/mysql/lib/plugin" ]]; then
    chmod +x "$RUNTIME_DIR/modules/mysql/lib/plugin"/* 2>/dev/null || true
fi
if [[ -d "$RUNTIME_DIR/modules/python/bin" ]]; then
    chmod +x "$RUNTIME_DIR/modules/python/bin"/* 2>/dev/null || true
fi

# 7. MySQL 数据目录初始化
DB_INITIALIZED=0
MYSQL_BIN="$RUNTIME_DIR/modules/mysql/bin"
MYSQLD="$MYSQL_BIN/mysqld"
FRANKENPHP_BIN="$RUNTIME_DIR/modules/frankenphp/frankenphp"

check_mysql_dependencies() {
    [[ -x "$MYSQLD" ]] || return 0
    command -v ldd >/dev/null 2>&1 || return 0
    local missing
    missing="$(ldd "$MYSQLD" 2>/dev/null | awk '/not found/ {print $1}' | sort -u | tr '\n' ' ')"
    if [[ -n "$missing" ]]; then
        echo "ERROR: mysqld is missing runtime libraries: $missing" >&2
        echo "Ubuntu/Debian: sudo apt install libaio1t64 libnuma1" >&2
        echo "RHEL/Rocky/Alma: sudo dnf install libaio numactl-libs" >&2
        echo "If only libaio.so.1t64 is present, create the compatibility link documented in docs/user/README.md." >&2
        exit 1
    fi
}

check_mysql_dependencies

# 通过 PHP PDO（mysqlnd，走 unix socket）执行引导 SQL。
# 避免依赖 mysql CLI 在新发行版缺 libtinfo.so.5 的问题；服务端本身不依赖 ncurses。
mysql_php() { # mysql_php <socket> <password> <sql-file 或 "-">
    local sock="$1" pw="$2" sql="$3"
    FRAMPP_BOOT_SOCKET="$sock" FRAMPP_BOOT_PW="$pw" FRAMPP_BOOT_SQL="$sql" \
        PHPRC="$RUNTIME_DIR/etc/php.ini" \
        php_cli -r '
            $sock = getenv("FRAMPP_BOOT_SOCKET");
            $pw = getenv("FRAMPP_BOOT_PW");
            $sql = getenv("FRAMPP_BOOT_SQL");
            $pdo = new PDO(
                "mysql:unix_socket=$sock;charset=utf8mb4",
                "root",
                $pw,
                [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_TIMEOUT => 5]
            );
            if ($sql !== "" && $sql !== "-") {
                $pdo->exec((string) file_get_contents($sql));
            } else {
                $pdo->query("SELECT 1");
            }
        '
}

if [[ "$SKIP_DB_INIT" -eq 0 && -x "$MYSQLD" ]]; then
    DATADIR="$RUNTIME_DIR/var/mysql"
    # 0.6.0 及以前的 MariaDB 数据目录与 MySQL 8.0 不兼容：
    # 检测到旧数据（有 mysql/ 但无 MySQL 8.0 的 mysql.ibd）时，整体移到备份目录保留，
    # 然后重建 MySQL 数据目录（用户可手动导入备份数据）。
    if [[ -d "$DATADIR" && ! -f "$DATADIR/mysql.ibd" && -n "$(ls -A "$DATADIR" 2>/dev/null || true)" ]]; then
        BACKUP_DIR="$RUNTIME_DIR/var/mysql-mariadb-backup-$(date +%Y%m%d%H%M%S)"
        step "Incompatible legacy datadir backed up / 检测到不兼容的旧数据库数据目录，已备份: $BACKUP_DIR"
        mv "$DATADIR" "$BACKUP_DIR"
        mkdir -p "$DATADIR"
    fi
    if [[ ! -d "$DATADIR/mysql" || ! -f "$DATADIR/mysql.ibd" ]]; then
        step "Initializing MySQL datadir / 初始化 MySQL 数据目录 ..."
        mkdir -p "$DATADIR"
        "$MYSQLD" --no-defaults --initialize-insecure \
            --basedir="$RUNTIME_DIR/modules/mysql" \
            --datadir="$DATADIR" \
            --user="$(id -un)" \
            --log-error="$RUNTIME_DIR/logs/mysql-init.log" 2>&1 || \
            { cat "$RUNTIME_DIR/logs/mysql-init.log" 2>/dev/null || true; \
              echo "ERROR: mysqld --initialize-insecure failed / 初始化失败" >&2; \
              echo "DATADIR=$DATADIR db_initialized=$DB_INITIALIZED" >&2; \
              exit 1; }
    fi

    if [[ -d "$DATADIR/mysql" ]]; then
        # 幂等：已在之前初始化过（runtime.json 标记）则跳过账号引导
        DB_ALREADY_INIT=0
        if [[ -f "$RUNTIME_DIR/var/runtime.json" ]]; then
            DB_ALREADY_INIT="$(json_value "$RUNTIME_DIR/var/runtime.json" db_initialized)"
        fi
        if [[ "$DB_ALREADY_INIT" -eq 1 ]]; then
            DB_INITIALIZED=1
        else
        ERR_LOG="$RUNTIME_DIR/logs/mysql.err.log"
        BOOTSTRAP_LOG="$RUNTIME_DIR/logs/mysql-init-user.log"
        SQL_FILE="$RUNTIME_DIR/var/mysql-init.sql"
        RUN_DIR="$RUNTIME_DIR/var/run"
        BOOT_SOCKET="$RUN_DIR/mysql-init.sock"
        mkdir -p "$RUN_DIR"
        rm -f "$BOOT_SOCKET"
        cat > "$SQL_FILE" <<EOF
# 账号显式使用 mysql_native_password：caching_sha2 在非 TLS TCP 下需要 RSA 公钥，
# 会兼容性收窄 PHP（mysqlnd）/ Adminer / CLI 等客户端；FRAMPP 仅绑定 127.0.0.1。
ALTER USER 'root'@'localhost' IDENTIFIED WITH mysql_native_password BY '$ROOT_PW';
CREATE USER IF NOT EXISTS 'root'@'127.0.0.1' IDENTIFIED WITH mysql_native_password BY '$ROOT_PW';
GRANT ALL PRIVILEGES ON *.* TO 'root'@'127.0.0.1' WITH GRANT OPTION;
CREATE USER IF NOT EXISTS 'frampp_ro'@'127.0.0.1' IDENTIFIED WITH mysql_native_password BY '$RO_PW';
GRANT SELECT, SHOW VIEW ON *.* TO 'frampp_ro'@'127.0.0.1';
FLUSH PRIVILEGES;
EOF

        step "Bootstrapping MySQL accounts / 临时启动 MySQL 创建账号 ..."
        "$MYSQLD" --no-defaults \
            --basedir="$RUNTIME_DIR/modules/mysql" \
            --datadir="$DATADIR" \
            --skip-networking \
            --socket="$BOOT_SOCKET" \
            --user="$(id -un)" \
            --log-error="$ERR_LOG" &
        DB_PID=$!

        PORT_READY=0
        for _ in $(seq 1 60); do
            if [[ -S "$BOOT_SOCKET" ]]; then
                PORT_READY=1
                break
            fi
            sleep 0.5
        done

        if [[ "$PORT_READY" -eq 1 ]]; then
            if mysql_php "$BOOT_SOCKET" "" "$SQL_FILE" >> "$BOOTSTRAP_LOG" 2>&1; then
                # 用新密码验证后优雅关闭
                if mysql_php "$BOOT_SOCKET" "$ROOT_PW" "-" >> "$BOOTSTRAP_LOG" 2>&1; then
                    DB_INITIALIZED=1
                else
                    warn "MySQL password verification failed / 密码验证失败; see $BOOTSTRAP_LOG / 见日志"
                fi
            else
                warn "MySQL account init failed / 账号初始化失败; see $BOOTSTRAP_LOG / 见日志"
            fi
        else
            warn "MySQL not ready (socket: $BOOT_SOCKET); skipped read-only account / 未就绪，跳过只读账号创建; log / 日志: $ERR_LOG"
        fi
        # 优雅关闭（SIGTERM），兜底强杀
        if kill -0 "$DB_PID" 2>/dev/null; then
            kill -TERM "$DB_PID" 2>/dev/null || true
            for _ in $(seq 1 20); do
                kill -0 "$DB_PID" 2>/dev/null || break
                sleep 0.5
            done
            kill -9 "$DB_PID" 2>/dev/null || true
        fi
        rm -f "$SQL_FILE" "$BOOT_SOCKET"
        fi
    fi
fi

# 8. 运行时清单
step "Writing runtime manifest / 写入运行时清单 ..."
cat > "$RUNTIME_DIR/var/runtime.json" <<EOF
{
    "created_at": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
    "root": "$RUNTIME_DIR",
    "platform": "$FRAMPP_PLATFORM",
    "default_app": "default",
    "htdocs": "$DEFAULT_HTDOCS",
    "ports": { "http": $HTTP_PORT, "panel": $PANEL_PORT, "mysql": $MYSQL_PORT, "redis": $REDIS_PORT },
    "components": {
        "frankenphp": "$FRANKENPHP_VERSION",
        "php": "$FRANKENPHP_PHP_VERSION",
        "mysql": "$MYSQL_VERSION",
        "redis": "$REDIS_VERSION",
        "composer": "$COMPOSER_VERSION",
        "python": "$PYTHON_VERSION",
        "scheduler": "0.2.0",
        "opcode": "0.1.0"
    },
    "db_initialized": $DB_INITIALIZED
}
EOF

step "Done. Runtime ready / 完成，运行时就绪: $RUNTIME_DIR"
echo "DB_INITIALIZED=$DB_INITIALIZED"

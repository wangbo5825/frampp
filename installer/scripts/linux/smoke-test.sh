#!/usr/bin/env bash
#
# FRAMPP Linux 安装包冒烟测试（x86_64 / aarch64 共用）。
# 由 CI 在构建出 .run 之后调用；也可在本地解压后的目录中运行。
#
# 用法 / Usage:
#   smoke-test.sh <env> <glibc-baseline> [workspace-root]
#   例: smoke-test.sh linux-x86_64 2.17 "$GITHUB_WORKSPACE"
#       smoke-test.sh linux-aarch64 2.28 "$GITHUB_WORKSPACE"
#
set -euxo pipefail

ENV_NAME="${1:-linux-x86_64}"
GLIBC_BASELINE="${2:-2.17}"
WORKSPACE="${3:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"

cd dist/installer
PKG="$(ls frampp-*-"$ENV_NAME".run | head -n1)"
chmod +x "$PKG"
./"$PKG" --prefix "$PWD/frampp"
cd frampp

echo "=== legacy x86 CPU compatibility (Sandy Bridge: AVX, no AVX2) ==="
if [[ "$ENV_NAME" == "linux-x86_64" ]]; then
  if ! command -v qemu-x86_64 >/dev/null 2>&1; then
    if [[ "${FRAMPP_REQUIRE_CPU_COMPAT:-0}" == "1" ]]; then
      echo "QEMU_X86_64_MISSING"; exit 1
    fi
    echo "CPU_COMPAT_SKIPPED qemu-x86_64 not installed"
  else
    qemu-x86_64 -cpu SandyBridge ./modules/frankenphp/php -v
    qemu-x86_64 -cpu SandyBridge ./modules/frankenphp/frankenphp version
    echo "CPU_COMPAT_OK cpu=SandyBridge baseline=x86-64-v2"
  fi
fi

echo "=== env / platform ==="
uname -m
echo "=== init already ran inside .run; verify idempotent init ==="
./bin/frampp init
echo "=== Caddyfile ==="
cat etc/Caddyfile
echo "=== status ==="
./bin/frampp status --json || true
echo "=== version ==="
./bin/frampp version || true
PHP_FULL="$(./modules/frankenphp/php -r 'echo PHP_VERSION;' 2>/dev/null || true)"
echo "PHP_VERSION=$PHP_FULL"
if [[ "$PHP_FULL" != "8.6.0" ]]; then
  echo "PHP_VERSION_UNSAFE ($PHP_FULL != 8.6.0)"; exit 1
fi
echo "PHP_VERSION_OK $PHP_FULL"

if ! ./modules/frankenphp/php -r 'exit(function_exists("frampp_opcode_status") ? 0 : 1);'; then
  echo "OPCODE_LOADER_NOT_LOADED"; exit 1
fi
if ! ./modules/frankenphp/php -r '$s=frampp_opcode_status(); exit(($s["cache_dir"] ?? "") === ini_get("opcache.file_cache") ? 0 : 1);'; then
  echo "OPCODE_CACHE_DIR_MISMATCH"; exit 1
fi
echo "OPCODE_LOADER_OK"
if ! PHPRC="$PWD/etc/php.ini" ./modules/frankenphp/php -r '
    $expected = "Mozilla/5.0 (compatible; Application)";
    $enabled = static fn (string $key): bool => filter_var(ini_get($key), FILTER_VALIDATE_BOOLEAN);
    if ($enabled("expose_php") || $enabled("display_errors") || $enabled("display_startup_errors") || $enabled("html_errors")) {
        fwrite(STDERR, "PHP privacy flags are not disabled\n");
        exit(1);
    }
    if (ini_get("user_agent") !== $expected || ini_get("zend.exception_ignore_args") !== "1") {
        fwrite(STDERR, "PHP User-Agent or exception argument policy is not enforced\n");
        exit(1);
    }
'; then
  echo "PHP_FINGERPRINT_CONFIG_BAD"; exit 1
fi
echo "PHP_FINGERPRINT_CONFIG_OK"
FP_FULL="$(./modules/frankenphp/frankenphp version 2>&1 || true)"
echo "$FP_FULL"
FP_VER="$(printf '%s\n' "$FP_FULL" | sed -n 's/.*FrankenPHP v\([0-9][0-9.]*\).*/\1/p' | head -n1)"
if [[ -z "$FP_VER" ]] || [ "$(printf '%s\n%s\n' "1.14.1" "$FP_VER" | sort -V | head -n1)" != "1.14.1" ]; then
  echo "FRANKENPHP_VERSION_UNSAFE ($FP_VER < 1.14.1)"; exit 1
fi
echo "FRANKENPHP_VERSION_OK $FP_VER"
echo "=== root master command (LAMPP-style symlink) ==="
ls -la frampp
if [ ! -L frampp ] || [ ! -e frampp ]; then
  echo "ROOT_FRAMPP_LINK_MISSING"; exit 1
fi
./frampp version || true
echo "=== runtime.json platform ==="
grep -o '"platform": *"[^"]*"' var/runtime.json || true
echo "=== apps layout ==="
test -d apps/default/htdocs
test -d apps/default/config
test -d apps/default/src
test -d apps/default/var
test -f apps/default/htdocs/index.php
test -f apps/default/htdocs/adminer.php
test -L htdocs
readlink htdocs
echo "=== extensions ==="
./modules/frankenphp/php -r "printf('apcu=%s redis=%s mysqli=%s pdo_sqlite=%s simplexml=%s openssl=%s%s', extension_loaded('apcu')?'yes':'NO', extension_loaded('redis')?'yes':'NO', extension_loaded('mysqli')?'yes':'NO', extension_loaded('pdo_sqlite')?'yes':'NO', extension_loaded('simplexml')?'yes':'NO', extension_loaded('openssl')?'yes':'NO', PHP_EOL);" || true
echo "=== pogo_scheduler module ==="
./modules/frankenphp/frankenphp list-modules | grep -q 'pogo_scheduler' || { echo "SCHEDULER_MODULE_MISSING"; exit 1; }
echo "SCHEDULER_MODULE_OK"
echo "=== caddy version (require >= 2.11.4) ==="
CADDY_FULL="$(./modules/frankenphp/frankenphp version 2>&1 || true)"
echo "$CADDY_FULL"
CADDY_VER="$(printf '%s\n' "$CADDY_FULL" | sed -n 's/.*Caddy v\([0-9][0-9.]*\).*/\1/p' | head -n1)"
ver_ge() { # ver_ge <a> <b> => a >= b
  [ "$(printf '%s\n%s\n' "$2" "$1" | sort -V | head -n1)" = "$2" ]
}
if [[ -z "$CADDY_VER" ]]; then
  echo "CADDY_VERSION_UNKNOWN"; exit 1
fi
if ! ver_ge "$CADDY_VER" "2.11.4"; then
  echo "CADDY_VERSION_TOO_OLD ($CADDY_VER < 2.11.4)"; exit 1
fi
echo "CADDY_VERSION_OK $CADDY_VER"
echo "=== http 8080 (headers+body head) ==="
curl -sS -i --max-time 15 http://127.0.0.1:8080/ | head -n 30 || true
echo "=== http 8081 (headers+body head) ==="
curl -sS -i --max-time 15 http://127.0.0.1:8081/ | head -n 30 || true
echo "=== http 8081 direct /index.php (diagnostic) ==="
curl -sS -i --max-time 15 http://127.0.0.1:8081/index.php | head -n 20 || true
echo "=== http 8081 direct /action.php (diagnostic) ==="
curl -sS -i --max-time 15 http://127.0.0.1:8081/action.php | head -n 20 || true
echo "=== service err logs (diagnostic) ==="
tail -n 80 logs/frankenphp.err.log logs/mysql.err.log logs/redis.err.log 2>/dev/null || true
echo "=== panel must render (assert) ==="
PANEL_BODY="$(curl -sS --max-time 15 http://127.0.0.1:8081/ || true)"
if printf '%s' "$PANEL_BODY" | grep -q '<?php'; then
  echo "PANEL_SERVED_RAW_PHP"; exit 1
fi
if ! printf '%s' "$PANEL_BODY" | grep -q 'FRAMPP 控制面板'; then
  echo "PANEL_NOT_RENDERED"; exit 1
fi
echo "PANEL_OK"
assert_private_headers() {
  local url="$1"
  local headers
  local server_line
  headers="$(curl -sS -D - -o /dev/null --max-time 15 "$url" || true)"
  server_line="$(printf '%s\n' "$headers" | grep -Ei '^Server:' || true)"
  server_line="${server_line%$'\r'}"
  if [ -n "$server_line" ] && [ "$server_line" != "Server: Caddy" ]; then
    echo "HTTP_SERVER_HEADER_NOT_NEUTRAL url=$url"
    printf '%s\n' "$server_line"
    exit 1
  fi
  if printf '%s\n' "$headers" | grep -Eiq '^(X-Powered-By|X-Powered-By-PHP|Via):'; then
    echo "HTTP_FINGERPRINT_HEADER_LEAK url=$url"
    printf '%s\n' "$headers" | grep -Ei '^(X-Powered-By|X-Powered-By-PHP|Via):' || true
    exit 1
  fi
}
assert_private_headers http://127.0.0.1:8080/
assert_private_headers http://127.0.0.1:8081/

echo "=== static MIME and upload execution guards ==="
printf 'body{color:#123456}\n' > apps/default/htdocs/static-smoke.css
STATIC_HEADERS="$(curl -sS -D - -o var/static-smoke.css.body --max-time 15 http://127.0.0.1:8080/static-smoke.css || true)"
if ! printf '%s\n' "$STATIC_HEADERS" | grep -Eiq '^Content-Type:[[:space:]]*text/css'; then
  echo "STATIC_CSS_MIME_FAILED"; printf '%s\n' "$STATIC_HEADERS"; exit 1
fi
MISSING_STATIC_STATUS="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 15 http://127.0.0.1:8080/missing-smoke.css || true)"
if [ "$MISSING_STATIC_STATUS" != "404" ]; then
  echo "MISSING_STATIC_NOT_404 status=$MISSING_STATIC_STATUS"; exit 1
fi
mkdir -p apps/default/htdocs/uploads
printf '<?php echo "UPLOAD_EXECUTED";\n' > apps/default/htdocs/uploads/exec-smoke.php
UPLOAD_STATUS="$(curl -sS -o /dev/null -w '%{http_code}' --max-time 15 http://127.0.0.1:8080/uploads/exec-smoke.php || true)"
if [ "$UPLOAD_STATUS" != "404" ]; then
  echo "UPLOAD_EXECUTION_NOT_BLOCKED status=$UPLOAD_STATUS"; exit 1
fi
echo "STATIC_MIME_OK UPLOAD_GUARD_OK"

# Encrypted opcode: build one file, replace the source with a stub, then verify
# that the Web SAPI executes the authenticated bytecode.
cat > apps/default/htdocs/opcode-smoke.php <<'PHP'
<?php echo 'OPCODE_SMOKE_OK';
PHP
./bin/frampp protect build --app default --path htdocs/opcode-smoke.php >/dev/null
OPCODE_VERIFY="$(
  FRAMPP_OPCODE_ARTIFACT="$PWD/apps/default/var/opcode/artifacts/htdocs/opcode-smoke.php.fpoc" \
  FRAMPP_OPCODE_SOURCE="$PWD/apps/default/htdocs/opcode-smoke.php" \
  FRAMPP_OPCODE_KEY="$PWD/apps/default/var/opcode/opcode.key" \
  ./bin/php -r '$s=frampp_opcode_verify(getenv("FRAMPP_OPCODE_ARTIFACT"), getenv("FRAMPP_OPCODE_SOURCE"), getenv("FRAMPP_OPCODE_KEY")); echo is_array($s) ? "OPCODE_VERIFY_OK" : "OPCODE_VERIFY_FAILED";' 2>&1
)"
OPCODE_MTIME="$(stat -c %Y apps/default/htdocs/opcode-smoke.php)"
printf '<?php /* FRAMPP-OPC-STUB */ throw new RuntimeException("FRAMPP protected opcode failed to load");\n' > apps/default/htdocs/opcode-smoke.php
touch -d "@$OPCODE_MTIME" apps/default/htdocs/opcode-smoke.php
./bin/frampp restart frankenphp >/dev/null
OPCODE_HEADERS="$(curl -sS -D - -o /tmp/frampp-opcode-body --max-time 15 http://127.0.0.1:8080/opcode-smoke.php || true)"
OPCODE_CLI="$(./bin/php apps/default/htdocs/opcode-smoke.php 2>&1 || true)"
OPCODE_BODY="$(cat /tmp/frampp-opcode-body 2>/dev/null || true)"
rm -f /tmp/frampp-opcode-body
if [ "$OPCODE_BODY" != "OPCODE_SMOKE_OK" ]; then
  echo "OPCODE_EXECUTION_FAILED body=$OPCODE_BODY cli=$OPCODE_CLI verify=$OPCODE_VERIFY"
  printf '%s\n' "$OPCODE_HEADERS"
  tail -n 100 logs/frankenphp.err.log 2>/dev/null || true
  exit 1
fi
rm -f \
  apps/default/htdocs/opcode-smoke.php \
  apps/default/var/opcode/artifacts/htdocs/opcode-smoke.php.fpoc \
  apps/default/var/opcode/manifest.json \
  apps/default/var/opcode/opcode.key
./bin/frampp restart frankenphp >/dev/null
echo "OPCODE_EXECUTION_OK"

SITE_BODY="$(curl -sS --max-time 15 http://127.0.0.1:8080/ || true)"
if printf '%s' "$SITE_BODY" | grep -Eqi 'PHP[ /]8\.[0-9]+\.[0-9]+'; then
  echo "SITE_PHP_VERSION_LEAK"; exit 1
fi
echo "=== adapted config (routes per server) ==="
./modules/frankenphp/frankenphp adapt --config etc/Caddyfile --adapter caddyfile 2>/dev/null \
  | grep -o '"handler":"[a-z_]*"' | sort | uniq -c || true
echo "=== control-panel/web listing ==="
ls -la modules/control-panel/web || true
echo "=== slim checks (mysql-test must be gone) ==="
du -sh modules/mysql modules/python modules/frankenphp modules/redis || true
if [ -d modules/mysql/mysql-test ]; then
  echo "MYSQL_TEST_STILL_PRESENT"; exit 1
fi
echo "SLIM_OK"
echo "=== portability checks ==="
echo "--- FrankenPHP and PHP must be static (no PT_INTERP / DT_NEEDED) ---"
assert_static_elf() {
  file "$1"
  ! readelf -l "$1" | grep -q 'INTERP' && ! readelf -d "$1" 2>/dev/null | grep -q '(NEEDED)'
}
assert_static_elf modules/frankenphp/frankenphp || { echo "FRANKENPHP_NOT_STATIC"; exit 1; }
assert_static_elf modules/frankenphp/php || { echo "PHP_CLI_NOT_STATIC"; exit 1; }
echo "FRANKENPHP_STATIC_OK"
echo "PHP_CLI_STATIC_OK"
echo "--- MySQL glibc baseline must be <= $GLIBC_BASELINE ---"
bash "$WORKSPACE/installer/scripts/linux/assert-glibc-max.sh" modules/mysql "$GLIBC_BASELINE" mysql
echo "PORTABLE_OK"
echo "=== binary architecture check ==="
if command -v file >/dev/null 2>&1; then
  file modules/frankenphp/frankenphp modules/redis/redis-server modules/mysql/bin/mysqld | sed 's/^/  /'
fi
echo "=== service logs ==="
tail -n 60 logs/frankenphp.err.log 2>/dev/null || true
tail -n 40 logs/frankenphp.log 2>/dev/null || true
tail -n 60 logs/mysql.err.log 2>/dev/null || true
tail -n 40 logs/mysql.log 2>/dev/null || true
tail -n 40 logs/mysql-init.log logs/mysql-init-user.log 2>/dev/null || true
tail -n 20 logs/panel-access.log logs/frankenphp-access.log 2>/dev/null || true
echo "=== wait mysql port ==="
mysql_ready() { (exec 3<>/dev/tcp/127.0.0.1/3306) 2>/dev/null; }
for i in $(seq 1 30); do
  if mysql_ready; then echo "mysql port open after ${i}s"; break; fi
  sleep 1
done
mysql_ready || { echo "MYSQL_PORT_NOT_READY"; exit 1; }
ROOT_PW="$(sed -n 's/.*"mysql_root_password"[^"]*"\([^"]*\)".*/\1/p' var/secrets.json)"
REDIS_PW="$(sed -n 's/.*"redis_password"[^"]*"\([^"]*\)".*/\1/p' var/secrets.json)"
echo "--- MySQL via PHP PDO (mysqlnd, 与控制面板同一链路) ---"
ROOT_PW="$ROOT_PW" ./modules/frankenphp/php -r '
  $pdo = new PDO("mysql:host=127.0.0.1;port=3306;charset=utf8mb4", "root", getenv("ROOT_PW"), [PDO::ATTR_ERRMODE => PDO::ERRMODE_EXCEPTION, PDO::ATTR_TIMEOUT => 5]);
  echo "MYSQL_VERSION=", $pdo->query("SELECT VERSION()")->fetchColumn(), PHP_EOL;
'
echo "--- MySQL CLI (信息性；新 Debian/Ubuntu 可能缺 libtinfo.so.5) ---"
./modules/mysql/bin/mysql --no-defaults --connect-timeout=5 -h127.0.0.1 -P3306 -uroot -p"$ROOT_PW" -e "SELECT VERSION();" || true
./modules/redis/redis-cli -h 127.0.0.1 -p 6379 -a "$REDIS_PW" --no-auth-warning ping
echo "=== restart all (v0.8.1 regression: port/socket release race) ==="
./bin/frampp restart all
for i in $(seq 1 30); do (exec 3<>/dev/tcp/127.0.0.1/8080) 2>/dev/null && break; sleep 1; done
./modules/redis/redis-cli -h 127.0.0.1 -p 6379 -a "$REDIS_PW" --no-auth-warning ping
echo "=== caddy-panel /panel api (after restart) ==="
curl -fsS http://127.0.0.1:8081/panel/api/status | head -c 300
echo
echo "=== pogo_scheduler smoke (v0.2.0 multi-job) ==="
cat > apps/default/htdocs/scheduler-smoke.php <<'PHP'
<?php
$job = $_GET['job'] ?? 'unknown';
if ($job === 'slow') {
    sleep(4);
}
$log = dirname(__DIR__, 3) . '/var/scheduler-' . $job . '.log';
file_put_contents($log, 'job=' . $job . ' tick=' . date('c') . PHP_EOL, FILE_APPEND);
http_response_code(204);
PHP
cat > etc/scheduler.caddy <<'CADDY'
pogo_scheduler {
    shutdown_grace 10s

    job fast {
        mode http
        url http://127.0.0.1:8080/scheduler-smoke.php?job=fast
        interval 1s
        timeout 5s
        overlap skip
    }

    job slow {
        mode http
        url http://127.0.0.1:8080/scheduler-smoke.php?job=slow
        interval 2s
        timeout 10s
        overlap skip
    }
}
CADDY
./bin/frampp restart frankenphp
SCHED_OK=0
for i in $(seq 1 30); do
  if [ -s var/scheduler-fast.log ] && [ -s var/scheduler-slow.log ]; then SCHED_OK=1; break; fi
  sleep 1
done
if [ "$SCHED_OK" -ne 1 ]; then
  echo "SCHEDULER_NOT_FIRED"
  tail -n 40 logs/frankenphp.err.log logs/frankenphp.log 2>/dev/null || true
  exit 1
fi
FAST_TICKS="$(wc -l < var/scheduler-fast.log)"
SLOW_TICKS="$(wc -l < var/scheduler-slow.log)"
if [[ "$FAST_TICKS" -lt 2 || "$SLOW_TICKS" -lt 1 ]]; then
  echo "SCHEDULER_MULTI_JOB_NOT_INDEPENDENT fast=$FAST_TICKS slow=$SLOW_TICKS"
  exit 1
fi
echo "SCHEDULER_MULTI_JOB_OK fast=$FAST_TICKS slow=$SLOW_TICKS"

echo "=== pogo_scheduler legacy v0.1.0 syntax compatibility ==="
cat > etc/scheduler.caddy <<'CADDY'
pogo_scheduler {
    mode http
    url http://127.0.0.1:8080/scheduler-smoke.php?job=legacy
    interval 1s
    timeout 5s
    overlap skip
}
CADDY
rm -f var/scheduler-legacy.log
./bin/frampp restart frankenphp
LEGACY_OK=0
for i in $(seq 1 10); do
  if [ -s var/scheduler-legacy.log ]; then LEGACY_OK=1; break; fi
  sleep 1
done
if [ "$LEGACY_OK" -ne 1 ]; then
  echo "SCHEDULER_LEGACY_NOT_FIRED"
  tail -n 40 logs/frankenphp.err.log logs/frankenphp.log 2>/dev/null || true
  exit 1
fi
echo "SCHEDULER_LEGACY_OK $(head -n1 var/scheduler-legacy.log)"

echo "=== generic Web error page and PHP error privacy ==="
cat > apps/default/htdocs/fingerprint-error.php <<'PHP'
<?php
throw new RuntimeException('FRAMPP_FINGERPRINT_SECRET');
PHP
PHP_ERROR_STATUS="$(curl -sS -o var/php-error-smoke.body -w '%{http_code}' --max-time 15 http://127.0.0.1:8080/fingerprint-error.php || true)"
if [[ "$PHP_ERROR_STATUS" != "500" ]]; then
  echo "PHP_ERROR_STATUS_UNEXPECTED status=$PHP_ERROR_STATUS"; exit 1
fi
if grep -Eqi 'FRAMPP_FINGERPRINT_SECRET|PHP [0-9]+\.[0-9]+\.[0-9]+|/apps/default/' var/php-error-smoke.body; then
  echo "PHP_ERROR_FINGERPRINT_LEAK"; cat var/php-error-smoke.body; exit 1
fi
cat > etc/caddy.d/99-fingerprint-smoke.caddy <<'CADDY'
http://127.0.0.1:18090 {
    import frampp_fingerprint_privacy
    error 404
}
CADDY
./bin/frampp restart frankenphp
for i in $(seq 1 20); do (exec 3<>/dev/tcp/127.0.0.1/18090) 2>/dev/null && break; sleep 1; done
ERROR_HEADERS="$(curl -sS -D - -o var/generic-error.body --max-time 15 http://127.0.0.1:18090/ || true)"
ERROR_SERVER="$(printf '%s\n' "$ERROR_HEADERS" | grep -Ei '^Server:' || true)"
if [ -n "$ERROR_SERVER" ] && ! printf '%s\n' "$ERROR_SERVER" | grep -Eiq '^Server:[[:space:]]*Caddy\r?$'; then
  echo "ERROR_SERVER_HEADER_NOT_NEUTRAL"; printf '%s\n' "$ERROR_SERVER"; exit 1
fi
if printf '%s\n' "$ERROR_HEADERS" | grep -Eiq '^(X-Powered-By|X-Powered-By-PHP|Via):'; then
  echo "ERROR_FINGERPRINT_HEADER_LEAK"; exit 1
fi
if [ "$(cat var/generic-error.body)" != "Not Found" ]; then
  echo "ERROR_PAGE_NOT_GENERIC"; cat var/generic-error.body; exit 1
fi
rm -f etc/caddy.d/99-fingerprint-smoke.caddy
echo "HTTP_FINGERPRINT_OK"
echo "=== stop ==="
./bin/frampp stop all || true
./bin/frampp status --json || true

echo "SMOKE_OK env=$ENV_NAME glibc<=$GLIBC_BASELINE"

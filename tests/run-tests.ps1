<#
.SYNOPSIS
    FRAMPP M1 冒烟测试：版本清单、哈希缓存、配置模板、控制面板运行时。
    在 CI（ubuntu + windows）与本机均可执行。
#>
[CmdletBinding()]
param(
    [string]$Root
)

$ErrorActionPreference = "Stop"
if (-not $Root) { $Root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path }
$failures = @()

function Assert-True([bool]$Condition, [string]$Message) {
    if ($Condition) {
        Write-Host "PASS: $Message"
    } else {
        Write-Host "FAIL: $Message" -ForegroundColor Red
        $script:failures += $Message
    }
}

function Write-JsonNoBom([string]$Path, $Object) {
    [System.IO.File]::WriteAllText(
        $Path,
        ($Object | ConvertTo-Json),
        (New-Object System.Text.UTF8Encoding($false))
    )
}

function Test-VersionsFile([string]$Path, [string]$Platform) {
    $label = $Platform
    Assert-True (Test-Path -LiteralPath $Path) "versions file exists: $label"
    if (-not (Test-Path -LiteralPath $Path)) { return }

    $config = Get-Content -Raw -LiteralPath $Path | ConvertFrom-Json
    Assert-True ($config.schema -eq 1) "$label schema = 1"
    Assert-True ($config.platform -eq $Platform) "$label declares platform"
    Assert-True ([string]$config.channel -ne "") "$label declares channel"
    Assert-True ($config.components.frankenphp.version -eq "1.14.1") "$label uses FrankenPHP 1.14.1"
    Assert-True ($config.components.frankenphp.phpVersion -eq "8.6.0") "$label pins PHP 8.6.0"

    $required = @("name", "version", "url", "sha256", "cacheFile", "kind", "installDir")
    foreach ($prop in $config.components.PSObject.Properties) {
        foreach ($field in $required) {
            Assert-True ($null -ne $prop.Value.$field -and [string]$prop.Value.$field -ne "") "$label component '$($prop.Name)' has field '$field'"
        }
        $sha = [string]$prop.Value.sha256
        if ($sha -ne "PENDING") {
            Assert-True ($sha -match '^[0-9A-Fa-f]{64}$') "$label component '$($prop.Name)' sha256 is 64 hex chars"
        }
        Assert-True ($prop.Value.kind -in @("zip", "phar", "binary", "tar.gz", "tar.xz", "src")) "$label component '$($prop.Name)' kind valid"
    }
    $names = @($config.components.PSObject.Properties.Name | Sort-Object)
    $dbName = if ($Platform -like "linux-*") { "mysql" } else { "mariadb" }
    Assert-True ($names -contains "frankenphp" -and $names -contains $dbName -and
                 $names -contains "redis" -and $names -contains "composer") "$label declares four core components"

    # 本地已缓存时校验哈希
    $cacheDir = Join-Path $Root "dist/binaries"
    if (Test-Path -LiteralPath $cacheDir) {
        foreach ($prop in $config.components.PSObject.Properties) {
            $c = $prop.Value
            if ($c.sha256 -eq "PENDING") { continue }
            $file = Join-Path $cacheDir $c.cacheFile
            if (Test-Path -LiteralPath $file) {
                $actual = (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash
                Assert-True ($actual -eq $c.sha256) "$label cached $($c.cacheFile) sha256 matches"
            }
        }
    }
}

# 1. 版本清单（Windows + Linux）
Test-VersionsFile (Join-Path $Root "installer/config/versions.json") "windows-x64"
Test-VersionsFile (Join-Path $Root "installer/config/versions-linux-x86_64.json") "linux-x86_64"
Test-VersionsFile (Join-Path $Root "installer/config/versions-linux-aarch64.json") "linux-aarch64"

# 2. 通道注册
$channels = Get-Content -Raw -LiteralPath (Join-Path $Root "installer/config/channels.json") | ConvertFrom-Json
$envs = @($channels.channels | Where-Object { $_.id -eq "8.6" } | ForEach-Object { $_.envs })
Assert-True ($envs -contains "windows-x64") "channel 8.6 supports windows-x64"
Assert-True ($envs -contains "linux-x86_64") "channel 8.6 supports linux-x86_64"
Assert-True ($envs -contains "linux-aarch64") "channel 8.6 supports linux-aarch64"

# 3. 配置模板
$tpl = Join-Path $Root "installer/templates"
$phpIni = Get-Content -Raw -LiteralPath (Join-Path $tpl "php.ini.template")
Assert-True ($phpIni -match 'apc\.enable_cli\s*=\s*1') "php.ini template enables APCu CLI"
Assert-True ($phpIni -match 'extension\s*=\s*apcu') "php.ini template loads apcu extension"
Assert-True ($phpIni -match '(?m)^expose_php\s*=\s*Off') "Windows php.ini disables expose_php"
Assert-True ($phpIni -match '(?m)^display_errors\s*=\s*Off') "Windows php.ini disables error display"
Assert-True ($phpIni -match '(?m)^display_startup_errors\s*=\s*Off') "Windows php.ini disables startup error display"
Assert-True ($phpIni -match '(?m)^user_agent\s*=\s*"Mozilla/5\.0 \(compatible; Application\)"') "Windows php.ini uses a versionless generic User-Agent"
Assert-True ($phpIni -match '(?m)^session\.name\s*=\s*\{\{SESSION_NAME\}\}\r?$') "Windows php.ini renders a configurable neutral session name"
$initPs1 = Get-Content -Raw -LiteralPath (Join-Path $Root "installer/scripts/init.ps1")
Assert-True ($initPs1 -match 'extension_dir = "') "Windows init writes an absolute PHP extension_dir"
Assert-True ($initPs1 -match 'APCu shares modules/frankenphp/ext') "Windows init preserves shared FrankenPHP extension directory"
Assert-True ($initPs1 -match 'security\.json') "Windows init creates and loads security.json"
$serviceManager = Get-Content -Raw -LiteralPath (Join-Path $Root "control-panel/src/ServiceManager.php")
Assert-True ($serviceManager -match 'DB_READY_TIMEOUT_MS\s*=\s*60000') "database startup wait uses the temporary 60s timeout"
Assert-True ($serviceManager -match 'READY_TIMEOUT_MS\s*=\s*10000') "non-database startup wait remains at 10s"
Assert-True ($serviceManager -match 'READY_POLL_INTERVAL_US\s*=\s*100000') "startup readiness polling returns within 100ms"
Assert-True ($serviceManager -match 'PROCESS_CHECK_INTERVAL_SECONDS\s*=\s*1\.0') "startup process checks are throttled to once per second"

$phpIniLinux = Get-Content -Raw -LiteralPath (Join-Path $tpl "php.ini.linux.template")
Assert-True ($phpIniLinux -match 'apc\.enable_cli\s*=\s*1') "php.ini.linux template enables APCu CLI"
Assert-True ($phpIniLinux -notmatch '(?m)^\s*extension\s*=') "php.ini.linux template has no dynamic extension lines"
Assert-True ($phpIniLinux -match '(?m)^expose_php\s*=\s*Off') "Linux php.ini disables expose_php"
Assert-True ($phpIniLinux -match '(?m)^display_errors\s*=\s*Off') "Linux php.ini disables error display"
Assert-True ($phpIniLinux -match '(?m)^user_agent\s*=\s*"Mozilla/5\.0 \(compatible; Application\)"') "Linux php.ini uses a versionless generic User-Agent"
Assert-True ($phpIniLinux -match '(?m)^session\.name\s*=\s*\{\{SESSION_NAME\}\}\r?$') "Linux php.ini renders a configurable neutral session name"
Assert-True ($phpIniLinux -match 'opcache\.file_cache\s*=\s*"\{\{OPCACHE_FILE_CACHE\}\}"') "Linux php.ini binds OPcache to the runtime cache directory"
Assert-True ($phpIniLinux -match 'max_file_uploads\s*=\s*20' -and $phpIniLinux -match 'file_uploads\s*=\s*On') "Linux php.ini applies upload limits"
Assert-True ($phpIniLinux -match 'frampp_opcode\.enable\s*=\s*1') "Linux php.ini enables the FRAMPP opcode loader"
Assert-True ($phpIniLinux -match 'frampp_opcode\.artifact_dir\s*=\s*"var/opcode/artifacts"') "Linux php.ini configures the opcode artifact directory"

$securityTemplatePath = Join-Path $tpl "security.json.template"
Assert-True (Test-Path -LiteralPath $securityTemplatePath) "security.json template exists"
$securityTemplate = Get-Content -Raw -LiteralPath $securityTemplatePath | ConvertFrom-Json
Assert-True ($securityTemplate.serverHeader -eq "Caddy") "security defaults to a versionless Caddy header"
Assert-True ($securityTemplate.sessionName -eq "app_session") "security defaults to a neutral session cookie"
Assert-True ($securityTemplate.denyProtectedArtifacts) "security hides protected opcode artifacts by default"
$securityManager = Get-Content -Raw -LiteralPath (Join-Path $Root "control-panel/src/SecurityManager.php")
Assert-True ($securityManager -match 'serverHeader' -and $securityManager -match 'denyDirectPhp') "SecurityManager validates configurable security settings"

$redisConf = Get-Content -Raw -LiteralPath (Join-Path $tpl "redis.conf.template")
Assert-True ($redisConf -match 'bind 127\.0\.0\.1') "redis.conf binds loopback only"
Assert-True ($redisConf -match 'requirepass \{\{REDIS_PASSWORD\}\}') "redis.conf has password placeholder"

$caddy = Get-Content -Raw -LiteralPath (Join-Path $tpl "Caddyfile.template")
Assert-True ($caddy -match 'try_files \{path\} \{path\}/index\.php index\.php') "Caddyfile has try_files index rewrite"
Assert-True ($caddy -match '@php path \*\.php' -and $caddy -match 'php @php') "Caddyfile scopes php handling to PHP files"
Assert-True ($caddy -match '\n\s*file_server\s*\n') "Caddyfile uses file_server"
Assert-True ($caddy -match '127\.0\.0\.1:8081') "Caddyfile exposes panel on 8081"
Assert-True ($caddy -match '\{\{ACCESS_IMPORT\}\}') "Caddyfile template has access-filter import placeholder"
Assert-True ($caddy -match '\{\{CADDY_PANEL_ROOT\}\}') "Caddyfile template has caddy-panel webroot placeholder"
Assert-True ($caddy -match 'handle_path /panel/') "Caddyfile template routes /panel to caddy-panel"
Assert-True ($caddy -match '\{\{SCHEDULER_IMPORT\}\}') "Caddyfile template has pogo_scheduler import placeholder"
Assert-True ($caddy -match '\(frampp_fingerprint_privacy\)') "Caddyfile defines the fingerprint privacy snippet"
Assert-True ($caddy -match '\(frampp_route_guard\)' -and $caddy -match 'not file \{path\}') "Caddyfile blocks missing static fallback"
Assert-True ($caddy -match 'path_regexp.*uploads' -and $caddy -match 'respond @upload_exec 404') "Caddyfile blocks executable uploads"
Assert-True ($caddy -match '\{\{SERVER_HEADER_LINE\}\}' -and $caddy -match '\{\{PHP_HEADER_REMOVALS\}\}') "Caddyfile renders configurable server and PHP headers"
Assert-True ($caddy -match '\{\{DIRECT_PHP_BLOCK\}\}' -and $caddy -match '\{\{PROTECTED_ARTIFACT_BLOCK\}\}') "Caddyfile renders direct PHP and protected artifact policy"
Assert-True ($caddy -match 'handle_errors') "Caddyfile defines generic privacy-preserving error responses"
$defaultIndex = Get-Content -Raw -LiteralPath (Join-Path $tpl "htdocs/index.php")
Assert-True ($defaultIndex -notmatch 'PHP_VERSION') "Default landing page does not expose the PHP version"
$projectIndex = Get-Content -Raw -LiteralPath (Join-Path $tpl "project-minimal/public/index.php")
Assert-True ($projectIndex -notmatch 'PHP_VERSION') "Generated project template does not expose the PHP version"
Assert-True ($initPs1 -match 'zend\.exception_ignore_args' -and $initPs1 -match 'session\.use_strict_mode') "Windows init migrates existing php.ini to the privacy baseline"
$controlSiteManager = Get-Content -Raw -LiteralPath (Join-Path $Root "control-panel/src/SiteManager.php")
Assert-True ($controlSiteManager -match 'import frampp_fingerprint_privacy') "Control-panel generated sites import the fingerprint privacy snippet"
Assert-True ($controlSiteManager -match '@php path \*\.php' -and $controlSiteManager -match 'php @php') "Control-panel generated PHP sites use an explicit PHP matcher"
Assert-True ($controlSiteManager -match 'frampp_route_guard') "Control-panel generated PHP sites use static/upload guards"
$controlAdminClient = Get-Content -Raw -LiteralPath (Join-Path $Root "control-panel/src/CaddyAdminClient.php")
Assert-True ($controlAdminClient -match "user_agent.*Mozilla/5\.0 \(compatible; Application\)") "Control-panel streams use the versionless generic User-Agent"
$panelSiteManager = Get-Content -Raw -LiteralPath (Join-Path $Root "caddy-panel/src/php/SiteManager.php")
Assert-True ($panelSiteManager -match 'import frampp_fingerprint_privacy') "caddy-panel generated sites import the fingerprint privacy snippet"
Assert-True ($panelSiteManager -match 'frampp_route_guard') "caddy-panel generated PHP sites use static/upload guards"
$panelStatus = Get-Content -Raw -LiteralPath (Join-Path $Root "caddy-panel/src/php/Controllers/StatusController.php")
Assert-True ($panelStatus -notmatch 'PHP_VERSION') "caddy-panel status API does not expose the PHP version"
$panelInstaller = Get-Content -Raw -LiteralPath (Join-Path $Root "caddy-panel/public/install.php")
Assert-True ($panelInstaller -notmatch 'PHP_VERSION\b') "caddy-panel installer does not expose the PHP version"
$panelAdminClient = Get-Content -Raw -LiteralPath (Join-Path $Root "caddy-panel/src/php/AdminClient.php")
Assert-True ($panelAdminClient -match 'CURLOPT_USERAGENT.*Mozilla/5\.0 \(compatible; Application\)') "caddy-panel uses the versionless generic User-Agent"

# 4. 安装器资产（Windows + Linux）
$setupIss = Get-Content -Raw -LiteralPath (Join-Path $Root "installer/setup.iss")
Assert-True ($setupIss -match '\[UninstallRun\]') "setup.iss stops services on uninstall"
Assert-True ($setupIss -match 'init\.ps1') "setup.iss runs init.ps1 on install"
Assert-True ($setupIss -match 'OutputBaseFilename=frampp-\{#MyAppVersion\}-{#TargetEnv\}') "setup.iss names artifacts by version/env (v0.7.0 simplified)"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "installer/scripts/build-installer.ps1")) "build-installer.ps1 exists"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "installer/scripts/build-linux-package.ps1")) "build-linux-package.ps1 exists"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "installer/scripts/release.ps1")) "release.ps1 exists"
$ciWorkflow = Get-Content -Raw -LiteralPath (Join-Path $Root ".github/workflows/ci.yml")
Assert-True ($ciWorkflow -match 'windows-package:' -and $ciWorkflow -match 'build-installer\.ps1') "CI builds the Windows installer for tags"
Assert-True ($ciWorkflow -match 'Publish GitHub Release' -and $ciWorkflow -match 'SHA256SUMS\.txt') "CI publishes all installers with checksums"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "Dockerfile")) "Dockerfile exists"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "docker-compose.yml")) "docker-compose.yml exists"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "installer/scripts/build-docker.ps1")) "build-docker.ps1 exists"
foreach ($linuxScript in @(
    "installer/scripts/linux/init.sh",
    "installer/scripts/linux/build-redis.sh",
    "installer/scripts/linux/docker-entrypoint.sh",
    "installer/scripts/linux/docker-healthcheck.sh",
    "installer/runtime/bin/frampp",
    "installer/runtime/bin/php",
    "installer/runtime/bin/composer",
    "installer/runtime/bin/python",
    "installer/runtime/bin/pip",
    "installer/runtime/bin/env",
    "installer/runtime/bin/uninstall",
    "installer/runtime/bin/framppd",
    "installer/runtime/bin/install-systemd",
    "installer/runtime/frampp.service.template"
)) {
    Assert-True (Test-Path -LiteralPath (Join-Path $Root $linuxScript)) "$linuxScript exists"
}
$serviceTemplate = Get-Content -Raw -LiteralPath (Join-Path $Root "installer/runtime/frampp.service.template")
Assert-True ($serviceTemplate -match 'AmbientCapabilities=CAP_NET_BIND_SERVICE' -and $serviceTemplate -match 'ProtectSystem=strict') "systemd service applies sandbox and bind capability"
Assert-True ($serviceTemplate -match 'User=__FRAMPP_USER__' -and $serviceTemplate -match 'Group=__FRAMPP_GROUP__') "systemd service supports non-root execution"
$capabilityManager = Get-Content -Raw -LiteralPath (Join-Path $Root "control-panel/src/CapabilityManager.php")
Assert-True ($capabilityManager -match 'cap_net_bind_service' -and $capabilityManager -match 'setcap') "FRAMPP CLI can manage bind capability"
$framppWrapper = Get-Content -Raw -LiteralPath (Join-Path $Root "installer/runtime/bin/frampp")
Assert-True ($framppWrapper -match '\binit\b') "bin/frampp wrapper supports init"
$runHeader = Get-Content -Raw -LiteralPath (Join-Path $Root "installer/scripts/linux/frampp-installer.sh")
Assert-True ($runHeader -match '\-\-extract-only') "frampp-installer.sh supports --extract-only"
Assert-True ($runHeader -match 'DEFAULT_PREFIX="/opt/frampp"' -and $runHeader -match 'requires root') "Linux installer defaults to /opt/frampp with non-root guidance"
Assert-True ($runHeader -match 'SUDO_USER' -and $runHeader -match 'run_as_install_user') "Linux installer runs initialization as the invoking user"
$buildLinux = Get-Content -Raw -LiteralPath (Join-Path $Root "installer/scripts/build-linux-package.ps1")
Assert-True ($buildLinux -match 'trim-mysql\.sh') "build-linux-package.ps1 uses trim-mysql.sh"
Assert-True ($buildLinux -match '\(Join-Path \$StagingDir "share/templates"\)') "build-linux-package.ps1 stages templates under share/templates"
Assert-True ($buildLinux -match '\$outName = "frampp-\$AppVersion-\$Env\.run"') "build-linux-package.ps1 uses simplified artifact name"
Assert-True ($buildLinux -match '\(Join-Path \$moduleDir "mysql"\)') "build-linux-package.ps1 stages the mysql module"
Assert-True ($buildLinux -match 'frankenphp/php') "build-linux-package.ps1 stages the standalone PHP CLI"
Assert-True ($buildLinux -match 'buildFingerprint') "build-linux-package.ps1 fingerprints build inputs"
Assert-True ($buildLinux -match 'scheduler0\.2\.0') "build-linux-package.ps1 marker identifies scheduler 0.2.0"
Assert-True ($buildLinux -match 'build-info\.txt') "build-linux-package.ps1 stages FrankenPHP build metadata"
$buildFrankenPHP = Get-Content -Raw -LiteralPath (Join-Path $Root "installer/scripts/linux/build-frankenphp.sh")
Assert-True ($buildFrankenPHP -match 'FRAMPP_PHP_VERSION:-8\.6\.0') "FrankenPHP build pins PHP 8.6.0"
Assert-True ($buildFrankenPHP -match 'static-php-cli v3') "FrankenPHP build documents SPC v3"
Assert-True ($buildFrankenPHP -match 'export LIBC=') "FrankenPHP build uses SPC v3 LIBC"
Assert-True ($buildFrankenPHP -match 'SPC_TARGET="x86_64-linux-musl"') "FrankenPHP build pins the x86_64 musl target"
Assert-True ($buildFrankenPHP -match '-march=x86-64-v2') "FrankenPHP build uses the x86-64-v2 CPU baseline"
Assert-True ($buildFrankenPHP -match '2c8552504066cd276b704b7e6cc357405ef1b84b') "FrankenPHP build pins scheduler v0.2.0"
Assert-True ($buildFrankenPHP -match 'export XCADDY_ARGS=') "FrankenPHP build uses SPC v3 XCADDY_ARGS"
Assert-True ($buildFrankenPHP -match 'FRAMPP_COMPRESS:-0') "FrankenPHP build makes UPX compression opt-in"
Assert-True ($buildFrankenPHP -match 'sapi: "frankenphp,cli"') "FrankenPHP build also creates a standalone PHP CLI"
Assert-True ($buildFrankenPHP -match 'OPCODE_EXT_DIR' -and $buildFrankenPHP -match 'frampp_opcode') "FrankenPHP build includes the FRAMPP opcode extension"
Assert-True ($buildFrankenPHP -match 'PHP_EXTENSIONS=.*frampp_opcode') "SPC extension list includes frampp_opcode"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "extensions/frampp_opcode/config.m4")) "FRAMPP opcode extension source exists"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "extensions/frampp_opcode/spc.registry.yml")) "FRAMPP opcode SPC registry exists"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "extensions/frampp_opcode/package.yml")) "FRAMPP opcode SPC package definition exists"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "extensions/frampp_opcode/src/FramppOpcode.php")) "FRAMPP opcode SPC package class exists"
$opcodeConfigM4 = Get-Content -Raw -LiteralPath (Join-Path $Root "extensions/frampp_opcode/config.m4")
Assert-True ($opcodeConfigM4 -match 'PHP_ARG_ENABLE\(\[frampp-opcode\]') "FRAMPP opcode configure option uses SPC's canonical hyphenated name"
Assert-True ($opcodeConfigM4 -match 'PHP_NEW_EXTENSION\(\[frampp_opcode\]') "FRAMPP opcode build target keeps the underscore extension name"
Assert-True ($opcodeConfigM4 -match 'PHP_SETUP_OPENSSL\(\[FRAMPP_OPCODE_SHARED_LIBADD\]\)' -and $opcodeConfigM4 -notmatch 'PHP_SETUP_OPENSSL\([^\n]*AC_MSG_ERROR') "FRAMPP opcode OpenSSL setup does not treat success as an error"
Assert-True ($opcodeConfigM4 -match 'PHP_ADD_EXTENSION_DEP\(\[frampp_opcode\], \[openssl\]\)') "FRAMPP opcode declares its OpenSSL extension dependency"
$opcodeRegistry = Get-Content -Raw -LiteralPath (Join-Path $Root "extensions/frampp_opcode/spc.registry.yml")
Assert-True ($opcodeRegistry -match '(?m)^artifact:\s*$' -and $opcodeRegistry -match 'FramppOpcodeArtifact') "FRAMPP opcode registry loads an artifact hook class"
$opcodeArtifactClass = Get-Content -Raw -LiteralPath (Join-Path $Root "extensions/frampp_opcode/src/FramppOpcodeArtifact.php")
Assert-True ($opcodeArtifactClass -match "AfterSourceExtract\('php-src'\)") "FRAMPP opcode artifact class hooks PHP source extraction"
Assert-True ($opcodeArtifactClass -match 'ext/frampp_opcode') "FRAMPP opcode hook installs the extension into php-src/ext"
$opcodeCOld = Get-Content -Raw -LiteralPath (Join-Path $Root "extensions/frampp_opcode/frampp_opcode.c")
Assert-True ($opcodeCOld -match 'VCWD_REALPATH\(expanded, resolved\)' -and $opcodeCOld -notmatch 'VCWD_REALPATH\([^,\n]+,\s*NULL\s*\)') "FRAMPP opcode realpath uses a PHP-provided output buffer"
Assert-True ($opcodeCOld -notmatch 'requires Zend OPcache') "FRAMPP opcode startup does not emit a false OPcache warning"
Assert-True ($opcodeCOld -match 'PHP_RINIT_FUNCTION\(frampp_opcode\)' -and $opcodeCOld -match 'frampp_compile_hook_installed') "FRAMPP opcode installs its compile hook after module startup"
Assert-True ($opcodeCOld -match 'failure_stage' -and $opcodeCOld -match 'FRAMPP opcode loader rejected protected script at stage') "FRAMPP opcode loader reports the failed loading stage"
Assert-True ($opcodeCOld -match 'cache_lookup_path = zend_string_init\(source' -and $opcodeCOld -match 'file_handle->opened_path = cache_lookup_path') "FRAMPP opcode loader resolves the OPcache cache path from the canonical source"
Assert-True ($opcodeCOld -match 'opcache-native-load' -and $opcodeCOld -match 'frampp_original_compile_file\(file_handle, type\)') "FRAMPP opcode loader retries through OPcache's normal compile context"
Assert-True ($opcodeCOld -match 'FRAMPP protected opcode failed to load') "FRAMPP opcode stub fails closed on an OPcache miss"
Assert-True ($opcodeCOld -match 'FRAMPP_OPCACHE_SYSTEM_ID_OFFSET' -and $opcodeCOld -match 'memcpy\(plain \+ FRAMPP_OPCACHE_SYSTEM_ID_OFFSET, zend_system_id') "FRAMPP opcode adapts CLI artifacts to the Web SAPI system ID"
Assert-True ($opcodeCOld -match 'FRAMPP-OPC\\nformat=.*arch=%s\\n' -and $opcodeCOld -notmatch 'system-id=%') "FRAMPP build ID is stable across CLI and Web SAPI"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "control-panel/src/OpcodeProtector.php")) "Opcode protector CLI class exists"
$opcodeProtector = Get-Content -Raw -LiteralPath (Join-Path $Root "control-panel/src/OpcodeProtector.php")
Assert-True ($opcodeProtector -match 'opcache\.file_update_protection=0') "Opcode builder disables OPcache file update protection"
Assert-True ($opcodeProtector -match 'opcache\.validate_timestamps=1') "Opcode builder records source timestamps in the file cache"
Assert-True ($opcodeProtector -match '所有 PHP 文件均无法生成 opcode:\s*. \. \$reason') "Opcode builder reports the first skipped-file reason"
$buildFrankenPHPMusl = Get-Content -Raw -LiteralPath (Join-Path $Root "installer/scripts/linux/build-frankenphp-musl.sh")
Assert-True ($buildFrankenPHPMusl -match 'FRAMPP_SCHEDULER_REF:-2c8552504066cd276b704b7e6cc357405ef1b84b') "Docker build wrapper passes scheduler v0.2.0 override"
$phpWrapper = Get-Content -Raw -LiteralPath (Join-Path $Root "installer/runtime/bin/php")
Assert-True ($phpWrapper -match 'modules/frankenphp/php') "Linux bin/php uses standalone PHP CLI"
Assert-True ($setupIss -match 'modules\\frankenphp\\php\.exe') "Windows installer runs control panel through standalone php.exe"
$smokeLinux = Get-Content -Raw -LiteralPath (Join-Path $Root "installer/scripts/linux/smoke-test.sh")
Assert-True ($smokeLinux -match 'PHP_FULL.*!=.*8\.6\.0' -or $smokeLinux -match '8\.6\.0') "Linux smoke test asserts PHP 8.6.0"
Assert-True ($smokeLinux -match 'FRANKENPHP_VERSION_UNSAFE' -and $smokeLinux -match '1\.14\.1') "Linux smoke test asserts FrankenPHP 1.14.1"
Assert-True ($smokeLinux -match 'OPCODE_LOADER_NOT_LOADED' -and $smokeLinux -match 'frampp_opcode_status') "Linux smoke test verifies the opcode loader"
Assert-True ($smokeLinux -match 'OPCODE_EXECUTION_OK' -and $smokeLinux -match 'protect build') "Linux smoke test executes an opcode-only stub"
Assert-True ($smokeLinux -match 'OPCODE_CLI=' -and $smokeLinux -match 'logs/frankenphp.err.log') "Linux opcode smoke failure reports CLI and server diagnostics"
Assert-True ($smokeLinux -match 'OPCODE_VERIFY_OK' -and $smokeLinux -match 'OPCODE_VERIFY_FAILED') "Linux opcode smoke verifies the encrypted artifact before execution"
Assert-True ($smokeLinux -match 'PT_INTERP / DT_NEEDED') "Linux smoke test accepts static-PIE and checks ELF dependencies"
Assert-True ($smokeLinux -match 'qemu-x86_64 -cpu SandyBridge') "Linux smoke test runs under a Sandy Bridge CPU model"
Assert-True ($smokeLinux -match 'SCHEDULER_MULTI_JOB_OK') "Linux smoke test verifies independent scheduler jobs"
Assert-True ($smokeLinux -match 'SCHEDULER_LEGACY_OK') "Linux smoke test verifies legacy scheduler compatibility"
Assert-True ($smokeLinux -match 'HTTP_FINGERPRINT_OK') "Linux smoke test verifies response headers and generic errors"
Assert-True ($smokeLinux -match 'server_line=.*server_line%.*\\r' -and $smokeLinux -match '\[ "\$server_line" != "Server: Caddy" \]') "Linux smoke test compares the neutral Server header after stripping CR"
Assert-True ($smokeLinux -match 'PHP_FINGERPRINT_CONFIG_OK') "Linux smoke test verifies PHP privacy settings"
$linuxInit = Get-Content -Raw -LiteralPath (Join-Path $Root "installer/scripts/linux/init.sh")
Assert-True ($linuxInit -match 'pogo_scheduler v0\.2\.0') "Linux init documents scheduler 0.2.0"
Assert-True ($linuxInit -match 'check_mysql_dependencies' -and $linuxInit -match 'libaio1t64' -and $linuxInit -match 'initialize-insecure failed') "Linux init fails fast on missing MySQL libraries"
$serviceManager = Get-Content -Raw -LiteralPath (Join-Path $Root "control-panel/src/ServiceManager.php")
Assert-True ($serviceManager -match 'function dbDoctor' -and $serviceManager -match 'missingDatabaseLibraries') "FRAMPP provides database dependency doctor"
Assert-True ($linuxInit -match 'job heartbeat' -and $linuxInit -match 'job nightly') "Linux scheduler template provides multiple jobs"
Assert-True ($linuxInit -match '"scheduler": "0\.2\.0"') "Linux runtime manifest records scheduler 0.2.0"
Assert-True ($linuxInit -match '"opcode": "0\.1\.0"') "Linux runtime manifest records opcode loader 0.1.0"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "installer/config/channels.json")) "channels.json exists"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "docs/releases.md")) "docs/releases.md exists"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "docs/user/README.md")) "docs/user/README.md exists"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "docs/user/upgrade.md")) "docs/user/upgrade.md exists"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "docs/user/docker.md")) "docs/user/docker.md exists"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "docs/user/security.md")) "docs/user/security.md exists"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "docs/user/security-config.md")) "docs/user/security-config.md exists"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "docs/user/opcode.md")) "docs/user/opcode.md exists"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "docs/0.9.0-plan.md")) "docs/0.9.0-plan.md exists"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "docs/0.9.0-runtime-opcode.md")) "docs/0.9.0-runtime-opcode.md exists"
Assert-True (Test-Path -LiteralPath (Join-Path $Root "docs/blueprint.md")) "docs/blueprint.md exists"
Assert-True ($setupIss -match 'docs\\user') "setup.iss ships docs/user only"
Assert-True ($buildLinux -match 'docs/user') "build-linux-package.ps1 ships docs/user only"
$versionFile = Get-Content -Raw -LiteralPath (Join-Path $Root "VERSION")
Assert-True ($versionFile -match '^\d+\.\d+\.\d+\s*$') "VERSION file is a semver"

# 5. PHP lint（控制面板 + Agent）与 CLI 冒烟（需要 php；CI 中由 setup-php 提供）
$php = Get-Command php -ErrorAction SilentlyContinue
if ($php) {
    $phpFiles = Get-ChildItem -Path (Join-Path $Root "control-panel"), (Join-Path $Root "agent"), (Join-Path $Root "caddy-panel") -Recurse -Filter *.php
    foreach ($f in $phpFiles) {
        & php -l $f.FullName | Out-Null
        Assert-True ($LASTEXITCODE -eq 0) "php -l $($f.Name)"
    }

    # 构造一个假的运行时目录验证 CLI status 输出
    $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("frampp-test-" + [guid]::NewGuid().ToString("N"))
    New-Item -ItemType Directory -Force -Path (Join-Path $tmp "var"), (Join-Path $tmp "logs"), (Join-Path $tmp "etc"), (Join-Path $tmp "share\templates") | Out-Null
    Copy-Item -LiteralPath (Join-Path $Root "installer\templates\Caddyfile.template") -Destination (Join-Path $tmp "share\templates\Caddyfile.template")
    Copy-Item -LiteralPath (Join-Path $Root "installer\templates\redis.conf.template") -Destination (Join-Path $tmp "share\templates\redis.conf.template")
    Copy-Item -LiteralPath (Join-Path $Root "installer\templates\php.ini.linux.template") -Destination (Join-Path $tmp "share\templates\php.ini.linux.template")
    Write-JsonNoBom (Join-Path $tmp "var/runtime.json") @{
        created_at = (Get-Date -Format o)
        root = $tmp
        ports = @{ http = 8080; panel = 8081; mysql = 3306; redis = 6379 }
    }
    Write-JsonNoBom (Join-Path $tmp "var/secrets.json") @{
        panel_token = "test-token"
        mysql_root_password = "x"
        mariadb_root_password = "x"
        redis_password = "y"
    }
    Write-JsonNoBom (Join-Path $tmp "etc/security.json") @{
        schema = 1
        serverHeader = "Caddy"
        sessionName = "app_test_session"
        stripPhpHeaders = $true
        stripFrameworkHeaders = $true
        denyDirectPhp = $true
        denyProtectedArtifacts = $true
    }

    $renderCode = "require '" + (Join-Path $Root "control-panel/src/Config.php").Replace("\", "/") + "'; " +
        "require '" + (Join-Path $Root "control-panel/src/AccessManager.php").Replace("\", "/") + "'; " +
        "`$c=Frampp\ControlPanel\Config::discover(`$argv[1]); " +
        "(new Frampp\ControlPanel\AccessManager(`$c))->renderCaddyfile();"
    & php -r $renderCode $tmp | Out-Null
    Assert-True ($LASTEXITCODE -eq 0) "security config renders Caddyfile"
    $renderedCaddy = Get-Content -Raw -LiteralPath (Join-Path $tmp "etc/Caddyfile")
    Assert-True ($renderedCaddy -match 'Server "Caddy"') "security config writes the versionless Caddy header"
    Assert-True ($renderedCaddy -match '@frampp_direct_php path \*\.php') "security config can deny direct PHP paths"
    Assert-True ($renderedCaddy -match '@frampp_protected_artifacts path \*\.fpoc \*\.far \*\.key') "security config blocks protected artifact downloads"
    Assert-True ($renderedCaddy -notmatch '\{\{[A-Z_]+\}\}') "all security placeholders are rendered"

    $cli = Join-Path $Root "control-panel/bin/frampp"
    $out = & php $cli status --json --home $tmp 2>&1 | Out-String
    Assert-True ($LASTEXITCODE -eq 0) "frampp status exits 0"
    $json = $out | ConvertFrom-Json
    $dbKey = if ($IsWindows) { "mariadb" } else { "mysql" }
    Assert-True ($null -ne $json.frankenphp -and $null -ne $json.$dbKey -and $null -ne $json.redis) "frampp status lists three services (db=$dbKey)"
    Assert-True (-not $json.frankenphp.running) "frankenphp reports stopped in empty runtime"

    # 孤儿检测：daemon 启动者已退出但服务进程存活 => orphan=true（只读状态，不清理）
    Write-JsonNoBom (Join-Path $tmp "var/redis.pid") @{
        pid = $PID
        launcher_pid = 999999
        launcher_type = "daemon"
        started_at = (Get-Date -Format o)
    }
    $stOut = (& php $cli status --json --home $tmp 2>&1 | Out-String)
    $stJson = $stOut | ConvertFrom-Json
    Assert-True ($stJson.redis.running) "orphan detection: service process alive"
    Assert-True ($stJson.redis.orphan) "orphan detection: dead daemon launcher -> orphan"
    Remove-Item -LiteralPath (Join-Path $tmp "var/redis.pid") -Force

    # cleanup：进程已不存在的 PID 文件（JSON 新格式 + 纯整数旧格式）应被清理且不杀进程
    Write-JsonNoBom (Join-Path $tmp "var/frankenphp.pid") @{
        pid = 999998
        launcher_pid = 999999
        launcher_type = "daemon"
        started_at = (Get-Date -Format o)
    }
    [System.IO.File]::WriteAllText((Join-Path $tmp "var/$dbKey.pid"), "123456", (New-Object System.Text.UTF8Encoding($false)))
    $clOut = (& php $cli cleanup --json --home $tmp 2>&1 | Out-String)
    Assert-True ($LASTEXITCODE -eq 0) "frampp cleanup exits 0"
    $clJson = $clOut | ConvertFrom-Json
    Assert-True ($clJson.skipped -contains "frankenphp") "cleanup removes stale JSON pid file"
    Assert-True ($clJson.skipped -contains $dbKey) "cleanup parses legacy integer pid file"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $tmp "var/frankenphp.pid"))) "cleanup deleted JSON pid file"
    Assert-True (-not (Test-Path -LiteralPath (Join-Path $tmp "var/$dbKey.pid"))) "cleanup deleted legacy pid file"

    # 传输模式：默认 tcp；Windows 拒绝切换到 unix socket，Linux 完整验证切换
    $modeOut = (& php $cli mode status --json --home $tmp 2>&1 | Out-String)
    $modeJson = $modeOut | ConvertFrom-Json
    Assert-True ($modeJson.mode -eq "tcp") "frampp mode defaults to tcp"
    Assert-True ($modeJson.admin -eq "http://127.0.0.1:2019") "frampp mode tcp admin address"
    if ($IsWindows) {
        & php $cli mode sock --json --home $tmp 2>&1 | Out-Null
        Assert-True ($LASTEXITCODE -ne 0) "frampp mode sock rejected on Windows"
    } else {
        $sockOut = (& php $cli mode sock --json --home $tmp 2>&1 | Out-String)
        Assert-True ($LASTEXITCODE -eq 0) "frampp mode sock succeeds on Linux"
        $sockJson = $sockOut | ConvertFrom-Json
        Assert-True ($sockJson.mode -eq "sock") "frampp mode switched to sock"
        $rt = Get-Content -Raw -LiteralPath (Join-Path $tmp "var/runtime.json") | ConvertFrom-Json
        Assert-True ($rt.mode -eq "sock") "runtime.json mode updated"
        $caddy = Get-Content -Raw -LiteralPath (Join-Path $tmp "etc/Caddyfile")
        Assert-True ($caddy -match 'admin unix//') "Caddyfile admin uses unix socket"
        $redisConf = Get-Content -Raw -LiteralPath (Join-Path $tmp "etc/redis.conf")
        Assert-True ($redisConf -match 'unixsocket .*redis\.sock') "redis.conf enables unix socket"
        Assert-True ($redisConf -match '(?m)^port 0') "redis.conf disables tcp listener in sock mode"
        $phpIni = Get-Content -Raw -LiteralPath (Join-Path $tmp "etc/php.ini")
        Assert-True ($phpIni -match 'mysql\.sock') "php.ini points at mysql socket"
        $tcpOut = (& php $cli mode tcp --json --home $tmp 2>&1 | Out-String)
        Assert-True ($LASTEXITCODE -eq 0) "frampp mode tcp succeeds"
        $caddy2 = Get-Content -Raw -LiteralPath (Join-Path $tmp "etc/Caddyfile")
        Assert-True ($caddy2 -match 'admin 127\.0\.0\.1:2019') "Caddyfile admin back to tcp"
        $redisConf2 = Get-Content -Raw -LiteralPath (Join-Path $tmp "etc/redis.conf")
        Assert-True ($redisConf2 -match '(?m)^port 6379') "redis.conf restores tcp listener"
    }

    # new-project minimal（模板回退到仓库 installer/templates/project-minimal）
    $npOut = (& php $cli new-project demo minimal --json --home $tmp 2>&1 | Out-String)
    Assert-True ($LASTEXITCODE -eq 0) "frampp new-project exits 0"
    $np = $npOut | ConvertFrom-Json
    Assert-True ($np.name -eq "demo") "new-project returns project name"
    Assert-True (Test-Path -LiteralPath (Join-Path $tmp "apps/demo/htdocs/index.php")) "new-project creates apps/<app>/htdocs/index.php"
    Assert-True (Test-Path -LiteralPath (Join-Path $tmp "apps/demo/config")) "new-project creates apps/<app>/config"
    Assert-True (Test-Path -LiteralPath (Join-Path $tmp "apps/demo/var")) "new-project creates apps/<app>/var"
    Assert-True (Test-Path -LiteralPath (Join-Path $tmp "apps/demo/var/uploads")) "new-project keeps uploads outside the web root"

    Remove-Item -LiteralPath $tmp -Recurse -Force

    # MCP 协议冒烟：initialize / tools/list / 只读 SQL 拦截（无需运行时即可验证）
    $mcp = Join-Path $Root "agent/bin/frampp-mcp"
    $messages = @(
        '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-03-26","clientInfo":{"name":"ci"},"capabilities":{}}}',
        '{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}',
        '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"mysql.query","arguments":{"sql":"DROP TABLE x"}}}'
    ) -join "`n"
    $mcpOut = $messages | & php $mcp 2>&1
    $mcpJson = $mcpOut | Where-Object { $_ -match '^\{"jsonrpc"' } | ForEach-Object { $_ | ConvertFrom-Json }
    $initResp = $mcpJson | Where-Object { $_.id -eq 1 } | Select-Object -First 1
    $listResp = $mcpJson | Where-Object { $_.id -eq 2 } | Select-Object -First 1
    $badResp = $mcpJson | Where-Object { $_.id -eq 3 } | Select-Object -First 1
    Assert-True ($null -ne $initResp -and $initResp.result.serverInfo.name -eq "frampp-agent") "MCP initialize returns frampp-agent"
    Assert-True ($null -ne $listResp -and @($listResp.result.tools).Count -ge 10) "MCP tools/list returns >=10 tools"
    Assert-True ($null -ne $badResp -and $badResp.result.isError -eq $true) "MCP rejects non-readonly SQL"
}

if ($failures.Count -gt 0) {
    Write-Host "`n$($failures.Count) test(s) failed" -ForegroundColor Red
    exit 1
}
Write-Host "`nAll tests passed" -ForegroundColor Green

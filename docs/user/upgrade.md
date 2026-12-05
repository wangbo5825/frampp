# FRAMPP 安装、升级与卸载 / Install, Upgrade & Uninstall

## 安装 / Install

运行 / Run `frampp-<version>-windows-x64.exe`（安装器由 / installer built by `installer/scripts/build-installer.ps1`，产物在 / artifacts in `dist/installer/`）。

安装过程自动完成 / The installer automatically:

1. 解压 FrankenPHP / MariaDB（Windows）/ MySQL 8.0（Linux）/ Redis / Composer / APCu / Adminer 到安装目录（默认 / default `C:\Program Files\FRAMPP`）/ extracts components into the install directory
2. 运行 / Runs `installer/scripts/init.ps1`（Windows）或 `bin/init.sh`（Linux）：生成配置（etc/php.ini / etc/redis.conf / etc/Caddyfile）、随机密钥（`var/secrets.json`）、初始化数据库数据目录与只读账号 / generates configs, random secrets, initializes the database datadir & read-only account
3. 启动三件套并打开控制面板（`http://127.0.0.1:8081/`）/ starts the stack and opens the control panel

### Linux（x86_64 / aarch64）

```bash
chmod +x frampp-0.9.0-linux-x86_64.run
./frampp-0.9.0-linux-x86_64.run                 # 默认安装到 ~/frampp / installs to ~/frampp
./frampp-0.9.0-linux-x86_64.run --prefix /opt/frampp   # 自定义目录 / custom directory

# arm64（aarch64）主机使用 frampp-0.9.0-linux-aarch64.run（glibc ≥ 2.28）
chmod +x frampp-0.9.0-linux-aarch64.run
./frampp-0.9.0-linux-aarch64.run --prefix /opt/frampp
```

单文件安装器会自动校验完整性、解压并执行 `bin/frampp init`
（生成配置、随机密钥、初始化 MySQL 数据目录与只读账号）并启动三件套；安装目录可整体移动。
The single-file installer verifies integrity, extracts, runs `init.sh` (configs, secrets, MySQL datadir & read-only account) and starts the stack; the install directory is relocatable.

> 系统要求：Linux x86_64 需 glibc ≥ 2.17（CentOS 7 / Ubuntu 20.04+ / Debian 11+ / RHEL 8+ / RHEL 9+）且 CPU 支持 x86-64-v2；FrankenPHP 与 Redis 为 musl 静态，MySQL 8.0 为官方 glibc 2.17 通用二进制（自带 OpenSSL，服务端需 `libaio`）。完整系统要求与安装包校验见 `share/docs/README.md`（v0.8.0 起）。
> Requirement: Linux x86_64 needs glibc ≥ 2.17 (CentOS 7 / Ubuntu 20.04+ / Debian 11+ / RHEL 8+ / RHEL 9+) and an x86-64-v2 CPU; FrankenPHP and Redis are musl-static and MySQL 8.0 is the official glibc 2.17 generic build (bundled OpenSSL; the server needs `libaio`). See `share/docs/README.md` for full requirements and installer verification (since v0.8.0).

## 升级 / Upgrade

组件版本锁定在 / Component versions are pinned in `installer/config/versions.json`，FRAMPP 版本号随 Release 递增 / FRAMPP version bumps per release。

升级步骤 / Steps:

1. **备份数据（重要）/ Back up data (important)**：复制安装目录下的 `var/`（数据库数据、密钥）与 `apps/` 中的项目（旧版本为 `htdocs/`）/ copy `var/`, projects in `apps/` (or legacy `htdocs/`)
2. 停止服务 / Stop services：`bin/frampp stop all`
3. 运行新版本安装器，覆盖安装到同一目录 / Run the new installer over the same directory（Inno Setup 会保留 / keeps `var/` 与 / and `logs/`）
4. 安装完成后 `init.ps1` 会复用已有密钥与数据目录（幂等），无需重新初始化 / init is idempotent and reuses existing secrets & datadir
5. 用 / Verify with `bin/frampp status` 与 / and `logs`

> **0.6.0 → 0.7.0（Linux）数据库引擎由 MariaDB 切换为 MySQL 8.0，数据目录不兼容**：
> 升级前请用 `mysqldump` 导出数据库，升级后用 `bin/mysql` 导入；Windows 本轮保持
> MariaDB，无需重建。
> **0.6.0 → 0.7.0 (Linux) switches the database engine from MariaDB to MySQL 8.0;
> the data directories are not compatible**: export your databases with
> `mysqldump` before upgrading and re-import them with `bin/mysql` afterwards;
> Windows keeps MariaDB in this release and needs no rebuild.
>
> **0.7.x → 0.8.0（caddy-panel 与布局调整）**：init 会新增并初始化 caddy-panel
> 模块（`modules/caddy-panel`，Caddy 管理界面 `http://127.0.0.1:8081/panel`），
> 主 Caddyfile 改为 `etc/global.caddy` + `etc/caddy.d/*.caddy` 组装——请把
> 自定义站点以 `caddy.d` 片段维护（或通过 `/panel` 管理），init 会重建主文件。
> 版本文件移至 `etc/VERSION`，文档移至 `share/docs/`；新增 `frampp restart`
> 与启动端口预检 / 就绪检测。0.7.x 数据库数据无需重建。
> **0.7.x → 0.8.0 (caddy-panel & layout)**: init provisions the caddy-panel
> module (Caddy UI at `/panel`) and assembles the main Caddyfile from
> `etc/global.caddy` + `etc/caddy.d/*.caddy`; keep custom sites as `caddy.d`
> fragments or manage them via `/panel`. The version file moved to
> `etc/VERSION` and docs to `share/docs/`; no database rebuild is required.
>
> **0.8.0 → 0.8.1（arm64 支持）**：架构无关的补丁版本。x86_64 安装包不变；
> 新增 `frampp-<version>-linux-aarch64.run`（arm64，MySQL 8.0 glibc 2.28 基线）
> 与多架构 Docker 镜像（amd64 + arm64）。数据目录、布局与配置不变，可直接
> 覆盖安装；Docker 用户 `docker pull ghcr.io/wangbo5825/frampp:0.8.1` 后按原
> 卷重建容器即可。
> **0.8.0 → 0.8.1 (arm64 support)**: an architecture-neutral patch. The x86_64
> installer is unchanged; a new `frampp-<version>-linux-aarch64.run` (arm64,
> MySQL 8.0 with a glibc 2.28 baseline) and a multi-arch Docker image (amd64 +
> arm64) are added. Data directory, layout and configuration are unchanged, so
> an over-the-top install works; Docker users can pull
> `ghcr.io/wangbo5825/frampp:0.8.1` and recreate the container with the same volumes.
>
> **0.8.1 → 0.8.2（Linux-only 临时预发布）**：应用目录改为
> `apps/<app>/{htdocs,config,src,var}`，默认站点根为 `apps/default/htdocs`。
> init 会把旧 `htdocs/` 内容迁移到 `apps/default/htdocs`；裸机安装保留
> `htdocs -> apps/default/htdocs` 符号链接，Docker 保留旧 `htdocs` 卷并复制
> 到新的 `apps` 卷。数据库数据与密钥无需重建。新的 `pogo_scheduler` 默认关闭，
> 需要时编辑 `etc/scheduler.caddy` 并重启 FrankenPHP；Windows 请继续使用 0.8.1
> （0.8.2 不提供 Windows 安装包）。安装器提示改为英文优先、中文第二语言。
> **0.8.1 → 0.8.2 (Linux-only preview)**: the application layout is now
> `apps/<app>/{htdocs,config,src,var}` with the default site at
> `apps/default/htdocs`. init migrates legacy `htdocs/` (bare-metal installs keep
> an `htdocs -> apps/default/htdocs` symlink; Docker keeps the old volume and
> copies data into the new `apps` volume). No database rebuild is needed.
> `pogo_scheduler` is disabled by default — edit `etc/scheduler.caddy` and restart
> FrankenPHP to enable it. Windows users stay on 0.8.1 (no 0.8.2 Windows package).
> Installer messages are now English-first with Chinese second.
>
> **0.8.2 → 0.8.3 / 0.8.1 → 0.8.3（紧急安全更新）**：PHP 升级到 8.5.12，
> 修复 CVE-2026-109618 与 CVE-2026-109619 两个严重未认证 RCE；FrankenPHP
> 升级到 1.13.2，修复 4 个自身安全漏洞。Windows、Linux x86_64/aarch64 和
> Docker 均需升级。配置格式、`apps/` 布局、数据库格式与密钥无需迁移；备份
> `apps/` 与 `var/` 后覆盖安装即可。升级后运行 `bin/frampp version`，并确认
> `bin/php -v` 显示 PHP 8.5.12。
> **0.8.2 → 0.8.3 / 0.8.1 → 0.8.3 (urgent security update)**: PHP is upgraded
> to 8.5.12 for CVE-2026-109618 / CVE-2026-109619, two critical
> unauthenticated RCE vulnerabilities; FrankenPHP is upgraded to 1.13.2 for
> four additional security fixes. Windows, Linux x86_64/aarch64 and Docker must
> all be upgraded. Config formats, the `apps/` layout, database formats and
> secrets require no migration; back up `apps/` and `var/`, then install over the
> same directory. Verify `bin/frampp version` and PHP 8.5.12 with `bin/php -v`.
>
> **0.8.3 → 0.8.4（Linux x86_64 兼容性与 scheduler 多任务）**：Linux x86_64
> 重新构建为 `x86-64-v2` 基线，修复旧 CPU（含 Sandy Bridge / Xeon E5-2660）
> 启动时 `Illegal instruction` 的问题；PHP 8.5.12 与 FrankenPHP 1.13.2 安全修复
> 保持不变。pogo_scheduler 升级到 v0.2.0，可在 `etc/scheduler.caddy` 中用多个
> `job` 块配置独立任务；v0.1.0 顶层单任务语法继续兼容。数据、密钥和配置格式
> 不变，停止服务后覆盖安装并运行 `bin/frampp restart all` 即可。
> **0.8.3 → 0.8.4 (Linux x86_64 compatibility and multi-job scheduler)**:
> the Linux x86_64 build now targets `x86-64-v2`, fixing startup `SIGILL` on
> older CPUs including Sandy Bridge / Xeon E5-2660, while retaining PHP 8.5.12
> and FrankenPHP 1.13.2 security fixes. pogo_scheduler v0.2.0 supports multiple
> independent `job` blocks in `etc/scheduler.caddy`; the v0.1.0 top-level syntax
> remains compatible. Data, secrets and configuration formats are unchanged;
> stop services, install over the existing directory, then run
> `bin/frampp restart all`.
>
> **0.8.5 → 0.9.0（PHP 8.6 / FrankenPHP 1.14.1 / opcode 防护）**：运行时升级到
> PHP 8.6.0 与 FrankenPHP 1.14.1，包含 FrankenPHP 安全修复。Linux 新增
> `frampp protect build|pack|install|verify`，使用精确绑定 FRAMPP/PHP/架构的
> 加密 OPcache 产物，并保留源码回退便于开发测试。Windows 可使用新的 PHP 8.6
> 运行时，但 opcode 防护仅支持 Linux。
>
> **0.8.5 → 0.9.0 (PHP 8.6 / FrankenPHP 1.14.1 / opcode protection)**: PHP is
> upgraded to 8.6.0 and FrankenPHP to 1.14.1 with upstream security fixes.
> Linux adds encrypted, runtime-bound OPcache artifacts with source fallback
> for development. Windows receives the PHP 8.6 runtime; opcode protection is
> Linux-only.
>
> **0.8.4 → 0.8.5（安全与指纹收敛）**：PHP 升级到 8.5.13，FrankenPHP 升级到
> 1.13.6；默认关闭 PHP 错误回显、异常参数暴露，并移除技术响应头与错误页签名。
> 运行 `bin/frampp init` 会刷新 Caddyfile 并迁移已有 `etc/php.ini` 的安全项；
> 自定义站点应导入 `frampp_fingerprint_privacy` 片段。详细说明见
> [安全与指纹](security.md)。无需迁移数据库、密钥或应用目录。
> **0.8.4 → 0.8.5 (security and fingerprint minimization)**: PHP is upgraded
> to 8.5.13 and FrankenPHP to 1.13.6. Error display, exception arguments,
> technology headers and signed error pages are disabled by default. Running
> `bin/frampp init` refreshes the Caddyfile and migrates the security directives
> in an existing `etc/php.ini`; custom sites should import the
> `frampp_fingerprint_privacy` snippet. See [Security & Fingerprints](security.md).
> No database, secret or application-layout migration is required.
>
> 版本间数据库结构变化（如数据库大版本升级）时，建议先在备份上演练。
> If the database schema changes between versions (e.g. a major DB upgrade), rehearse on a backup first.

## 卸载 / Uninstall

Windows：使用开始菜单的“卸载 FRAMPP”或运行 / use "Uninstall FRAMPP" in the Start menu or run `unins000.exe`。卸载器会 / The uninstaller:

1. 先停止三件套服务 / Stops all services（`frampp stop all` + taskkill fallback）
2. 删除安装目录、`var/`、`logs/` 及 init 生成的 Caddyfile / php.ini / redis.conf / Removes the install dir, `var/`, `logs/` and generated configs

> 卸载会**删除数据库数据**，卸载前请确认已备份需要保留的项目与数据。
> Uninstall **deletes database data**; make sure to back up projects & data first.

Linux：运行 / Run `./bin/uninstall`，先停止服务，再选择是否删除 / it stops services, then asks whether to delete `var/` 与 / and `logs/`；完全移除时删除整个目录 / delete the whole directory to fully remove。

## 版本查看 / Check Version

```powershell
bin/frampp version
```

Linux 下使用 / On Linux use `./bin/frampp version`。

# FRAMPP 项目蓝图

> 状态：设计稿 v1.22（2026-12-05，v0.9.0：PHP 8.6.0 + FrankenPHP 1.14.1 + Linux opcode 防护）
> 用途：独立 Codex 项目启动时的实施依据
> 前置调研：已完成（组件选型、命名、Agent/MCP 定位、生态现状）

---

## 1. 项目定位

一句话：FRAMPP 是一个面向现代 PHP 开发者的“一键安装、开箱即用”的运行环境与开发平台，延续 LAMPP / XAMPP / NMPP 的命名与产品形态，但底座换成 FrankenPHP，并把 **AI Agent 接入（MCP）作为一级组件**。

- 目标用户：PHP 开发者（本地开发）、小团队（内网部署 / 演示）、开源社区
- 平台：**Windows 优先**（与 XAMPP 一致的形态）；Linux x86_64 与 Docker 变体已实现，macOS 为后续里程碑
- 差异化定位：不是“又一个 PHP 环境”，而是 **AI 时代的 PHP 运行环境**——自带 Agent（MCP 服务器），把 MySQL / Redis / 日志 / 项目环境开放给主流 AI 编码工具

---

## 2. 命名与谱系

### 2.1 字母含义

| 字母 | 组件 | 角色 |
| --- | --- | --- |
| F | FrankenPHP | 应用服务器（内置 Caddy、自动 HTTPS、worker 模式） |
| R | Redis | 分布式缓存 / 队列 / 会话 |
| A | Agent | MCP 服务器：对接 AI Agent 的工具接入层 |
| M | MySQL / MariaDB | 关系数据库（默认发行 MariaDB，字母含义不变） |
| P | PHP | 主要开发语言 |
| P | Python | 支撑语言：自动化 / AI 负载（可选组件） |

### 2.2 谱系

`LAMPP(Linux+Apache+MySQL+PHP+Perl)` → `XAMPP(X+Apache+MySQL+PHP+Perl)` → `NMPP(Nginx+MySQL+PHP+Perl)` → **`FRAMPP(FrankenPHP+Redis+Agent+MySQL+PHP+Python)`**

### 2.3 决策记录（不重复调研）

- **A 的候选评估**：APCu（进程内缓存）、Adminer（数据库管理）、Authelia（SSO/2FA）、Apache APISIX（API 网关）。
  - 结论：**A = Agent**。理由：差异化最大（同类产品无此形态）、生态时机成熟（MCP 已成事实标准）、与开源贡献目标契合。
  - APCu 不占字母，作为**内置扩展**默认附带（L1 本地缓存，与 Redis 组成两级缓存）。
  - Adminer 作为附赠开发工具（不占字母）。
  - Authelia 否决 / 移除：SSO / 2FA 属具体应用开发范畴，不作为平台组件（v1.1 定版）。
  - Apache APISIX 否决：与 FrankenPHP 内置 Caddy 职责重叠，依赖 etcd/OpenResty，过重。
- **最后一个 P**：Perl → Python。
  - 理由：Perl 在现代 PHP 开发中已无实际场景（XAMPP 中属历史包袱）；Laragon 等现代 Windows PHP 环境已用 Python 取代 Perl；Python 与 Redis / MySQL / AI 生态协同更好。
- **名称可用性**：未检索到同名知名项目，可放心使用。

### 2.4 M1 组件定版（v1.1）

- **M = MariaDB（默认）**：再分发许可更宽松、与 XAMPP 先例一致、Windows 原生支持成熟；MySQL 保留为可选。字母含义不变。
- **R = Redis（Windows 直接用 Redis）**：官方无原生 Windows 构建（官方文档推荐 Memurai / WSL）。采用社区活跃维护的 `redis-windows` 构建（随官方源码同步发布、含安全修复），固定版本 + SHA-256 校验 + 仅绑定 127.0.0.1 + 随机密码。风险中低、可接受并文档化；若维护滞后则切换 Memurai（Redis 官方 Windows 合作伙伴）。
- **P = PHP 由 FrankenPHP 提供**：不额外安装系统 PHP；Web 用
  `frankenphp php-server`，命令行使用同版本独立 `php` / `php.exe`
  （0.8.3 / FrankenPHP 1.13.2 起；0.8.2 及更早使用 `frankenphp php-cli`）。
- **Composer 随包集成**：以 `composer.phar` 分发，由独立 `php` /
  `php.exe` 执行；需验证 mbstring / openssl / xml 等 Composer 依赖扩展可用。
- **APCu / Adminer 保留**：均为轻量附赠（APCu 扩展 DLL、Adminer 单文件），不占字母，保留在默认发行中。
- **Python 保留为嵌入式轻量方案**：默认勾选的可选组件，用 uv / 嵌入式发行版按需安装，控制包体积。

### 2.5 发布模型决策（v1.2，2026-08-20）

- **产品定位**：只解决普通用户"一键安装、开箱即用"问题，**不提供**高级用户的多 PHP 版本并存（Laragon / Herd 式切换）。
- **发布形态**：类似 XAMPP——按 **FRAMPP 版本 × 组件通道 × 环境** 发布不同的一键安装包：`frampp-setup-<channel>-<version>-<env>.exe`。
- **通道**：当前仅 `8.6`（FrankenPHP 1.14.1 / PHP 8.6.0 / MariaDB 12.3.2 / Redis 8.10.1）；新增通道需 FrankenPHP 提供对应 Windows 构建并在 `channels.json` / `versions-<channel>.json` 注册。
- **发布管线**：`installer/scripts/release.ps1` 构建各通道、生成 SHA256SUMS、可选直发 GitHub Releases（tag `v<version>`）。流程见 [docs/releases.md](releases.md)。
- **命名简化（v0.7.0 计划，2026-08-29 记录）**：FRAMPP 与 PHP 大版本保持一致（当前通道 `8.5`），安装包命名自 v0.7.0 起简化为
  `frampp-<version>-<env>.<ext>`（去掉通道段）；版本与 PHP / 组件矩阵的对应关系在 Release note 中说明。
  `channels.json` 保留通道注册，当前为 `8.6`，作为版本清单（`versions-<channel>.json`）的组织方式，不再出现在文件名中。

### 2.6 Linux x86_64 变体决策（v1.3，2026-08-20）

- **目标**：与 XAMPP Linux 形态一致的**自包含一键安装包**，避开系统包管理器依赖；本机无 Linux 时由 CI（ubuntu）构建与冒烟验证。
- **发布形态**：`frampp-setup-<channel>-<version>-linux-x86_64.run`（XAMPP 风格单文件自解压安装器；内部载荷为暂存目录内容的 tar.gz，运行时自动校验、解压到目标目录并执行 `bin/frampp init` 就地初始化与启动；目录可整体移动，卸载用 `bin/uninstall`）。
- **组件矩阵（环境级版本清单 `installer/config/versions-linux-x86_64.json`）**：
  - **FrankenPHP**：官方静态构建 `frankenphp-linux-x86_64`（musl，无 glibc 依赖）；官方默认扩展集**内置 APCu / redis / mysqli / pdo_mysql / mbstring / openssl / xml / zip / intl** 等，Linux 无需单独 APCu 扩展。
  - **MySQL 8.0**（v0.7.0 起）：官方 glibc 2.17 minimal 包裁剪（`installer/scripts/linux/trim-mysql.sh`，CentOS 7 兼容、自带 OpenSSL）；v0.6.0 及以前为 MariaDB bintar / 源码编译，见 §2.12。
  - **Redis**：**官方源码 8.10.1 静态编译**（首选 Alpine musl 静态，Docker 不可用时回退宿主编译），保证与 Windows 版本一致、品牌一致且无 glibc 依赖；不用 Valkey 预编译包（品牌不一致且将 glibc 基线抬到 2.35）。
  - Composer / Adminer：与 Windows 同一文件（跨平台 phar/php），复用同一缓存。
- **运行模型**：php.ini 由 `php.ini.linux.template` 生成（静态扩展无
  `extension=` 指令）；CLI 与服务器统一通过 `bin/frampp` 包装器启动，
  CLI 使用随包 `modules/frankenphp/php` + `PHPRC`，控制面板
  `ServiceManager` 已跨平台（`kill`/`/dev/null`、去 `.exe`）。
- **安全基线不变**：127.0.0.1 绑定、随机密码、只读账号 `frampp_ro`、审计日志。

### 2.7 0.3.0 组件精简决策（v1.4，2026-08-20）

面向 0.3.0 的 Linux x86_64 安装包瘦身（目标：安装包体积显著下降，功能不变）：

- **MariaDB 精简（目标 30~50 MB）**：由官方 bintar 改为**源码编译**（`installer/scripts/linux/build-mariadb.sh`）：
  - CMake Release + `BUILD_CONFIG=mysql_release`；禁用 PHP 场景几乎不用的插件：RocksDB / Mroonga / Connect / Spider / Sphinx / S3 / OQGraph / TokuDB / Feedback / Archive / Blackhole / Example。
  - 对 `bin/` 与 `lib/plugin/` 全部可执行文件执行 `strip --strip-unneeded`。
  - 删除 `mysql-test/`、`sql-bench/`、`man/`、`include/`、`lib/*.a` 及开发工具（`mysql_config` 等）。
  - 保留 `mariadbd`/`mysqld`、`mysql`/`mariadb`、`mysqladmin`、`mysqldump`、`mariadb-install-db` 等核心工具与 `share/`（errmsg/charset 运行时必需）。
  - 取舍：仍依赖系统 glibc 与 OpenSSL（与 bintar 基线一致），换取体积大幅下降。
- **FrankenPHP 定制构建**（`installer/scripts/linux/build-frankenphp.sh`，基于官方 `build-static.sh` + static-php-cli / spc）：
  - PHP 扩展：官方默认集去掉 **intl / soap / gmp / bcmath / exif / imagick**（xdebug 不在默认集，天然不包含）；保留 APCu / redis / mysqli / mbstring / openssl / xml 等核心扩展。
  - Caddy 模块：去掉 **Mercure / Vulcain**，加入 **Souin**（HTTP 缓存，锁定兼容 commit `65cb2411…`）与 `caddy-cbrotli`。
  - `SPC_LIBC=glibc`：glibc mostly static（除 libc 外静态链接），兼容主流发行版。
  - `COMPRESS=1`：UPX 压缩最终二进制；Go 链接器 `-w -s` 去符号（spc 默认）。
  - 风险：源码构建耗时显著增长（CI 单作业约 1.5~2 h）；UPX 可能触发杀软误报（文档提示）。
- **Python 3.13 内置（精简）**：采用 `python-build-standalone` 的 `install_only_stripped` 构建（自包含、去头文件/测试/符号），二次删除 `test/ tkinter/ idlelib/ turtledemo/ __pycache__`、`include/ share/`、Tcl/Tk 原生库及开发配置，保留 pip；目标体积约 30 MB。`bin/frampp` 包装器自动把 `python/bin` 加入 PATH，`runtime.json` 记录版本。
- **影响面**：仅 Linux x86_64 变体（0.3.0）；Windows 变体保持官方预编译组件，后续里程碑再做对等精简。

### 2.8 0.4.0 Caddy access-filter 集成决策（v1.5，2026-08-21）

- **背景**：`caddy-access-filter` 是 FRAMPP 作者维护的通用 Caddy 中间件，模块 ID `http.handlers.access_filter`，Caddyfile 指令为 `access` / `filter`；在 `reverse_proxy` 前后提供可编程 access/filter 钩子，处理器与语言无关，可对接本地 FrankenPHP worker、PHP / Node / Python / Go 服务或云函数。
- **集成范围**：加入 Linux x86_64 FrankenPHP 定制构建的 `xcaddy` 模块清单，锁定 `github.com/wangbo5825/caddy-access-filter@v1.0.0`。Windows 变体仍使用官方预编译 FrankenPHP，本轮不做自定义 Caddy 模块构建。
- **默认行为**：v0.4.0 起不注入处理器配置；v0.6.0 起 Linux 默认启用本地规则模式（`default_action allow`，规则文件为空时等同放行）。
- **版本定位**：FRAMPP `VERSION` 提升至 `0.4.0`；Linux `.run` 与 Windows `.exe` 的 FRAMPP 版本号均为 `0.4.0`，组件矩阵不变。

### 2.8 Gitee 镜像方式决策（v1.4，2026-08-21）

- **同步方向**：由“Gitee 侧内置 GitHub 镜像拉取”改为“GitHub 侧 Actions 自动推送”。
- **实现**：新增 `.github/workflows/mirror-gitee.yml`，push 到 `main` 时自动把 `main`（并同步到 Gitee 默认分支 `master`）与 tags 推送到 `gitee.com/wang_bo_wang_bo/frampp`；凭据使用仓库级 secret `GITEE_TOKEN`（不落库）。
- **约束**：GitHub 仍是唯一推送源，禁止手动 push Gitee；如 Gitee 侧曾开启内置镜像同步需停用，避免双向同步冲突。

### 2.9 可移植性 / libc 决策（v1.5，2026-08-24）

- **问题**：0.3.0 源码编译 MariaDB/FrankenPHP 在 CI `ubuntu-latest`（glibc 2.39）与本机 WSL Ubuntu 26（glibc 2.43）上执行，产物带 `GLIBC_2.38` 及以上符号要求，无法在旧 glibc 发行版运行（报 `GLIBC_2.38 not found`）。
- **根因**：glibc 向下兼容——新 glibc 编译的二进制不能在旧 glibc 运行，反之可以。
- **FrankenPHP → musl 完全静态**：改为在 `alpine:3.21` 容器内以 `SPC_LIBC=musl` 构建（`installer/scripts/linux/build-frankenphp-musl.sh`），产物不链接 glibc，可运行于任意 glibc 版本甚至 Alpine；这也是 FrankenPHP 官方静态构建默认方式。spc 运行需 PHP ≥ 8.4，由 Alpine 的 `php84` 包提供。
- **CPU ISA 基线（v0.8.4 补充）**：musl 静态只解决 libc 依赖，不保证 CPU 指令集兼容。x86_64 构建不得使用 SPC 的 `native-native-musl` 或 `-march=native`；固定为
  `SPC_TARGET=x86_64-linux-musl` 和 `-march=x86-64-v2`，
  确保 Sandy Bridge / Xeon E5-2660（AVX，无 AVX2/ADX）可启动。CI 使用
  QEMU Sandy Bridge 模型验证 PHP CLI 与 FrankenPHP。
- **MariaDB → glibc 2.31 基线**：MariaDB 无法轻易静态化，改在 `ubuntu:20.04` 容器内编译（`installer/scripts/linux/build-mariadb-glibc.sh`），把最低 glibc 要求锁到 2.31，覆盖 Ubuntu 20.04+、Debian 11+、RHEL 9 / Rocky 9 / Alma 9（glibc 2.34）。新增 `assert-glibc-max.sh` 校验，CI 冒烟断言防止回归。
- **Redis / Python 不受影响**：Redis 用 Alpine musl 静态编译；Python 用 python-build-standalone（自带低 glibc 基线）。

### 2.10 Docker 变体决策（v1.6，2026-08-24）

- **目标**：提供**单个 all-in-one 公共镜像**，让 Docker 用户无需安装任何组件即可一键启动完整 FRAMPP 技术栈；保持与 XAMPP“单包即完整环境”的产品形态一致。
- **镜像形态**：单镜像内置 FrankenPHP + MariaDB + Redis + Agent（MCP）+ 控制面板 + 精简 Python，而不是多容器 Compose；`docker-compose.yml` 仅作为端口 / 卷的便捷封装。
- **复用 Linux `.run`**：Dockerfile 不重复编译组件，构建时读取 `frampp-setup-<channel>-<version>-linux-x86_64.run`，通过新增 `--extract-only` 解压载荷；不在镜像内运行 `init.sh`，因此**不烘焙随机密钥 / 数据库数据**。容器首次启动由入口脚本运行 `init.sh` 生成密钥、初始化 MariaDB 数据目录与配置。
- **基础镜像**：`debian:bookworm-slim`（glibc 基线 2.36，兼容 2.31 基线的组件产物；后续可替换为更低基线镜像）。仅安装 `ca-certificates` 与 `passwd`，创建非 root 用户 `frampp` 运行服务。
- **运行模型**：入口脚本 `docker-entrypoint.sh` 作为 PID 1，复用 `bin/frampp` / `ServiceManager` 启动三件套，`trap INT TERM` 优雅停机；健康检查读取 `bin/frampp status --json` 判断至少一个服务存活。
- **卷与端口**：默认暴露 `data/`、`logs/`、`htdocs/` 三个卷；发布 8080（站点）/ 8081（控制面板），3306 / 6379 默认不发布（延续 localhost 安全基线）。
- **发布**：CI `linux-package` 作业生成 `.run` 后，`docker` 作业复用产物构建并冒烟测试；推送 `v*` tag 时发布到 `ghcr.io/wangbo5825/frampp`（版本 tag + `latest`）。本地可用 `installer/scripts/build-docker.ps1` 构建。
- **版本定位**：FRAMPP `VERSION` 提升至 `0.5.0`；Windows `.exe`、Linux `.run` 与 Docker 镜像共享同一版本号。

### 2.11 v0.6.0 布局重构与功能决策（v1.7，2026-08-29）

- **目标**：让安装后的 FRAMPP 根目录更像标准 Linux 布局：`bin/` 放用户命令、`etc/` 放配置、
  `var/` 放运行时数据、`modules/` 放软件模块，并清理正式使用中不再需要的安装脚本。
- **安装后布局**：

  ```text
  FRAMPP_HOME/
  ├─ bin/                 # 用户命令：frampp、php、composer、python、pip、mysql、redis-cli、env、uninstall、framppd
  ├─ etc/                 # 集中配置：Caddyfile、php.ini、redis.conf、access.json、access-filter.rules、frampp.service
  ├─ modules/             # 软件模块（各自独立）
  │  ├─ frankenphp/
  │  ├─ mariadb/
  │  ├─ redis/
  │  ├─ python/
  │  ├─ agent/            # MCP 服务器
  │  ├─ control-panel/    # 控制面板（web + CLI + PHP 源码）
  │  └─ templates/        # new-project 离线项目模板
  ├─ htdocs/              # 默认站点与用户项目
  ├─ logs/                # 统一日志
  ├─ var/                 # 运行时数据：mariadb/、redis/、secrets.json、runtime.json、*.pid
  ├─ docs/ VERSION README LICENSE
  └─ installer/           # 仅保留运行时需要的 init / docker / systemd 脚本、配置与模板
  ```

- **命令统一**：`bin/` 收集必要命令；Linux 对 `modules/` 内命令建立符号链接，Windows 用 `.cmd`
  包装器。新增 `php`（独立 PHP CLI，兼容标准 `php` 命令）、`composer`、`python`、`pip`、
  `mysql`、`redis-cli` 等，并提供 `env` 脚本统一设置 `PATH` / `FRAMPP_HOME` / `PHPRC`。
- **安装脚本清理**：安装包运行时不再包含 `install.sh` 与构建脚本；`.run` 解压后直接调用
  `bin/frampp init`。`uninstall.sh` 移入 `bin/uninstall`。`installer/` 只保留运行时必要的
  `init` / Docker / systemd 脚本、版本清单与配置模板。安装提示统一中英双语。
- **配置集中**：`Caddyfile`、`php.ini`、`redis.conf`、IP 访问规则与 systemd unit 均生成到
  `etc/`；`etc/caddy.d/*.caddy` 会自动导入 Caddyfile（新增站点只需放入该目录）；
  运行时清单与密钥在 `var/`。
- **systemd 集成（Linux）**：新增 `bin/framppd`（启动三件套并保持前台）、
  `etc/frampp.service`（由模板生成）与 `installer/scripts/linux/install-systemd.sh`
  （安装 / 启用 / 启动服务；卸载时可用 `--remove`）。
- **caddy-access-filter v1.2.0**：Linux 定制 FrankenPHP 构建升级到
  `github.com/wangbo5825/caddy-access-filter@v1.2.0`，启用本地规则模式：
  精确 IP、CIDR、`code:<国家/地区码>` 规则（配合 GeoIP 数据库）；控制面板新增
  IP 访问控制页，规则写入 `etc/access-filter.rules`，并通过 Caddy admin API 热重载。
  Windows 官方预编译 FrankenPHP 暂不内置该模块，控制面板在 Windows 上提示不支持。
- **站点管理 UI（PHP 原生实现，2026-08-29 定版）**：调研 CaddyDash / CaddyManager /
  caddyproxymanager / CaddyUI 等第三方 Caddy 管理面板后，否决引入 Node/Python/Go 面板
  的方案（新增运行时、与 FrankenPHP 内嵌 Caddy 的进程模型冲突、DB 与文件式配置漂移）。
  控制面板以 PHP 原生实现站点管理（`control-panel/src/SiteManager.php` +
  `web/sites.php`）：站点以 `etc/caddy.d/<name>.caddy` 片段落盘（保持文件式为唯一事实来源，
  与 access-filter / Souin / caddy.d 语义一致），保存后重建 Caddyfile 并 POST 到
  Caddy admin API `http://127.0.0.1:2019/load`（`Content-Type: text/caddyfile`）热重载；
  Caddy 先适配并校验，非法配置返回 4xx 且保持旧配置运行，控制面板展示错误信息。
  支持 PHP / 静态 / 反向代理三种站点形态。
- **进程归因与孤儿清理（2026-08-29 定版）**：服务 PID 文件由纯整数升级为 JSON 元数据
  （`pid` / `launcher_pid` / `launcher_type` / `started_at`，兼容旧格式），
  `framppd` 启动服务时标记 `launcher_type=daemon`；`frampp status` 对「daemon 启动者已退出
  但服务仍存活」的进程标记 `ORPHAN`，`frampp cleanup`（CLI 与控制面板按钮）按进程树回收
  并删除过期 PID 文件。Windows 进程探测改用 `Get-Process`（`tasklist /FI` 在受限环境会被拒绝）。
  独立常驻 worker 脚本后续接入时沿用同一进程归因模型，作为独立进程由 ServiceManager 统一管理。
- **内部传输模式切换（2026-08-30 定版）**：默认保持 TCP（Caddy admin `127.0.0.1:2019`、
  MariaDB 3306、Redis 6379），符合多数用户习惯（可用管理工具远程/本机连库）。
  新增 `frampp mode sock` / `frampp mode tcp` 切换脚本：
  sock 模式下 Caddy admin（`admin unix//var/run/admin.sock`）、MariaDB（`--skip-networking`
  + `--socket`）、Redis（`unixsocket`）全部改用 `var/run/*.sock`，避免多实例端口冲突并提升
  本地安全性；对外站点端口（8080/8081）不受影响，仍在 Caddyfile 中配置。运行时 `runtime.json`
  记录 `mode` 与 `sockets`；控制面板 / Agent / 热重载统一经 `CaddyAdminClient`（TCP 与 unix
  socket 双支持）；`bin/env` 在 sock 模式自动设置 `MYSQL_UNIX_PORT`。Windows 不支持 unix
  socket（Caddy/MariaDB/Redis 均受限），切换脚本在 Windows 上拒绝并提示保持 TCP。
- **运行时目录迁移：installer/ → bin/ + share/（v0.7.0 计划，2026-08-30 记录）**：
  `installer/` 中安装后仍被运行时使用的文件迁出，使安装包内不再包含 `installer/` 目录：
  - `installer/scripts/linux/init.sh`、`docker-entrypoint.sh`、`docker-healthcheck.sh` → `bin/`；
  - `installer/templates/*`（Caddyfile / php.ini / redis.conf / htdocs / project-minimal）与
    `installer/runtime/frampp.service.template` → `share/templates/`；
  - `installer/runtime/bin/*`（命令包装器）→ 直接打包进 `bin/`（去掉安装时复制步骤）；
  - `installer/config/*` 与构建脚本保持仓库内 `installer/`，不进安装包（现状已是如此）。
  同步调整运行时引用：`bin/frampp init` 调用 `bin/` 下脚本、控制面板模板路径改为
  `share/templates/`（AccessManager / SiteManager / ServiceManager）、Docker entrypoint 路径、
  Windows/Linux 打包逻辑与升级文档（旧安装目录的 `installer/` 与新 `share/` 并存处理）。

### 2.12 v0.7.0 Linux 数据库组件切换 MySQL 8.0 决策（v1.8，2026-08-31）

- **背景（问题复述）**：0.6.0 自编译 MariaDB 12.3.2 在 CI（Ubuntu）上构建，
  产物需要 GLIBC 2.28+ / GLIBCXX 3.4.20+ / LIBSYSTEMD_227 / XCRYPT_2.0，无法在
  用户的 CentOS 7（glibc 2.17）测试服务器上启动。官方 MariaDB bintar 需
  glibc 2.19+；MariaDB el7 RPM 又依赖系统 OpenSSL 1.0.2（libssl.so.10），
  在 Ubuntu 20.04+ / Debian 11+ / RHEL 9 等新发行版上不存在，无法跨端复用。
- **结论（2026-08-31 定版）**：Linux x86_64 数据库组件由“源码编译 MariaDB
  12.3.2”切换为**官方 MySQL 8.0.46 Community glibc 2.17 通用二进制
  （minimal tarball）裁剪**。理由：
  - MySQL 8.0.44+ 的通用包提供 `linux-glibc2.17` 变体，正是以 CentOS 7 为
    构建基线，可在 glibc ≥ 2.17 的发行版（CentOS 7 / Ubuntu 20.04+ /
    Debian 11+ / RHEL 8/9）运行，覆盖 FRAMPP 目标范围。
  - 通用 tarball **自带 OpenSSL**（`lib/private`，`ldd` 实测），不依赖系统
    OpenSSL 版本；不依赖 systemd；服务端仅需 `libaio`（CentOS 7 默认安装，
    Debian/Ubuntu 需 `libaio1`）。
  - 官方发布，无需本地编译，构建时间与体积显著下降（minimal 包 61.6 MB 压缩）。
- **已知取舍**：MySQL 8.0 已于 **2026-04-30 EOL**（8.0.46 为最终版，
  2026-04-21 发布），作为过渡兼容方案接受；长期现代发行版基线（MySQL 8.4
  LTS / MariaDB 11.4）作为后续“双变体”路线储备，不阻塞 0.7.0。
  Windows 变体本轮**保持 MariaDB 12.3.2**，服务命名按平台区分（Linux 显示
  `mysql`，Windows 显示 `mariadb`），后续里程碑对等切换。
- **裁剪策略（`installer/scripts/linux/trim-mysql.sh`）**：minimal tarball
  已去除 debug 符号 → 解压后 `strip --strip-unneeded` → 删除
  `mysql-test/ docs/ man/ include/ *.a *.la` 与开发工具 → 保留
  `mysqld` / `mysql` / `mysqladmin` / `mysqldump` / `mysqlcheck` /
  `mysql_ssl_rsa_setup` / `my_print_defaults` / `resolveip`、
  **`lib/private`（自带 OpenSSL，必须保留）**、`lib/plugin/`、`share/`
  （errmsg / charsets 运行时必需）。预期压缩后模块 30~45 MB。
- **初始化模型**：`mysqld --initialize-insecure`（MySQL 8.0 无
  mariadb-install-db）→ 临时启动 → 用 **PHP PDO（mysqlnd，走 unix socket）**
  执行引导 SQL（设置 root 密码、创建 `root`@`127.0.0.1` 与只读账号
  `frampp_ro`），避免 mysql CLI 在新发行版缺 `libtinfo.so.5` 的依赖问题；
  关闭改用 `kill -TERM` 优雅停机。FRAMPP 创建的账号显式使用
  `mysql_native_password`（caching_sha2 在非 TLS TCP 下需 RSA 公钥，会收窄
  PHP / Adminer / CLI 兼容性；FRAMPP 仅绑定 127.0.0.1）。密钥字段迁移为
  `mysql_root_password` / `mysql_readonly_password`（兼容回读旧 `mariadb_*` 键）。
- **数据兼容**：MariaDB 数据目录与 MySQL 8.0 **不兼容**；0.6.0 → 0.7.0
  升级时数据库需重建（升级文档提供 mysqldump 导出/导入建议）。
- **CLI 客户端依赖说明**：`bin/mysql` 为官方 glibc 2.17 构建，链接
  `libtinfo.so.5`；CentOS 7 / RHEL 8/9（装 ncurses-compat-libs）可用，
  新 Debian/Ubuntu 可能缺该库——仅影响命令行客户端，**不影响 PHP
  （mysqli / PDO mysqlnd）与控制面板**；文档中说明，Docker 镜像优先保证
  PHP 链路。
- **实施确认**：本节同时确认 0.7.0 计划的两项落地——安装包命名简化为
  `frampp-<version>-<env>.<ext>`（§2.5），Linux 安装包运行时目录迁移为
  `bin/` + `share/templates/`，安装包内不再包含 `installer/`（§2.11）。

### 2.13 v0.7.1 根目录总控命令决策（v1.9，2026-09-01）

- **背景**：LAMPP（XAMPP Linux）将总控脚本放在安装根目录
  （`/opt/lampp/lampp`），用户习惯在安装目录下直接 `./lampp start|stop`；
  0.6.0 布局重构后总控入口为 `bin/frampp`，缺少根目录入口。
- **结论**：Linux 安装包在安装根目录生成符号链接 `frampp -> bin/frampp`
  （相对链接，可随目录整体移动）。打包阶段由
  `installer/scripts/build-linux-package.ps1` 创建，`init.sh` 在缺失时
  兜底重建；`bin/frampp` 仍是唯一真实入口，根目录命令仅为 LAMPP 风格别名。
  Windows 变体保持 Inno Setup 生成的 `FRAMPP Control Panel.exe`，不做对等
  命令；Docker 镜像中 `/opt/frampp/frampp` 同样存在（仅便利，不影响入口）。

### 2.14 v0.7.2 caddy-access-filter 1.2.1 升级决策（v1.10，2026-09-01）

- **结论**：Linux x86_64 FrankenPHP 定制构建中锁定的
  `github.com/wangbo5825/caddy-access-filter` 由 v1.2.0 升级到 **v1.2.1**
  （IP 访问过滤模块错误修正版本）；同步更新构建缓存标记
  （`-musl-accessfilter1.2.1`）与脚本 / 注释中的 v1.2.0 引用，防止缓存复用
  与模块版本不一致。
- **影响面**：仅 Linux 定制构建产物与控制面板 IP 访问控制；规则格式
  `<IP|CIDR|code:XX> <allow|block>` 与热重载接口保持不变，Windows 官方
  预编译 FrankenPHP 仍不内置该模块。
- **版本定位**：FRAMPP `VERSION` 提升至 `0.7.2`；组件矩阵与其余运行时行为
  不变。

### 2.15 v0.8.0 caddy-panel 集成与服务体验决策（v1.11，2026-09-06）

- **caddy-panel 集成**：本地独立项目 caddy-panel（PHP 8.1+ / Vue 3）以 git
  子模块固定引用，随包安装为 `modules/caddy-panel`，作为 8081 控制台的
  Caddy 管理界面子路由 `/panel`（`handle_path /panel/*`）。站点 / Caddyfile /
  证书 / 日志 / 快照恢复由 caddy-panel 提供；服务启停、状态与 IP 访问控制
  暂留平台控制台（8081 根路径）。
- **Caddyfile 组装模型**：主 Caddyfile = `etc/global.caddy`（全局选项 +
  FRAMPP 托管站点 8080/8081）+ `import etc/caddy.d/*.caddy`，与 caddy-panel
  的组装结构一致，避免双写冲突；init / AccessManager 与 caddy-panel 共享
  该结构。
- **服务体验**：新增 `frampp restart [service]`；`frampp start` 启动前端口 /
  socket 占用预检 + 启动后 10s 就绪检测，失败明确报错并附日志。
- **安装包布局**：文档与 README（EN/ZH）随包置于 `share/docs/`；版本文件位于
  `etc/VERSION`（命令保留旧根路径回退）。
- **版本定位**：FRAMPP `VERSION` 提升至 `0.8.0`；caddy-exec 保留为后续候选
  （待可行性验证）；定时调度改为下一版本（v0.9.0）集成 pogo-scheduler 自
  fork（`wangbo5825/scheduler`）。

### 2.16 v0.8.1 Linux arm64 变体决策（v1.12，2026-10-11）

- **背景**：0.8.0 仅发布 `linux-x86_64` 一键安装包与单架构 Docker 镜像；
  arm64（aarch64）主机（Apple Silicon 虚拟机、树莓派、ARM 服务器、ARM 云主机等）
  无法安装。
- **结论**：新增 `linux-aarch64` 目标：独立组件矩阵
  `installer/config/versions-linux-aarch64.json`、产物
  `frampp-<version>-linux-aarch64.run`；构建与冒烟在原生 arm64 runner
  （GitHub `ubuntu-24.04-arm`）执行（编译与 `strip` 需目标架构工具链）；
  Docker 以多架构 manifest（`linux/amd64` + `linux/arm64`）发布。
- **组件矩阵差异**：
  - FrankenPHP / Redis：官方源码，与 x86_64 共用同一 tarball 与哈希，在 arm64
    上原生编译（musl 完全静态）。
  - MySQL 8.0.46：官方 aarch64 仅有 `linux-glibc2.28-aarch64` 通用包（无 minimal
    变体），沿用 `trim-mysql.sh` 裁剪；**glibc 基线为 2.28**（x86_64 为 2.17），
    覆盖 Ubuntu 20.04+ / Debian 11+ / RHEL 8+ / 树莓派 OS bullseye+，
    **不覆盖 CentOS 7 aarch64**（glibc 2.17）。
  - Python 3.13：python-build-standalone 的
    `aarch64-unknown-linux-gnu-install_only_stripped` 构建（哈希锁定）。
  - Composer / Adminer：与架构无关，两个变体共用。
- **构建与发布**：`build-linux-package.ps1` 支持 `-Env linux-aarch64`
  （架构化的 tools / staging 目录、`strip` 与 glibc 基线、`__PLATFORM__`
  占位符）；CI 增加 `linux-package-aarch64`、`docker-arm64`、`docker-manifest`
  作业；`installer/scripts/linux/smoke-test.sh` 供两个架构复用（含
  `frampp restart all` 回归断言）。
- **构建可复现性**：xcaddy 模块全部锁定版本（`caddy-cbrotli@v1.0.1`、
  `storages/otter/caddy@v0.0.20`、Souin 按 commit、`caddy-access-filter@v1.2.1`），
  两架构统一解析到 **Caddy v2.11.7**；构建缓存标记升级为
  `-modpins1` 以强制重建。
- **兼容性说明**：安装布局、配置与数据目录和 x86_64 完全一致；二进制不可跨架构
  混用，迁移到 arm64 需重新安装（可保留并复用 `var/` 数据目录）。

### 2.17 v0.8.2 Linux-only 临时版决策（v1.13，2026-10-21）

- **版本定位**：v0.8.2 是只发布 Linux（x86_64 + aarch64）的临时预发布版本，
  不生成 Windows 安装包；Windows 用户保持 v0.8.1。它将 0.9.0 计划中的第 1–3 项
  提前落地（安装器英文优先、应用目录结构、pogo-scheduler 自 fork）。
- **应用目录**：新增 `apps/<app>/{htdocs,config,src,var}`，只有 `htdocs` 是
  Web 根；默认应用为 `apps/default`（Caddy 默认站点 root 指向
  `apps/default/htdocs`）。`frampp new-project` 与站点管理默认使用该布局。
  升级兼容：裸机 init 把旧 `htdocs/` 迁移到 `apps/default/htdocs` 并保留
  `htdocs -> apps/default/htdocs` 符号链接；Docker 保留旧 `htdocs` 卷并把内容
  复制到新的 `apps` 卷（新卷 `frampp-apps`）。
- **调度器**：Linux 定制 FrankenPHP 构建加入
  `github.com/wangbo5825/scheduler/module@e492454`（pogo_scheduler v0.1.0；
  模块位于 `module/` 子目录，按 commit 固定）。全局配置
  `etc/scheduler.caddy` 通过 `import` 注入 Caddyfile 全局块；默认仅含注释（关闭），
  支持 HTTP 任务（推荐，走 PHP worker 请求链路）与外部命令任务，事件写入
  FrankenPHP 日志。Windows 官方构建不含该模块，文件不会被导入。
- **安装器语言**：Linux `.run` / init 的可见提示改为英文优先、中文第二语言；
  Windows Inno Setup 的 `StatusMsg` 改用 `[CustomMessages]` 跟随安装器语言。
- **验证**：两架构安装包 CI 冒烟新增 apps 布局断言、`pogo_scheduler` 模块存在性
  与 HTTP 模式定时触发（写入 `var/scheduler-smoke.log`）测试。

### 2.18 v0.8.3 严重安全更新决策（v1.14，2026-10-22）

- **安全背景**：PHP 官方于 2026-10-21 发布 8.5.12 安全版本，修复
  CVE-2026-109618（OOM 处理破坏请求内部状态）与 CVE-2026-109619
  （释放后的全局状态被后续请求复用）两个可导致未认证远程代码执行的严重漏洞；
  PHP 官方明确说明没有完整缓解措施，必须升级。FrankenPHP 1.13.2 同时是安全
  版本，修复 4 个 FrankenPHP 自身漏洞，包括嵌入式应用临时目录抢占导致的本地
  代码执行、断连请求占用线程池、循环数组导致进程崩溃、worker 错误状态跨请求
  泄漏。
- **版本结论**：只修改 `PHP_VERSION=8.5.12` 不足以覆盖 FrankenPHP 自身漏洞，
  因此 v0.8.3 同步将 FrankenPHP 从 1.12.7 升级至 **1.13.2**，PHP 固定为
  **8.5.12**。Windows、Linux x86_64/aarch64 与 Docker 必须使用同一安全基线；
  不再发布仍含 PHP 8.5.9 或 FrankenPHP 1.12.7 的安装包。
- **构建链变化**：FrankenPHP 1.13.2 静态构建切换到 **static-php-cli v3**。定制
  脚本由旧变量 `SPC_LIBC` / `SPC_CMD_VAR_FRANKENPHP_XCADDY_MODULES` 迁移到
  `LIBC` / `XCADDY_ARGS`，使用官方 `craft.yml` 与 `spc craft`；仍构建完全静态
  musl 二进制，并保留 Souin、`caddy-access-filter` v1.2.1、
  `pogo_scheduler` v0.1.0 等锁定模块。
- **UPX 取舍**：SPC v3 下载的 arm64 UPX 在 Alpine aarch64 构建环境中返回
  exit 127。UPX 仅为体积优化，故 0.8.3 默认关闭压缩，保留
  `FRAMPP_COMPRESS=1` 作为显式 opt-in，避免安全版本因非必要工具失败。
- **CLI 兼容变化**：PHP 8.5 下的 FrankenPHP 1.13.2 不再提供
  `frankenphp php-cli` 子命令；Linux craft 同时构建 `frankenphp,cli` SAPI，
  安装包提供 `modules/frankenphp/php`，Windows 官方包使用独立
  `modules/frankenphp/php.exe`。所有 `bin/php`、Composer、MCP、控制面板与
  init 内部调用均改用独立 CLI，并保留 0.8.2 回退路径。
- **供应链锁定**：FrankenPHP 1.13.2 源码 tarball SHA-256
  `A2557E793F325EE7CA64DA3FECFDF942F5C428D8F1E1574FD7E20BD28B346F57`；
  Windows x86_64 官方 ZIP SHA-256
  `7D856ED29A14197EF40593C50B24E2B1A030930C1AE4C6616D2A7FF2FDBE45AD`。
  版本清单显式记录 `phpVersion=8.5.12`，Windows 解压遇到新版本时先清理旧
  FrankenPHP 模块目录，避免旧二进制残留。
- **验证门槛**：Linux 两架构冒烟必须断言 PHP 精确为 8.5.12、FrankenPHP 至少为
  1.13.2、自定义 Caddy 模块仍存在且 scheduler 可触发；Windows 安装包必须
  验证内置 `php.exe` 为 8.5.12。Docker 继续由两架构 `.run` 载荷构建并发布
  manifest list。
- **兼容性评估**：PHP 8.5.9 → 8.5.12 属同一 8.5 系列补丁升级，预期应用 ABI /
  行为兼容；主要风险来自 static-php-cli v3 和 Caddy/FrankenPHP 新版本，故
  0.8.3 定位为安全修复版，不引入 v0.9.0 的安装目录 `/opt`、setcap、chroot 或
  上传策略等新功能。升级不修改配置格式、数据库结构或 `apps/` 布局。

### 2.19 v0.8.4 scheduler v0.2.0 多定时器与 CPU 兼容性（v1.19，2026-10-23）

- **版本确认**：`wangbo5825/scheduler` 已有 `v0.2.0` tag，对应 commit
  `2c8552504066cd276b704b7e6cc357405ef1b84b`。由于 Go module 位于仓库
  `module/` 子目录，xcaddy 继续按 commit 固定为
  `github.com/wangbo5825/scheduler/module@2c8552504066cd276b704b7e6cc357405ef1b84b`。
- **能力变化**：v0.2.0 新增多个命名 job，可在一个 `pogo_scheduler` 全局块中定义多套
  HTTP / command 任务；每个 job 独立拥有 interval / cron、timeout、overlap 与执行状态。
  顶层单任务语法继续兼容，但顶层任务参数不能与 `job` 块混用。
- **实施结果**：v0.8.4 已将 Linux 定制构建固定到 v0.2.0 commit；新安装的
  `etc/scheduler.caddy` 提供多个 `job` 示例，控制面板与文档同步更新。
  v0.1.0 顶层单任务语法继续兼容，但禁止与 `job` 块混用。
- **CPU 兼容性结果**：v0.8.3 的 x86_64 产物由 SPC `native-native-musl`
  路径生成，入口无条件使用 AVX2，导致 Sandy Bridge 启动 `SIGILL`。v0.8.4 固定
  `SPC_TARGET=x86_64-linux-musl` 与 `-march=x86-64-v2`，
  构建缓存标记包含脚本指纹与 CPU 基线，CI 使用 QEMU `-cpu SandyBridge`
  分别运行独立 PHP CLI 和 FrankenPHP。PHP 8.5.12 / FrankenPHP 1.13.2
  安全修复保持不变。
- **验收结果**：冒烟测试同时运行一个频繁 HTTP job 与一个耗时 job，验证
  前者在后者运行期间继续触发；随后恢复 v0.1.0 顶层配置，验证兼容性。

### 2.20 v0.9.0 运行时依赖与静态资源缺陷计划（v1.18，2026-10-22，仅记录）

- **libaio 缺陷**：部分 Linux 环境启动 MySQL 时报
  `error while loading shared libraries: libaio.so.1`。MySQL 8.0 官方通用包动态依赖
  `libaio.so.1`，而新发行版的 t64 迁移通常只提供 `libaio.so.1t64`。v0.9.0 在拉起
  MySQL 前检查 ELF `DT_NEEDED` / `ldd`，提供发行版对应安装指引；优先将兼容库或 shim
  放在 FRAMPP 自有库目录，禁止静默写入系统 `/usr/lib`。
- **空数据目录案例**：首次初始化失败后，现场曾手工执行
  `mysqld --initialize --user=<user> --datadir=<FRAMPP_HOME>/modules/mysql/data`。
  当前 FRAMPP 的权威目录是 `var/mysql`，ServiceManager 也只使用该目录，因此
  `modules/mysql/data` 即使初始化成功也不会被识别。现有 init 在
  `mysqld --initialize-insecure` 失败后只警告并继续，属于延迟暴露失败；v0.9.0 必须
  fail-fast、打印权威目录与初始化日志，并由 `frampp db doctor` 检查
  `var/mysql/mysql.ibd`、`runtime.json.db_initialized` 与非标准数据目录。
- **静态文件被 PHP 处理的缺陷**：现场缺省 / 子站点片段为
  `http://:8090 { root * ...; route { try_files {path} {path}/index.php index.php; php; file_server } }`。
  裸 `php` 没有 `.php` matcher，会处理同一 route 中的静态文件，导致 CSS 等资源返回
  `text/html`；缺失静态文件也可能经 `try_files` 回退到 `index.php`。v0.9.0 要求生成器
  统一输出 `@php path *.php` + `php @php`，并在 fallback 前对 CSS/JS/字体/图片/sourcemap
  等资源使用独立 `file_server` 短路，缺失资源返回 404。默认站点、任意端口子站点、
  8081 控制台与 `/panel` 均需覆盖，旧裸 `php` 配置需迁移或由 doctor 报告。
- **验证要求**：CI 同时断言真实 CSS 为 `200 + text/css`、缺失 CSS 为 `404`；
  libaio 冒烟覆盖缺包自检与 t64 兼容路径，确保错误可操作且正常环境不受影响。

### 2.21 v0.8.5 PHP 安全升级与指纹收敛（v1.20，2026-11-22）

- **安全基线**：PHP 官方于 2026-11-19 发布 **8.5.13**，修复多项安全公告，
  包括 Core 魔术方法回溯 UAF、shutdown 后 fatal backtrace 全局状态复用的 UAF、
  Session 文件覆盖/序列化不匹配/中断关闭 UAF、Timezone cache UAF、
  DOM XML 序列化 double free、PHP-CGI PATH_INFO 越界及 Streams 凭据泄漏等问题，
  其中多项可导致远程代码执行。FRAMPP 固定 PHP **8.5.13**。
- **FrankenPHP 版本**：同步升级到 **1.13.6**。该版本在发布当天为 Linux/Windows
  static、Windows ZIP 与 Docker 镜像内置 PHP 8.5.13，并修复 Go 抢占信号干扰 PHP
  系统调用、配置重载期间 worker restart 崩溃等问题。Windows 直接使用官方
  1.13.6 ZIP，禁止混用 8.5.12 的 `php.exe` / `php8ts.dll`；Linux 定制构建固定
  FrankenPHP 1.13.6 源码并显式 `PHP_VERSION=8.5.13`。
- **公开指纹最小化**：默认站点与应用模板不得输出 PHP 精确版本；PHP 配置首次生成
  以及升级时均强制 `expose_php=Off`、`display_errors=Off`、
  `display_startup_errors=Off`、`html_errors=Off`、`zend.exception_ignore_args=On`，
  详细异常只写日志。PHP stream wrapper 使用不含产品名/版本的通用 User-Agent。
- **HTTP 指纹**：Caddy 默认站点、控制台、`/panel` 和自定义站点统一导入指纹片段：
  deferred 删除 `Server`、`X-Powered-By`、`X-Powered-By-PHP`、`Via`；
  Caddy 错误页只返回固定通用文本，不包含 Caddy/FrankenPHP/PHP/FRAMPP 版本或内部路径。
  这属于降低扫描信息量，不宣称服务不可识别。
- **控制台边界**：caddy-panel 状态/安装检查不再返回或显示精确 PHP 版本；
  控制台仍仅监听 127.0.0.1。反向代理默认保留客户端 User-Agent，不伪造浏览器身份；
  外部调度 HTTP 任务如需统一 UA，使用 Caddyfile `header User-Agent ...` 显式配置。
- **版本定位**：FRAMPP `VERSION` 提升到 **0.8.5**；Windows x64、Linux x86_64/
  aarch64 与多架构 Docker 共用该安全基线。配置、数据库、`apps/` 布局与密钥无需迁移。
- **验证门槛**：Linux 两架构必须精确断言 PHP 8.5.13、FrankenPHP ≥ 1.13.6；
  HTTP 冒烟断言响应头无版本指纹、通用错误页无内部信息、默认首页不含 PHP 版本；
  QEMU Sandy Bridge、scheduler v0.2.0、多任务和静态资源回归继续通过；Windows
  安装包内置 `php.exe` 必须报告 8.5.13。
- **同时纳入**：数据库启动就绪探测采用即时首探、100 ms 轮询和 60 秒数据库硬上限，
  避免 MySQL 在慢盘 / InnoDB recovery 时被误判失败；正式的可配置超时与协议级
  健康检查仍保留在 v0.9.0 计划。

### 2.22 v0.9.0 统一安全配置（v1.21，2026-12-05）

- **目标**：把分散在 Caddyfile、php.ini、站点生成器和文档中的指纹收敛策略收敛到
  `etc/security.json`，降低安全配置成本，并让默认站点、控制面板生成站点与 opcode
  发布使用同一策略。
- **配置项**：`serverHeader`（默认无版本 `Caddy`，空字符串表示删除）、
  `sessionName`（默认 `app_session`，避免 `PHPSESSID` 指纹）、
  `stripPhpHeaders`、`stripFrameworkHeaders`、`denyDirectPhp`、
  `denyProtectedArtifacts`。
- **生效路径**：Windows/Linux init 只创建缺失的 `etc/security.json`；控制面板
  `AccessManager` 渲染 Caddyfile 时应用隐私头与拦截规则；FrankenPHP 启动前同时
  重生成 Caddyfile / php.ini，因此修改配置后执行 `frampp restart frankenphp` 即可生效。
- **默认安全值**：对外只显示无版本 `Server: Caddy`；删除 PHP / 框架调试头；使用中性
  Session Cookie 名；默认拒绝 `.fpoc`、`.far`、`.key` 的 HTTP 下载。直接 `.php`
  隐藏默认关闭，避免破坏传统应用；启用后仅适合具有 `index.php` 前端控制器的应用。
- **文档**：新增 `docs/user/security-config.md`，覆盖配置字段、推荐示例、生效方式、
  `curl` 验证、自定义站点、反向代理边界、opcode 产物和局限。
- **定位**：这是降低扫描信息量与误报的配置层，不宣称服务器匿名化，也不替代 PHP /
  FrankenPHP 安全更新、上传白名单、访问控制或 opcode 保护。

### 2.23 v0.9.0 PHP 8.6 与 opcode 防护（v1.22，2026-12-05）

- **运行时**：FRAMPP 版本提升到 **0.9.0**，Windows / Linux / Docker 统一使用
  **PHP 8.6.0 + FrankenPHP 1.14.1**。FrankenPHP 1.14.1 是安全版本，修复
  OPcache JIT `getenv()` UAF、动态 document root NUL 字节、worker match 路径
  规则绕过等问题。Windows APCu 固定为官方 PHP 8.6 TS VS18 构建。
- **Linux opcode 加载器**：新增 `extensions/frampp_opcode`，静态编入 FrankenPHP
  和独立 PHP CLI。构建由 static-php-cli `custom-local` 引入，扩展依赖 OPcache
  并必须在 OPcache 之后初始化。
- **产物格式**：生成器调用同版本 PHP 的 `opcache_compile_file()` 生成原生
  OPcache `.bin`，再使用 AES-256-GCM 封装为 `.fpoc`。header 绑定 FRAMPP/PHP
  版本、架构、格式版本、加载器 ABI、源码路径哈希和 build ID；不自行维护易变
  的 `zend_op_array` 序列化格式。CLI 与 Web SAPI 的 Zend system ID 差异在
  AES-GCM 认证成功后适配到解密临时 payload，确保同构建内两种 SAPI 均可加载。
- **加载模型**：加载器在 `zend_compile_file` 前识别应用目录中的 `.fpoc`，
  对比源码 mtime / size 后解密到 `var/opcache` 的 OPcache 临时路径，调用
  OPcache 的 file-cache 反序列化函数加载 op_array，并立即删除临时 `.bin`。
  源码存在且更新时回退正常编译；源码已替换为 stub 而 opcode 缺失、损坏或
  ABI 不匹配时 fail closed。
- **分发**：散装 `.fpoc` 位于 `apps/<app>/var/opcode/artifacts/`；`.far` 使用 ZIP
  容器打包 manifest、密钥、`.fpoc` 和发布 stub。CLI 提供
  `frampp protect build|pack|install|verify|status`。
- **平台边界**：opcode 防护只支持 Linux x86_64 / aarch64；Windows 只升级 PHP
  8.6 运行时。产物绑定应用绝对路径，移动应用后必须重新编译。
- **文档**：更新 `docs/0.9.0-plan.md`，新增 `docs/0.9.0-runtime-opcode.md`
  与 `docs/user/opcode.md`，补充安全配置、安装、验证和 fail-closed 行为说明。

---

## 3. 总体架构

### 3.1 组件拓扑

```mermaid
flowchart LR
  subgraph FRAMPP[FRAMPP 一键安装包]
    FP[FrankenPHP<br/>内置 Caddy + worker 模式]
    MARIA[(MariaDB)]
    REDIS[(Redis)]
    APCU[APCu 扩展<br/>L1 本地缓存]
    AGENT[Agent / MCP 服务器]
    PY[Python 运行时<br/>可选]
    ADMIN[Adminer<br/>附赠]
    PANEL[控制面板]
  end
  DEV[AI 编码 Agent<br/>Claude Code / Cursor / Codex]
  DEV -- "MCP stdio / Streamable HTTP" --> AGENT
  AGENT --> MARIA
  AGENT --> REDIS
  AGENT --> FP
  FP --> MARIA
  FP --> REDIS
  FP --> APCU
  PANEL --> FP
  PANEL --> MARIA
  PANEL --> REDIS
```

### 3.2 缓存分层

- **L1**：APCu（进程内用户缓存；worker 模式下跨 worker 线程共享，需 `apc.enable_cli=1`）
- **L2**：Redis（跨进程 / 跨节点共享、队列、会话）
- 原则：热数据走 L1，共享状态 / 队列一律走 L2
- 注意：水平扩展时 APCu 按进程隔离，多实例共享必须用 Redis

### 3.3 运行模型要点

- FrankenPHP 采用 ZTS 线程模型，worker 模式为默认（Symfony 7.4+ / API Platform 官方支持）
- 官方基准：API Platform 应用在 worker 模式下比 FPM 快约 3.5 倍
- 自动 HTTPS：本地证书 + hosts 管理
- PHP 运行时由 FrankenPHP 自带：Web 使用 `frankenphp php-server`，命令行使用
  随包的独立 `php` / `php.exe`，不安装系统 PHP；Composer 供项目模板与
  Agent 使用

---

## 4. 仓库结构（独立目录 `frampp/`）

```text
frampp/
├─ README.md / LICENSE / CONTRIBUTING.md
├─ Dockerfile / docker-compose.yml   # 单镜像 Docker 变体
├─ docs/                  # 架构、安全、用户手册
├─ src/
│  ├─ php/                # PHP 组件源码（MCP server、控制面板后端）
│  └─ python/             # Python 辅助组件
├─ agent/                 # Agent / MCP 服务器（独立可复用包）
├─ control-panel/         # 控制面板（GUI / CLI）
├─ installer/             # 安装器脚本与打包配置
├─ templates/             # 项目模板：API Platform starter、PHP 最小工程
├─ dist/                  # 第三方二进制（FrankenPHP / MariaDB / Redis / Python）
├─ tests/                 # 单元 / 集成 / 端到端
└─ .github/workflows/     # CI（多平台矩阵）
```

### 4.1 安装后布局（仿 XAMPP）

```text
frampp/
├─ frampp                 # Linux 总控命令（LAMPP 风格；符号链接 → bin/frampp）
├─ bin/                   # 用户命令：frampp、php、composer、python、pip、mysql、uninstall、env
├─ etc/                   # 集中配置：Caddyfile、php.ini、redis.conf、access-filter.rules
├─ modules/               # 软件模块（frankenphp / mariadb / redis / python / agent / control-panel / templates）
├─ htdocs/                # 默认站点目录
├─ logs/                  # 统一日志
├─ var/                   # 运行时数据：MariaDB / Redis 数据、secrets.json、runtime.json、PID
└─ FRAMPP Control Panel.exe
```

---

## 5. Agent（MCP 服务器）设计

### 5.1 定位

FRAMPP 的“AI 接入层”：把本地环境能力封装成 MCP 工具，供主流 AI 编码工具调用。

### 5.2 协议

- v1：**MCP（Model Context Protocol）**，stdio + Streamable HTTP 两种 transport
- 路线图：**A2A（Agent2Agent，Linux Foundation / Google 主导）** 作为 2.0
- MCP 已是事实标准：Claude Code、Cursor、Codex、Cline、Copilot、Windsurf 等均支持

### 5.3 工具清单（v0.1）

| 工具 | 说明 | 安全约束 |
| --- | --- | --- |
| `mysql.list_tables` | 列出数据库表 | 只读 |
| `mysql.describe` | 查看表结构 | 只读 |
| `mysql.query` | 执行查询 | 只读账号 + 强制 LIMIT |
| `redis.keys` | 扫描 key（SCAN） | 只读 |
| `redis.get` / `redis.ttl` | 读取值与过期时间 | 只读 |
| `redis.info` | 内存 / 统计信息 | 只读 |
| `logs.tail` | 实时跟踪应用日志 | 路径白名单 |
| `logs.search` | 按关键字过滤日志 | 路径白名单 |
| `env.php_version` / `env.composer_show` | 环境信息 | 只读命令 |
| `env.services_status` | 服务启停状态 | 只读 |
| `env.project_info` | 项目结构 / composer.json | 只读 |

### 5.4 实现选型

- 首选 **PHP**（`php-mcp`，PHP 基金会合作维护），保持“PHP 为主”的定位
- 备选 **Python**（官方 MCP SDK）；若 Agent 采用 Python 实现，则“最后一个 P = Python”的叙事更强——二选一时记录取舍，不混用
- 框架无关：`php-mcp/server` 支持属性注解式声明工具，便于后续扩展
- **M2 决策（2026-08-19）**：v0.1 采用**零外部依赖**的 PHP 实现（自研 MCP stdio 传输层 + RESP 只读客户端 + 工具 `#[AsTool]` 注解）；协议兼容 MCP（initialize / tools/list / tools/call），工具注解风格与 php-mcp 对齐，后续可平滑迁移官方 SDK；理由：本地开发工具包体小、无供应链风险、在受限网络下可完整测试

### 5.5 安全边界（必须项）

- 默认仅绑定 `127.0.0.1`
- MariaDB 独立只读账号（仅 SELECT 权限，自动加 LIMIT）
- Redis 命令白名单（只读命令）
- 外部命令白名单（`php -v`、`composer show` 等只读命令）
- 全部工具调用写审计日志（缓冲到 Redis，落盘）
- 默认关闭或按项目 opt-in 开启

### 5.6 客户端接入示例

```json
{
  "mcpServers": {
    "frampp": {
      "command": "php",
      "args": ["agent/bin/frampp-mcp", "--project", "my-app"]
    }
  }
}
```

---

## 6. 关键实现要点

### 6.1 FrankenPHP

- worker 模式为默认运行方式
- PHP 由 FrankenPHP 自带：`frankenphp php-server`（Web）和独立
  `php` / `php.exe`（命令行）；Composer 通过该 CLI 集成
- 原生 Windows 支持自 v1.12 起（链接官方 Visual Studio 编译的 PHP 二进制，扩展齐全）；M1 锁定版本并校验哈希
- APCu 扩展默认启用；worker 模式需 `apc.enable_cli=1`（官方镜像默认不带，是最易踩的坑）
- `apc.shm_size` 默认预设 128M，控制面板可调
- 自动 HTTPS（本地证书 + hosts 管理）：**暂缓（2026-08-20 决策）**——仅测试用途、对用户无实际价值；若后续测试必需再启用

### 6.2 MariaDB / Redis

- 数据库默认 **MariaDB**（M 字母含义不变）；首次安装生成随机强密码，控制面板可查看 / 重置
- Redis 采用社区 `redis-windows` 构建（随官方源码同步），固定版本 + SHA-256 校验，默认仅绑定 127.0.0.1 + 随机密码；备选 Memurai（Redis 官方 Windows 合作伙伴）
- 端口冲突检测（3306 / 6379 / 443 等）
- Redis 用途：缓存、队列、会话、Agent 审计日志缓冲

### 6.3 Python

- 可选组件，默认勾选
- 用 uv / 嵌入式发行版按需安装，控制包体积
- 用途：AI 负载、数据脚本、Agent 的 Python 实现备选

### 6.4 模板与生态

- **API Platform starter**：与 FrankenPHP 同作者（Kévin Dunglas），官方 demo 即 Symfony + API Platform；v4.x 提供 Symfony / Laravel 适配。示例项目预配 worker 模式 + MariaDB + Redis，装完即可演示完整 API（Swagger + Admin + 自动文档）
- 项目模板创建通过内置 Composer 完成（`php composer.phar create-project ...`）
- Adminer：单文件数据库管理，由 FrankenPHP 直接提供

---

## 7. 安全与质量基线

- 默认安全：随机密码、localhost 绑定、最小权限、审计日志
- 测试：单元测试（PHPUnit / Pest）、组件集成测试、安装器全流程测试（Windows VM）、CI（GitHub Actions）
- 发布：GitHub Releases；代码签名列为里程碑（成本项）
- 供应链：第三方二进制哈希校验（含 MariaDB、Redis Windows 构建、composer.phar、扩展 DLL）
- 许可证：项目本体 MIT；**注意第三方二进制再分发条款**（已定：默认 MariaDB，再分发条款宽松，XAMPP 已改用 MariaDB 为先例；MySQL 仅作可选）

---

## 8. 里程碑

| 里程碑 | 内容 | 完成标准 |
| --- | --- | --- |
| M0 仓库落地 | 独立目录 + GitHub 仓库、README、LICENSE、CI 骨架、蓝图入库 | 可 clone、可提交 |
| M1 核心运行时 | FrankenPHP + MariaDB + Redis + APCu 打包；控制面板 MVP（启停 / 状态 / 端口 / 日志） | 安装后一键启动三件套（2026-08-19 已实现并本地验证：download.ps1 / init.ps1 / 控制面板 CLI + Web） |
| M2 Agent v0.1 | MCP 服务器 + MariaDB / Redis / 日志 / 环境工具 + 安全边界 | Claude Code / Cursor 可调用工具 |
| M3 开发体验 | Adminer、本地域名 / HTTPS、API Platform starter、项目一键创建 | ✅ 2026-08-20 完成并验证：Adminer 随包安装；`frampp new-project`（minimal 离线模板 / symfony / api-platform = symfony/skeleton + api-platform/core），api-demo 实测 `/api` 返回 Entrypoint JSON-LD；本地域名 / HTTPS 暂缓（仅测试用途、无用户价值，必要时再加） |
| M4 生产模式 | 安装器 / 升级流程、代码签名、多用户文档（Authelia 已移除：属应用开发范畴） | 可对外正式发布（2026-08-20 已实现：Inno Setup 安装器 + 自动初始化/自启 + 卸载清理 + 升级文档；代码签名待证书采购，属成本项） |
| M5 生态 | A2A 路线图、Linux / macOS / Docker 变体、社区贡献指南 | ✅ Linux x86_64 变体已实现（2026-08-20：版本清单 / init.sh / bin/frampp init / build-linux-package.ps1 / CI 冒烟）；✅ Docker 单镜像已实现（2026-08-24：Dockerfile / docker-compose / build-docker.ps1 / CI 构建冒烟）；macOS 与 A2A 待做 |

---

## 9. 风险与开放问题

- **PHP MCP SDK 生态年轻**：命名与“官方”归属有变动，选定后锁定维护活跃的版本
- **已定：默认 MariaDB**（再分发许可宽松），MySQL 仅作可选
- **Windows 原生 Redis**：官方无原生构建，采用社区 `redis-windows` 发行（固定版本 + 哈希校验 + localhost + 随机密码），风险中低；若维护滞后切换 Memurai。Valkey 官方暂无 Windows 支持；Linux 变体采用**官方 Redis 源码静态编译**（版本与 Windows 一致），不引入 Valkey
- **FrankenPHP Windows 构建扩展可用性**：M1 需验证官方 Windows 构建含 Composer 所需扩展（mbstring / openssl / xml）及 APCu
- **包体积**：Python 与安装器体积控制，采用可选组件 + 按需下载
- **代码签名**：Windows SmartScreen 信任成本，列为 M4
- **Agent 安全边界**：工具调用权限是社区信任的关键，优先实现并文档化

---

## 10. 下一步

1. ✅ 在独立目录创建 Codex 项目，把本蓝图作为 `docs/blueprint.md` 入库
2. ✅ M0：`git init`、README / LICENSE / CI 骨架、GitHub 仓库（wangbo5825/frampp）
3. ✅ M1：FrankenPHP + MariaDB + Redis + APCu 打包（download.ps1 / init.ps1）+ 控制面板 MVP（启停 / 状态 / 端口 / 日志），本机端到端验证通过
4. ✅ M2/M3/M4：Agent v0.1、开发体验（Adminer / 项目创建）、生产模式（Windows / Linux 安装器）已实现
5. ✅ M5 部分：Linux x86_64 `.run` 与 Docker 单镜像已实现
6. ✅ v0.6.0：布局重构（bin / etc / var / modules）、统一命令、systemd、IP 访问控制
7. ✅ 发布 **v0.7.1**（LAMPP 风格根目录总控命令）与 **v0.7.2**（caddy-access-filter 1.2.1 升级）
8. ✅ v0.8.0 改进计划已记录（2026-09-01，见 `docs/0.8.0-plan.md`）：README/docs 并入 `share/docs/` 并补齐中文版、启动前端口预检 + 启动后延迟就绪检测、`frampp restart` 指令、安装脚本提示语中英双语、`VERSION` 移入 `etc/`、缺省端口 8080/8081 冲突调研、caddy-exec 服务生命周期钩子、caddy-panel Web 管理界面（caddy-timer 定时模块为 backlog）；实施时在本蓝图补决策记录
9. ✅ 发布 **v0.8.0**（caddy-panel `/panel`、`frampp restart`、启动就绪检测、`share/docs` 布局、`VERSION`→`etc/`、安装脚本双语）
10. 下一步：**v0.9.0** 修复 libaio 启动依赖与 CSS MIME；实施 Linux 缺省安装目录
    `/opt/frampp`、非 root + setcap、chroot / 沙箱、上传内容禁止 PHP/可执行代码，
    并继续完善安装器英文优先与应用目录结构，见
    `docs/0.9.0-plan.md`；或 macOS / A2A 变体
11. ✅ 发布 **v0.8.1**（Linux arm64 / aarch64 变体、多架构 Docker 镜像、
    `frampp restart` 竞态修复）
12. ✅ 发布 **v0.8.2**（Linux-only 临时版：`apps/<app>` 布局、pogo_scheduler
    v0.1.0、安装器英文优先）
13. ✅ v0.8.3 安全更新：PHP **8.5.12**、FrankenPHP **1.13.2**、static-php-cli v3；
    Linux x86_64/aarch64、Windows x64 与多架构 Docker 统一切换到安全基线
14. ✅ v0.8.4：pogo_scheduler **v0.2.0** 多任务、Linux x86_64
    **x86-64-v2** CPU 基线、Sandy Bridge CI 启动验证；保留 PHP 8.5.12 /
    FrankenPHP 1.13.2 安全修复
15. ✅ v0.8.5：PHP **8.5.13**、FrankenPHP **1.13.6** 安全基线；默认移除
    PHP/服务器技术指纹、关闭错误回显、使用通用错误页与 User-Agent
16. 🚧 v0.9.0：PHP **8.6.0**、FrankenPHP **1.14.1** 安全基线；Linux
    x86_64/aarch64 增加加密 OPcache `.fpoc` / `.far` 源码防护，详见
    `docs/0.9.0-plan.md` 与 `docs/user/opcode.md`

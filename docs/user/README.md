# FRAMPP 用户文档 / User Documentation

随发布包附带的用户文档。v0.8.0 起安装后位于 `share/docs/user/`（旧版本在
根目录 `docs/`；Windows 安装器与 Linux 安装包均包含本目录内容）。

User documentation shipped with the installers (Windows `.exe` and Linux `.run`
include this directory under `share/docs/user/` since v0.8.0 (root `docs/` before).

## 文档 / Documents

- [安装、升级与卸载 / Install, Upgrade & Uninstall](upgrade.md)
- [Docker 镜像使用 / Docker Image Usage](docker.md)
- [定时任务 / Scheduler](scheduler.md)（Linux 0.8.2+）
- [安全与指纹 / Security & Fingerprints](security.md)
- [安全配置指南 / Security Configuration Guide](security-config.md)
- [opcode 源码防护 / Opcode Protection](opcode.md)（Linux 0.9.0）
- 快速开始 / Quick Start：安装目录下 `share/docs/README.md`（项目概览 /
  project overview；英文与中文 `README.zh-CN.md`）

## 系统要求 / System Requirements

- **Windows** — x64，Windows 10 / 11（及 Windows Server 2016+）。
- **Linux (x86_64)** — glibc ≥ 2.17 的发行版（CentOS 7 / Ubuntu 20.04+ /
  Debian 11+ / RHEL 8+ / RHEL 9+），安装包 `frampp-<version>-linux-x86_64.run`。
  FrankenPHP 与 Redis 为 musl 完全静态构建，MySQL 8.0 使用官方 glibc 2.17
  通用二进制（自带 OpenSSL，服务端可能需要 `libaio` / `libnuma`；Debian/Ubuntu 请安装
  `libaio1t64 libnuma1`，命令行 `mysql` 客户端在新 Debian/Ubuntu 可能还需要
  `libtinfo5`——不影响 PHP 与控制面板）。
  v0.8.4 起 CPU 基线固定为 **x86-64-v2**（SSE4.2/POPCNT，不要求
  AVX2/ADX），包括 Intel Sandy Bridge / Xeon E5-2660。
  Ubuntu 24.04+ / Debian 13 的 libaio 包名为 `libaio1t64`（仅提供
  `libaio.so.1t64`），请安装后创建兼容链接：
  `sudo ln -sf libaio.so.1t64 /usr/lib/x86_64-linux-gnu/libaio.so.1`。
  安装或启动前的依赖自检会明确列出缺失库；可用 `bin/frampp db doctor` 检查
  权威数据目录与初始化状态。
- **Linux (aarch64 / arm64)** — glibc ≥ 2.28 的发行版（Ubuntu 20.04+ /
  Debian 11+ / RHEL 8+ / 树莓派 OS bullseye+ 等），安装包
  `frampp-<version>-linux-aarch64.run`。官方 MySQL 8.0 仅提供 glibc 2.28 的
  aarch64 通用包（无 minimal 变体），因此 arm64 基线高于 x86_64；同样只需
  系统提供 `libaio`（arm64 的 t64 迁移路径为
  `/usr/lib/aarch64-linux-gnu/`）。
- **Docker** — 任意 Docker 引擎；镜像基于 `debian:bookworm-slim`。

## 安装包校验 / Verify Installers

```powershell
# Windows
Get-FileHash frampp-<version>-windows-x64.exe -Algorithm SHA256

# Linux
sha256sum frampp-<version>-linux-x86_64.run
```

与 GitHub Releases 中的 `SHA256SUMS.txt` 对应行比对。
Compare against the matching line in `SHA256SUMS.txt` on the GitHub Release.

## 端口 / Ports

| 端口 / Port | 服务 / Service |
| --- | --- |
| 8080 | 默认站点 / default site |
| 8081 | 控制台 / console（平台服务页 `/`，Caddy 管理界面 caddy-panel `/panel`） |
| 3306 | MySQL（Windows 为 MariaDB） |
| 6379 | Redis |

Caddy 管理界面（caddy-panel）：`http://127.0.0.1:8081/panel` —— 站点、
Caddyfile、证书、访问日志与配置快照 / 恢复，本地访问免登录（127.0.0.1）。

## 应用目录 / Application Layout

v0.8.2 起应用放在 `apps/<app>/`：

```text
apps/default/
├─ htdocs/     # 唯一的 Web 根 / the only web root
├─ config/     # 非公开配置 / non-public config
├─ src/        # 应用代码 / application code
└─ var/        # 应用运行时数据 / app runtime data
```

默认站点使用 `apps/default/htdocs`。`frampp new-project <name>` 创建
`apps/<name>/{htdocs,config,src,var}`。旧安装的 `htdocs/` 会在 init 时迁移：
裸机安装保留 `htdocs -> apps/default/htdocs` 符号链接，Docker 保留旧卷并复制到
新的 `apps` 卷。只有 `htdocs/` 会被 Caddy 提供，`config/`、`src/`、`var/`
无法通过 HTTP 访问。

## 安全基线 / Security Baseline

- 服务仅绑定 `127.0.0.1`；数据库与 Redis 不向外部暴露。
- 首次安装生成随机 MySQL root 密码、只读账号 `frampp_ro`、Redis 密码与面板令牌。
- 控制面板（`http://127.0.0.1:8081/`）的变更操作需要面板令牌。
- 默认 HTTP 响应移除 PHP/服务器技术版本，关闭 PHP 错误回显，并仅返回通用错误页。

## 常用命令 / Common Commands

Linux 安装根目录提供 LAMPP 风格总控命令 `frampp`（指向 `bin/frampp` 的符号
链接），安装后可直接执行：

```bash
./frampp status      # 查看服务状态 / show service status
./frampp start all   # 启动全部服务 / start all services
./frampp stop all    # 停止全部服务 / stop all services
./frampp restart all # 重启全部服务 / restart all services
./frampp version
```

Windows 请使用安装目录中的 `FRAMPP Control Panel.exe`，或 `bin/frampp.cmd`
命令行入口。

## 内部传输模式 / Internal Transport Mode

默认使用 TCP 端口（Caddy admin `127.0.0.1:2019`、MySQL 3306、Redis 6379），
可用管理工具直接连接数据库。若你更关注安全性与端口冲突（如同机多实例），
可切换到 unix socket 模式（**仅 Linux**）：

```bash
bin/frampp mode sock     # 切换到 unix socket（admin / mysql / redis 走 var/run/*.sock）
bin/frampp mode tcp      # 切回 TCP
bin/frampp mode status   # 查看当前模式与各组件地址
source bin/env           # sock 模式下 mysql 客户端自动走 socket
redis-cli -s var/run/redis.sock   # Redis 客户端连接 socket
```

sock 模式不影响对外站点端口（8080/8081 仍在 Caddyfile 中配置）。
Windows 不支持 unix socket，切换脚本会提示并保持 TCP。

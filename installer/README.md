# 安装器

一键安装与卸载流程、目录布局、PATH 注入、服务注册。

- 平台：Windows（Inno Setup）、Linux x86_64 / aarch64（自解压 `.run`）、Docker（多架构单镜像）
- 安装后布局见 `docs/blueprint.md` §4.1

## 组件矩阵（版本锁定见 `config/versions*.json`）

Windows：

| 组件 | 版本 | 来源 |
| --- | --- | --- |
| FrankenPHP | 1.14.1 | GitHub Releases（原生 Windows，内置 PHP 8.6.0） |
| MariaDB | 12.3.2 LTS | archive.mariadb.org |
| Redis | 8.10.1 | redis-windows 社区构建（msys2） |
| Composer | 2.10.2 | getcomposer.org |
| APCu | 5.1.28 | PECL（PHP 8.5 TS x64） |
| Adminer | 6.0.1 | adminer.org（单文件，随包安装到 apps/default/htdocs） |

Linux（x86_64 / aarch64）：

- FrankenPHP 1.14.1：源码定制构建（PHP 8.6.0、static-php-cli v3、去部分扩展 + Souin + `caddy-access-filter` + opcode 加载器，musl 完全静态）；x86_64 固定 `x86-64-v2` CPU 基线，aarch64 使用 generic CPU
- pogo_scheduler 0.2.0：`github.com/wangbo5825/scheduler/module@2c85525`，可通过 `etc/scheduler.caddy` 的多个 `job` 块启用独立 HTTP / 命令定时任务（Linux 定制构建）
- MySQL 8.0.46：官方通用包裁剪（`installer/scripts/linux/trim-mysql.sh`，自带 OpenSSL）——x86_64 用 glibc 2.17 minimal（CentOS 7 兼容），aarch64 用 glibc 2.28 通用包（官方无 arm64 minimal 变体）
- Redis 8.10.1：官方源码静态编译（目标架构原生）
- Python 3.13.15：`python-build-standalone` 精简运行时（对应架构）
- 组件矩阵：`installer/config/versions-linux-x86_64.json` / `versions-linux-aarch64.json`
- 应用布局：`apps/<app>/{htdocs,config,src,var}`（仅 `htdocs` 对外；默认应用 `apps/default`）
- 指纹收敛：默认使用无版本 `Server: Caddy`，隐藏 PHP / FrankenPHP 版本并移除
  `X-Powered-By` / `Via`，关闭 PHP 错误回显；可通过 `etc/security.json` 配置，
  错误页使用通用文本，PHP stream 请求使用不含版本信息的通用 User-Agent

## 使用

```powershell
# 1. 下载并校验全部组件（SHA-256 锁定在 versions.json）
powershell -ExecutionPolicy Bypass -File installer/scripts/download.ps1

# 2. 初始化运行时（解压、生成配置与密钥、初始化 MySQL 数据目录）
powershell -ExecutionPolicy Bypass -File installer/scripts/init.ps1

# 3. 查看 / 启动服务
bin/frampp status
bin/frampp start all
bin/frampp stop all
```

## 构建安装器与镜像（M4 / M5）

```powershell
powershell -ExecutionPolicy Bypass -File installer/scripts/build-installer.ps1
# Windows 产物：dist/installer/frampp-0.9.0-windows-x64.exe

pwsh -File installer/scripts/build-linux-package.ps1 -Env linux-x86_64
# Linux 产物：dist/installer/frampp-0.9.0-linux-x86_64.run

pwsh -File installer/scripts/build-linux-package.ps1 -Env linux-aarch64
# Linux arm64 产物：dist/installer/frampp-0.9.0-linux-aarch64.run（须在 arm64 主机/runner 上构建）

pwsh -File installer/scripts/build-docker.ps1 -ImageName frampp
# Docker 产物：frampp:0.9.0 镜像（复用上面的 .run 载荷；多架构 manifest 由 CI 合并 amd64 + arm64）
```

### Docker 镜像

Dockerfile 复用 Linux `.run` 产物，`--extract-only` 解压而不初始化，镜像首启动
时才生成随机密钥与 MySQL 数据目录。默认以非 root 用户 `frampp` 运行，入口
脚本见 `installer/scripts/linux/docker-entrypoint.sh`。

```bash
docker run -d --name frampp \
  -p 8080:8080 -p 8081:8081 \
  -v frampp-data:/opt/frampp/var \
  -v frampp-logs:/opt/frampp/logs \
  -v frampp-apps:/opt/frampp/apps \
  -v frampp-htdocs:/opt/frampp/htdocs \
  frampp:0.9.0
```

详细卷、端口与发布说明见 [docs/docker.md](../docs/docker.md)。

安装器行为：

- 打包干净运行时（不含开发机数据/密钥），安装时自动运行 `init.ps1` / `init.sh` 生成配置、密钥与 MySQL 数据目录，并启动三件套
- 卸载时先停止服务再删除（Linux 运行 `bin/uninstall`，含 `var/`、`logs/` 与 init 生成的配置）
- 安装 / 升级 / 卸载流程见 [docs/upgrade.md](../docs/upgrade.md)
- 额外站点配置：把 `*.caddy` 文件放入安装目录 `etc/caddy.d/`，Caddyfile 会自动导入

## 安全与供应链

- 所有第三方二进制固定版本并校验 SHA-256；`dist/binaries/` 不入库（见 `.gitignore`）
- 服务默认仅绑定 `127.0.0.1`；数据库 / Redis 密码与控制面板令牌由 `init.ps1` 随机生成，存于 `var/secrets.json`
- 控制面板 Web 端（127.0.0.1:8081）的启停操作必须携带面板令牌
- 代码签名列为里程碑 M4 的成本项（证书采购），当前安装器未签名，SmartScreen 可能提示

# AGENTS.md — FRAMPP 开发指南

本文件是 Codex 等编码代理在本仓库工作的入口说明。开始任何任务前，请先阅读 [docs/blueprint.md](docs/blueprint.md)。

## 项目一句话

FRAMPP = FrankenPHP + Redis + Agent(MCP) + MySQL + PHP + Python：面向现代 PHP 开发者的“一键安装、开箱即用”运行环境与开发平台。

## 当前状态

- 当前里程碑：**M4 生产模式（已实现）**——Inno Setup 安装器、发布管线（channels / releases）、升级文档
- Linux 变体（M5 部分）：**linux-x86_64 / linux-aarch64 一键安装包**已实现——`versions-linux-{x86_64,aarch64}.json` + `installer/scripts/linux/*`（init/install/uninstall/build-redis/trim-mysql/smoke-test）+ `build-linux-package.ps1`，CI 分别在 ubuntu-latest 与 ubuntu-24.04-arm 上构建并冒烟
- Docker 变体（M5 部分）：**多架构单镜像 all-in-one**已实现——`Dockerfile` + `docker-compose.yml` + `installer/scripts/linux/docker-*.sh` + `build-docker.ps1`，复用 `.run` 产物，CI 构建/冒烟/tag 推送 GHCR 并通过 manifest list 合并 amd64 + arm64
- 当前版本 **v0.9.0（2026-12-06）**：PHP **8.6.0** + FrankenPHP **1.14.1** 安全基线；Linux x86_64 固定 `x86-64-v2` CPU 基线；Linux 新增加密 OPcache `.fpoc` / `.far` 源码防护，默认隐藏 PHP 精确版本与服务器技术响应头
- v0.9.0 Linux 硬化：默认 `/opt/frampp`、非 root systemd 沙箱、`frampp cap`、上传脚本禁执行、静态资源 MIME 短路、MySQL `libaio`/`libnuma` 诊断与 `frampp db doctor`
- 下一步：完成 v0.9.0 双架构 Docker/Release 最终验收，之后进入 macOS / A2A 或后续安全更新

## 目录约定

| 目录 | 内容 |
| --- | --- |
| `src/php/` | PHP 组件源码（MCP server、控制面板后端） |
| `src/python/` | Python 辅助组件 |
| `agent/` | Agent / MCP 服务器（独立可复用包） |
| `control-panel/` | 控制面板 |
| `installer/` | 安装器与打包配置 |
| `templates/` | 项目模板（API Platform starter、PHP 最小工程） |
| `dist/` | 第三方二进制（**禁止提交**，由脚本下载） |
| `tests/` | 单元 / 集成 / 端到端测试 |
| `docs/` | 蓝图与设计文档 |

## 规则

1. **不向 `dist/` 提交第三方二进制**；大文件一律由安装器 / 构建脚本下载并校验哈希。
2. 影响架构的决策先更新 `docs/blueprint.md` 的决策记录，再动手。
3. 提交信息使用英文，遵循 Conventional Commits（`feat` / `fix` / `docs` / `chore` / …）。
4. 默认目标平台为 Windows；涉及跨平台行为时在 CI 矩阵（ubuntu + windows）中验证。
5. 修改代码后必须通过对应测试，或至少执行 `php -l` 语法检查。
6. 安全基线（localhost 绑定、只读账号、命令白名单、审计日志）是硬性要求，不允许为方便而放宽。

## 常用命令

- 语法检查：`php -l <file>`
- CI：`.github/workflows/ci.yml`（push / PR 自动执行）

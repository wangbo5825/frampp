# FRAMPP v0.9.0

## English

FRAMPP 0.9.0 is a runtime and application-protection upgrade.

- PHP **8.6.0** and FrankenPHP **1.14.1** across Windows, Linux and Docker.
- Linux x86_64/aarch64 encrypted OPcache protection with `.fpoc` files,
  ZIP-based `.far` bundles, and the `frampp protect` command family.
- Source and opcode can coexist during testing. Newer source falls back to
  normal PHP execution; protected deployments use a fail-closed stub.
- Artifacts are bound to the exact FRAMPP/PHP build, PHP system ID, architecture
  and application path. Unsupported builds or architecture mismatches refuse to
  execute a protected script.
- Unified `etc/security.json` settings for versionless server responses, neutral
  session names, framework/PHP header removal, optional direct-PHP blocking and
  protected-artifact download blocking.
- Linux installs under `/opt/frampp`, supports non-root service operation with
  `frampp cap`, includes a hardened systemd sandbox, blocks executable uploads
  below `uploads/`, and returns 404 instead of HTML for missing static assets.
- Linux installers include the existing sandbox hardening, upload safeguards,
  static-file MIME fixes and MySQL dependency diagnostics.

Windows receives the PHP 8.6/FrankenPHP security upgrade; encrypted opcode
protection is Linux-only.

Verify downloads with `SHA256SUMS.txt`.

## 中文

FRAMPP 0.9.0 是一次运行时与源码防护的大版本升级。

- Windows、Linux 与 Docker 统一升级到 PHP **8.6.0** / FrankenPHP **1.14.1**。
- Linux x86_64/aarch64 新增加密 OPcache 防护，支持 `.fpoc`、
  ZIP 格式 `.far` 和 `frampp protect` 命令。
- 测试阶段源码与 opcode 可并存，源码更新后自动回退；保护发布使用
  fail-closed stub，opcode 不可用时不执行公开源码。
- 产物绑定 FRAMPP/PHP 精确版本、PHP system ID、架构与应用路径；版本或
  架构不匹配且没有源码回退时拒绝执行。
- `etc/security.json` 统一管理无版本服务器响应、中性 Session 名称、
  PHP/框架头清理、直接 PHP 访问限制和受保护产物下载限制。
- Linux 默认安装到 `/opt/frampp`，支持非 root 服务与 `frampp cap` 文件能力，
  提供 systemd 沙箱，禁止 `uploads/` 下脚本执行，并修复缺失静态资源回退为
  HTML 的问题。
- Linux 安装包继续包含沙箱加固、上传安全、静态资源 MIME 修复与 MySQL
  依赖诊断。

Windows 获得 PHP 8.6 / FrankenPHP 安全升级；加密 opcode 防护仅支持 Linux。

请使用 `SHA256SUMS.txt` 校验下载文件。

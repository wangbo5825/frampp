# FRAMPP opcode 源码防护 / Opcode Protection

FRAMPP 0.9.0 在 Linux x86_64 / aarch64 构建中加入 `frampp_opcode` 加载器。
它把同一 PHP/FrankenPHP 构建生成的 OPcache opcode 加密为 `.fpoc`，运行时只
在加载期间短暂还原为 OPcache 临时缓存，并立即删除。

该功能用于提高 AI 工具、自动扫描器和普通文件查看器读取业务源码的成本，
不是不可破解的 DRM。已经获得本机调试权限、密钥或内存转储能力的人仍可分析
运行中的 opcode。

## 支持范围

- FRAMPP **0.9.0**
- PHP **8.6.0**
- FrankenPHP **1.14.1**
- Linux `x86_64` / `aarch64`
- 不支持 Windows

`.fpoc` 与 `.far` 精确绑定 FRAMPP/PHP 版本、加载器 ABI、架构、路径和构建 ID；
CLI 与 Web SAPI 的 PHP system ID 差异会在认证后适配到临时 OPcache payload。
PHP 补丁升级、FrankenPHP 升级或 FRAMPP 重新构建后必须重新生成。

产物还绑定生成时的应用绝对路径。Linux 默认安装目录 `/opt/frampp` 可直接分发；
把应用移动到不同绝对路径后必须重新构建。

产物目录默认为 `var/opcode/artifacts`，可通过 Linux `php.ini` 中的
`frampp_opcode.artifact_dir` 指定为应用根目录内的其他安全相对路径。禁止绝对
路径和 `..`。

## 源码与 opcode 并存

开发环境中保留原始 `.php` 源码，并在以下位置生成产物：

```text
apps/<app>/
├─ htdocs/...
├─ src/...
└─ var/opcode/
   ├─ opcode.key
   ├─ manifest.json
   └─ artifacts/
      └─ htdocs/index.php.fpoc
```

加载器优先使用与源码时间和大小一致的 opcode。以下情况自动回退源码：

- 源码比 opcode 新；
- 源码大小发生变化；
- opcode 缺失、损坏或绑定不匹配；
- 尚未为该文件生成 opcode。

保护发布模式下应将业务 `.php` 替换为不包含业务逻辑的 stub：

```php
<?php /* FRAMPP-OPC-STUB */ throw new RuntimeException('FRAMPP protected opcode failed to load');
```

没有可用 opcode、也不是真实源码时，加载器拒绝执行并返回通用服务器错误。

## 构建

进入 FRAMPP Linux 安装目录：

```bash
bin/frampp protect build --app default
```

默认编译应用中的 `htdocs/`、`src/`、`vendor/` 和 `bin/`。也可只编译指定路径：

```bash
bin/frampp protect build --app default --path src --path htdocs
```

检查状态：

```bash
bin/frampp protect status --app default
bin/frampp protect verify --app default
```

成功后必须重启 FrankenPHP：

```bash
bin/frampp restart frankenphp
```

无法生成 opcode 的单个文件会记录在 `manifest.json` 的 `skipped` 列表中，不会
中止其他文件。开发模式继续使用这些源码；保护发布前应检查 `skipped`，必要时
排除动态生成文件或保留明确允许的源码白名单。

## 打包为 FAR

`.far` 是 ZIP 容器，包含 manifest、密钥、`.fpoc` 和用于保护发布的 stub：

```bash
bin/frampp protect pack --app default --output /tmp/default.far
```

查看内容可直接使用 ZIP 工具，但不要公开分发 `opcode.key`。`.far` 中的密钥
是为了便于把同一构建交付到目标机器；它提供的是基础源码保护，不是许可控制。

## 安装和保护发布

只安装 opcode，保留现有源码用于开发：

```bash
bin/frampp protect install /tmp/default.far --app default
```

安装产物并把源码替换为 stub：

```bash
bin/frampp protect install /tmp/default.far --app default --stubs
```

如果目标源码不是 stub，安装器默认拒绝覆盖。确认目标是无源码发布目录后，
可显式使用：

```bash
bin/frampp protect install /tmp/default.far --app default --stubs --force-stubs
```

`--force-stubs` 会覆盖目标 `.php` 文件。执行前应完成源码备份或版本控制提交。

## 安全边界

- 密钥和产物位于 Web 根之外；
- Caddy 默认拒绝下载 `.fpoc`、`.far` 和 `.key`；
- 加密使用 AES-256-GCM，header 作为认证附加数据；
- 解密后的 OPcache `.bin` 只短暂写入 `var/opcache`，加载后立即删除；
- 上传目录中的 `.fpoc` / `.far` 绝不能被自动安装或加载；
- opcode 中包含运行时字符串和路径，只能在受控权限目录中处理；
- 不能替代 PHP 安全更新、上传校验、访问控制或审计日志。

## 常见问题

### `frampp_opcode extension is not loaded`

opcode 防护只随 Linux 自定义 FrankenPHP 构建发布。Windows 官方构建没有该扩展。

### `OPcache bytecode cache was not generated`

确认 `opcache.enable_cli=1`、`opcache.file_cache` 可写，并且生成器与 Web
使用完全相同的 PHP 8.6.0 / FrankenPHP 1.14.1 构建。

### opcode 更新后仍执行旧代码

执行 `bin/frampp restart frankenphp`，让 worker 和 OPcache 重新加载。不要只替换
`.fpoc` 文件。

### 直接请求 `.php` 返回异常

如果源码已经替换为 stub，但没有匹配的 `.fpoc`，系统会 fail closed。恢复源码或
重新安装正确的 `.far`。

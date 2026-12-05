# FRAMPP 安全配置指南 / Security Configuration Guide

FRAMPP 0.9.0 起使用统一的运行时安全配置文件：

```text
etc/security.json
```

安装和升级时会自动创建该文件。配置文件用于控制响应指纹、PHP 会话 Cookie
名称和敏感产物访问，不需要手工修改 Caddyfile 或 php.ini。

## 默认配置

```json
{
  "schema": 1,
  "serverHeader": "Caddy",
  "sessionName": "app_session",
  "stripPhpHeaders": true,
  "stripFrameworkHeaders": true,
  "denyDirectPhp": false,
  "denyProtectedArtifacts": true
}
```

| 配置 | 默认值 | 说明 |
| --- | --- | --- |
| `schema` | `1` | 配置格式版本，当前只支持 `1` |
| `serverHeader` | `"Caddy"` | 对外的无版本 `Server` 值；设为 `""` 时完全删除 `Server` |
| `sessionName` | `"app_session"` | PHP 会话 Cookie 名，避免默认 `PHPSESSID` 暴露 PHP |
| `stripPhpHeaders` | `true` | 删除 `X-Powered-By`、`X-Powered-By-PHP` 和 `Via` |
| `stripFrameworkHeaders` | `true` | 删除常见框架调试头，如 `X-Runtime`、`X-Debug-Token` |
| `denyDirectPhp` | `false` | 对导入 FRAMPP 隐私片段的站点隐藏直接 `.php` 访问 |
| `denyProtectedArtifacts` | `true` | 禁止通过 HTTP 下载 `.fpoc`、`.far` 和 `.key` |

不要填写精确版本，例如 `Caddy/2.11.7`。版本信息应只保留在本地诊断、
日志和发布清单中。

## 推荐配置

### 对外提供服务

```json
{
  "schema": 1,
  "serverHeader": "Caddy",
  "sessionName": "app_session",
  "stripPhpHeaders": true,
  "stripFrameworkHeaders": true,
  "denyDirectPhp": true,
  "denyProtectedArtifacts": true
}
```

`denyDirectPhp=true` 适用于具有前端控制器 `index.php` 的应用，例如
Symfony、Laravel、Slim 和 API Platform。公开地址应使用 `/`、`/login`、
`/api/users` 等无 `.php` 路径。直接访问 `*.php` 会返回通用 404。

不具有前端控制器的传统应用应保持 `denyDirectPhp=false`，否则原地址将无法执行。

### 完全隐藏服务器头

```json
{
  "serverHeader": ""
}
```

该模式只删除 `Server`，不会提高其他安全能力。部分扫描器仍能根据 Cookie、
路由、错误行为、TLS 和 HTTP 特性识别服务类型。

## 应用配置

修改 `etc/security.json` 后执行：

```bash
bin/frampp restart frankenphp
```

启动 FrankenPHP 时会重新生成 Caddyfile 和 PHP 配置。仅重新加载站点片段不会
自动更新 PHP 会话名，因此建议使用完整的 FrankenPHP 重启。

Windows 可使用控制面板执行重启，或运行：

```powershell
bin\frampp.cmd restart frankenphp
```

## 验证

检查普通响应：

```bash
curl -sS -D - -o /dev/null http://127.0.0.1:8080/
```

检查错误响应：

```bash
curl -sS -D - http://127.0.0.1:8080/not-found
```

预期结果：

- `Server` 为 `Caddy`，或者配置为空时不出现；
- 不出现 `X-Powered-By`、`X-Powered-By-PHP`、`Via`；
- 不泄露 FrankenPHP、PHP 或 FRAMPP 精确版本；
- 错误页不包含堆栈、内部路径和异常参数；
- 新会话 Cookie 使用 `sessionName` 配置的名称；
- `.fpoc`、`.far` 和 `.key` 请求返回 404。

检查会话 Cookie：

```bash
curl -sS -D - -o /dev/null http://127.0.0.1:8080/
```

启用新的 `sessionName` 后，旧 Cookie 会失效，用户需要重新登录。生产升级前应
安排会话迁移或维护窗口。

## 自定义站点

内置默认站点和 FRAMPP 站点管理器生成的站点会自动导入：

```caddy
import frampp_fingerprint_privacy
```

手工维护的 `etc/caddy.d/*.caddy` 站点也必须导入该片段，否则不会应用统一
响应头和敏感文件拦截。

处于反向代理后方的 FRAMPP 只能控制自身响应。外层 CDN、Nginx、Apache 或云网关
如果重新添加 `Server` 或 `X-Powered-By`，必须在最外层同步删除。

## 与 opcode 发布配合

受保护的应用可以使用散装 `.fpoc` 或 `.far` 包。无论采用哪种形式：

- 产物和密钥目录应位于 Web 根之外，例如 `apps/<app>/var/opcode/`；
- 默认配置会额外拒绝 `.fpoc`、`.far` 和 `.key` 的 HTTP 请求；
- 上传目录中的这些文件不得自动加载；
- 使用 `frampp protect install` 等显式命令安装；
- FRAMPP、PHP 或架构不匹配且没有源码回退时必须拒绝访问。

## 局限

该配置用于降低自动扫描获得的信息量和误报，不是匿名化或强 DRM：

- 应用自己的路由、Cookie、响应格式和错误内容仍可能暴露框架；
- 扫描器仍可根据协议行为识别 Caddy、PHP 或具体应用；
- 隐藏版本不能替代 PHP/FrankenPHP 安全更新；
- 客户端执行环境中的 opcode 仍可能被调试、导出或分析；
- `denyDirectPhp` 是路由加固，不是身份认证、WAF 或访问控制。

仍应启用 localhost 绑定、只读数据库账号、随机密码、上传白名单、审计日志和
定期安全更新。

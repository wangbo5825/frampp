<?php

declare(strict_types=1);

namespace Frampp\ControlPanel;

require_once __DIR__ . '/Config.php';

/**
 * Runtime security settings loaded from etc/security.json.
 *
 * The defaults deliberately keep the public response free of PHP/FrankenPHP
 * fingerprints while exposing only the versionless Caddy product name.
 */
final class SecurityManager
{
    /** @var array<string,mixed> */
    private const DEFAULTS = [
        'schema' => 1,
        'serverHeader' => 'Caddy',
        'sessionName' => 'app_session',
        'stripPhpHeaders' => true,
        'stripFrameworkHeaders' => true,
        'denyDirectPhp' => false,
        'denyProtectedArtifacts' => true,
    ];

    public function __construct(private readonly Config $config)
    {
    }

    /**
     * @return array{
     *   schema:int,
     *   serverHeader:string,
     *   sessionName:string,
     *   stripPhpHeaders:bool,
     *   stripFrameworkHeaders:bool,
     *   denyDirectPhp:bool,
     *   denyProtectedArtifacts:bool
     * }
     */
    public function config(): array
    {
        $path = $this->config->etcDir('security.json');
        if (!is_file($path)) {
            return self::DEFAULTS;
        }

        $raw = json_decode((string) file_get_contents($path), true, 512, JSON_THROW_ON_ERROR);
        if (!is_array($raw)) {
            throw new \RuntimeException("安全配置必须是 JSON 对象: {$path}");
        }

        $schema = $raw['schema'] ?? 1;
        if (!is_int($schema) && !(is_string($schema) && ctype_digit($schema))) {
            throw new \RuntimeException('security.json: schema 必须是整数');
        }
        if ((int) $schema !== 1) {
            throw new \RuntimeException("不支持的安全配置 schema: {$schema}");
        }

        $serverHeaderRaw = $raw['serverHeader'] ?? self::DEFAULTS['serverHeader'];
        if (!is_string($serverHeaderRaw)) {
            throw new \RuntimeException('security.json: serverHeader 必须是字符串');
        }
        $serverHeader = trim($serverHeaderRaw);
        if (strlen($serverHeader) > 64 || preg_match('/[\r\n"\\\\]/', $serverHeader)) {
            throw new \RuntimeException('security.json: serverHeader 仅允许最长 64 字节的安全字符');
        }

        $sessionNameRaw = $raw['sessionName'] ?? self::DEFAULTS['sessionName'];
        if (!is_string($sessionNameRaw)) {
            throw new \RuntimeException('security.json: sessionName 必须是字符串');
        }
        $sessionName = trim($sessionNameRaw);
        if (!preg_match('/^[A-Za-z][A-Za-z0-9_-]{0,63}$/', $sessionName)) {
            throw new \RuntimeException('security.json: sessionName 必须以字母开头，且只包含字母、数字、下划线和短横线');
        }

        return [
            'schema' => 1,
            'serverHeader' => $serverHeader,
            'sessionName' => $sessionName,
            'stripPhpHeaders' => $this->boolValue($raw, 'stripPhpHeaders', true),
            'stripFrameworkHeaders' => $this->boolValue($raw, 'stripFrameworkHeaders', true),
            'denyDirectPhp' => $this->boolValue($raw, 'denyDirectPhp', false),
            'denyProtectedArtifacts' => $this->boolValue($raw, 'denyProtectedArtifacts', true),
        ];
    }

    /**
     * Values consumed by installer/templates/Caddyfile.template.
     *
     * @return array<string,string>
     */
    public function templateValues(): array
    {
        $cfg = $this->config();
        $indent = "\t\t";
        $serverLine = $cfg['serverHeader'] === ''
            ? $indent . '-Server'
            : $indent . 'Server "' . $cfg['serverHeader'] . '"';

        $phpHeaders = $cfg['stripPhpHeaders']
            ? $indent . "-X-Powered-By\n"
                . $indent . "-X-Powered-By-PHP\n"
                . $indent . "-Via"
            : '';

        $frameworkHeaders = $cfg['stripFrameworkHeaders']
            ? $indent . "-X-Runtime\n"
                . $indent . "-X-Debug-Token\n"
                . $indent . "-X-Debug-Token-Link\n"
                . $indent . "-X-AspNet-Version\n"
                . $indent . "-X-AspNetMvc-Version\n"
                . $indent . "-X-Generator"
            : '';

        $directPhp = $cfg['denyDirectPhp']
            ? "\t@frampp_direct_php path *.php\n"
                . "\thandle @frampp_direct_php {\n"
                . "\t\trespond \"Not Found\" 404\n"
                . "\t}"
            : '';

        $protectedArtifacts = $cfg['denyProtectedArtifacts']
            ? "\t@frampp_protected_artifacts path *.fpoc *.far *.key\n"
                . "\thandle @frampp_protected_artifacts {\n"
                . "\t\trespond \"Not Found\" 404\n"
                . "\t}"
            : '';

        return [
            '{{SERVER_HEADER_LINE}}' => $serverLine,
            '{{PHP_HEADER_REMOVALS}}' => $phpHeaders,
            '{{FRAMEWORK_HEADER_REMOVALS}}' => $frameworkHeaders,
            '{{DIRECT_PHP_BLOCK}}' => $directPhp,
            '{{PROTECTED_ARTIFACT_BLOCK}}' => $protectedArtifacts,
            '{{SESSION_NAME}}' => $cfg['sessionName'],
        ];
    }

    /**
     * Apply runtime-managed PHP settings to an existing php.ini.
     * Linux normally renders the template; Windows and upgraded installations
     * can use this merge path without discarding extension-specific values.
     */
    public function applyPhpIni(string $path): void
    {
        if (!is_file($path)) {
            return;
        }

        $cfg = $this->config();
        $content = (string) file_get_contents($path);
        $content = (string) preg_replace(
            '/(?mi)^[ \t]*session\.name[ \t]*=[^\r\n]*(?:\r?\n|$)/',
            '',
            $content
        );
        $content = rtrim($content) . PHP_EOL
            . 'session.name = ' . $cfg['sessionName'] . PHP_EOL;
        file_put_contents($path, $content);
    }

    private function boolValue(array $raw, string $key, bool $default): bool
    {
        if (!array_key_exists($key, $raw)) {
            return $default;
        }
        $value = $raw[$key];
        if (is_bool($value)) {
            return $value;
        }
        if ($value === 0 || $value === 1) {
            return (bool) $value;
        }
        if (is_string($value)) {
            $normalized = strtolower(trim($value));
            if (in_array($normalized, ['1', 'true', 'yes', 'on'], true)) {
                return true;
            }
            if (in_array($normalized, ['0', 'false', 'no', 'off'], true)) {
                return false;
            }
        }
        throw new \RuntimeException("security.json: {$key} 必须是布尔值");
    }
}

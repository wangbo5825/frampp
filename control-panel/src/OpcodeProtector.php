<?php

declare(strict_types=1);

namespace Frampp\ControlPanel;

require_once __DIR__ . '/Config.php';

/**
 * Build, package and install Linux-only encrypted OPcache artifacts.
 *
 * The artifact payload is OPcache's native per-script bytecode cache. The
 * extension decrypts it only while OPcache loads the op_array and removes the
 * transient decrypted cache file immediately afterwards.
 */
final class OpcodeProtector
{
    private const FORMAT = 'FRAMPP-OPC';
    private const SCHEMA = 1;

    public function __construct(private readonly Config $config)
    {
    }

    public function status(string $app = 'default'): array
    {
        $appRoot = $this->appRoot($app);
        $artifactRoot = $this->artifactRoot($appRoot);
        $extension = function_exists('frampp_opcode_status') ? frampp_opcode_status() : [
            'supported' => false,
            'enabled' => false,
            'reason' => 'frampp_opcode extension is not loaded',
        ];
        $manifest = $this->readManifest($appRoot);
        return [
            'app' => $app,
            'appRoot' => $appRoot,
            'extension' => $extension,
            'artifactRoot' => $artifactRoot,
            'manifest' => $manifest,
        ];
    }

    public function build(string $app, array $relativePaths = []): array
    {
        $this->assertSupported();
        $appRoot = $this->appRoot($app);
        $artifactRoot = $this->artifactRoot($appRoot);
        $keyPath = $appRoot . '/var/opcode/opcode.key';
        $buildCache = $appRoot . '/var/opcode/.build-cache';
        $this->ensureDirectory(dirname($keyPath), 0700);
        $this->ensureDirectory($artifactRoot, 0700);

        if (!is_file($keyPath)) {
            $this->writeFile($keyPath, bin2hex(random_bytes(32)) . PHP_EOL, 0600);
        } else {
            @chmod($keyPath, 0600);
        }

        $this->removeTree($buildCache);
        $this->ensureDirectory($buildCache, 0700);

        $files = $this->phpFiles($appRoot, $relativePaths);
        if ($files === []) {
            throw new \RuntimeException('没有找到可编译的 PHP 文件');
        }

        $entries = [];
        $skipped = [];
        try {
            foreach ($files as $source) {
                $relative = substr($source, strlen($appRoot) + 1);
                $artifact = $artifactRoot . '/' . $relative . '.fpoc';
                try {
                    $metadata = $this->compileAndSeal($source, $artifact, $keyPath, $buildCache);
                } catch (\Throwable $e) {
                    $skipped[] = [
                        'logicalPath' => str_replace('\\', '/', $relative),
                        'reason' => $e->getMessage(),
                    ];
                    continue;
                }
                $entries[] = [
                    'logicalPath' => str_replace('\\', '/', $relative),
                    'artifact' => str_replace('\\', '/', substr($artifact, strlen($appRoot) + 1)),
                    'sourceMtime' => $metadata['source_mtime'],
                    'sourceSize' => $metadata['source_size'],
                    'sourceSha256' => $metadata['source_sha256'],
                    'artifactSize' => filesize($artifact),
                ];
            }
        } finally {
            $this->removeTree($buildCache);
        }
        if ($entries === []) {
            $reason = $skipped[0]['reason'] ?? '请检查 OPcache 编译日志';
            throw new \RuntimeException('所有 PHP 文件均无法生成 opcode: ' . $reason);
        }

        $manifest = [
            'schema' => self::SCHEMA,
            'format' => self::FORMAT,
            'framppVersion' => $this->productVersion(),
            'phpVersion' => PHP_VERSION,
            'architecture' => frampp_opcode_status()['architecture'],
            'buildId' => $this->buildId($files[0]),
            'generatedAt' => date(DATE_ATOM),
            'app' => $app,
            'appRoot' => $appRoot,
            'entries' => $entries,
            'skipped' => $skipped,
        ];
        $this->writeJson($appRoot . '/var/opcode/manifest.json', $manifest, 0600);
        return $manifest;
    }

    public function pack(string $app, string $output): array
    {
        $appRoot = $this->appRoot($app);
        $manifest = $this->readManifest($appRoot);
        if ($manifest === null) {
            throw new \RuntimeException('尚未构建 opcode，请先运行 frampp protect build');
        }
        if (!class_exists(\ZipArchive::class)) {
            throw new \RuntimeException('打包 .far 需要 PHP zip 扩展');
        }

        $output = $this->absoluteOutputPath($output);
        $this->ensureDirectory(dirname($output), 0755);
        $zip = new \ZipArchive();
        if ($zip->open($output, \ZipArchive::CREATE | \ZipArchive::OVERWRITE) !== true) {
            throw new \RuntimeException("无法创建 .far: {$output}");
        }

        try {
            $zip->addFromString(
                'manifest.json',
                json_encode($manifest, JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . PHP_EOL
            );
            $zip->setCompressionName('manifest.json', \ZipArchive::CM_DEFLATE);
            $keyPath = $appRoot . '/var/opcode/opcode.key';
            $zip->addFile($keyPath, 'keys/opcode.key');
            $zip->setCompressionName('keys/opcode.key', \ZipArchive::CM_STORE);

            foreach ($manifest['entries'] as $entry) {
                $logical = (string) $entry['logicalPath'];
                $artifact = $appRoot . '/' . $entry['artifact'];
                $zip->addFile($artifact, (string) $entry['artifact']);
                $zip->setCompressionName((string) $entry['artifact'], \ZipArchive::CM_STORE);
                $zip->addFromString('stubs/' . $logical, $this->stub());
                $zip->setCompressionName('stubs/' . $logical, \ZipArchive::CM_DEFLATE);
                if (method_exists($zip, 'setMtimeName')) {
                    $zip->setMtimeName('stubs/' . $logical, (int) $entry['sourceMtime']);
                }
            }
        } finally {
            $zip->close();
        }

        return ['output' => $output, 'files' => count($manifest['entries'])];
    }

    public function install(string $far, string $app, bool $withStubs = false, bool $forceStubs = false): array
    {
        if (!class_exists(\ZipArchive::class)) {
            throw new \RuntimeException('安装 .far 需要 PHP zip 扩展');
        }
        $appRoot = $this->appRoot($app);
        $zip = new \ZipArchive();
        if ($zip->open($far, \ZipArchive::RDONLY) !== true) {
            throw new \RuntimeException("无法打开 .far: {$far}");
        }

        try {
            $manifestRaw = $zip->getFromName('manifest.json');
            if ($manifestRaw === false) {
                throw new \RuntimeException('.far 缺少 manifest.json');
            }
            $manifest = json_decode($manifestRaw, true, 512, JSON_THROW_ON_ERROR);
            $this->assertManifestCompatible($manifest, $appRoot);

            if ($withStubs && !$forceStubs) {
                foreach ($manifest['entries'] as $entry) {
                    $target = $appRoot . '/' . $entry['logicalPath'];
                    if (is_file($target) && !str_contains((string) file_get_contents($target, false, null, 0, 128), 'FRAMPP-OPC-STUB')) {
                        throw new \RuntimeException("源码文件已存在，拒绝覆盖: {$target}（确认后使用 --force-stubs）");
                    }
                }
            }

            $this->ensureDirectory($appRoot . '/var/opcode', 0700);
            $this->extractEntry($zip, 'keys/opcode.key', $appRoot . '/var/opcode/opcode.key', 0600);
            foreach ($manifest['entries'] as $entry) {
                $this->extractEntry(
                    $zip,
                    (string) $entry['artifact'],
                    $appRoot . '/' . $entry['artifact'],
                    0600
                );
                if ($withStubs) {
                    $target = $appRoot . '/' . $entry['logicalPath'];
                    $this->writeFile($target, $this->stub(), 0644);
                    @touch($target, (int) $entry['sourceMtime']);
                }
            }
            $this->writeJson($appRoot . '/var/opcode/manifest.json', $manifest, 0600);
        } finally {
            $zip->close();
        }

        return [
            'app' => $app,
            'files' => count($manifest['entries']),
            'stubs' => $withStubs,
        ];
    }

    public function verify(string $app): array
    {
        $appRoot = $this->appRoot($app);
        $manifest = $this->readManifest($appRoot);
        if ($manifest === null) {
            throw new \RuntimeException('缺少 opcode manifest');
        }
        if (($manifest['framppVersion'] ?? null) !== $this->productVersion()) {
            throw new \RuntimeException('opcode 与当前 FRAMPP 版本不匹配');
        }
        if (($manifest['phpVersion'] ?? null) !== PHP_VERSION) {
            throw new \RuntimeException('opcode 与当前 PHP 版本不匹配');
        }
        $status = function_exists('frampp_opcode_status') ? frampp_opcode_status() : [];
        if (($manifest['architecture'] ?? null) !== ($status['architecture'] ?? null)) {
            throw new \RuntimeException('opcode 与当前架构不匹配');
        }

        $missing = [];
        foreach ($manifest['entries'] as $entry) {
            $artifact = $appRoot . '/' . $entry['artifact'];
            if (!is_file($artifact)) {
                $missing[] = $entry['artifact'];
                continue;
            }
            if (
                !function_exists('frampp_opcode_verify') ||
                !is_array(frampp_opcode_verify(
                    $artifact,
                    $appRoot . '/' . $entry['logicalPath'],
                    $appRoot . '/var/opcode/opcode.key'
                ))
            ) {
                $missing[] = $entry['artifact'] . ' (invalid)';
            }
        }
        if ($missing !== []) {
            throw new \RuntimeException('缺少 opcode 文件: ' . implode(', ', $missing));
        }
        return ['ok' => true, 'files' => count($manifest['entries']), 'manifest' => $manifest];
    }

    private function assertSupported(): void
    {
        if (!function_exists('frampp_opcode_status')) {
            throw new \RuntimeException('当前 PHP 未加载 frampp_opcode 扩展；opcode 防护仅支持 Linux 0.9.0 构建');
        }
        $status = frampp_opcode_status();
        if (empty($status['supported']) || empty($status['enabled'])) {
            throw new \RuntimeException('当前构建未启用 frampp_opcode 扩展');
        }
        if (trim((string) ini_get('opcache.file_cache')) === '') {
            throw new \RuntimeException('opcache.file_cache 未配置，无法生成 opcode 产物');
        }
    }

    private function compileAndSeal(string $source, string $artifact, string $keyPath, string $cache): array
    {
        $helper = __DIR__ . '/opcode_build_one.php';
        $command = [
            PHP_BINARY,
            '-d', 'opcache.enable_cli=1',
            '-d', 'opcache.file_cache=' . $cache,
            '-d', 'opcache.file_cache_only=1',
            '-d', 'opcache.file_cache_read_only=0',
            '-d', 'opcache.file_update_protection=0',
            '-d', 'opcache.validate_timestamps=1',
            '-d', 'frampp_opcode.enable=0',
            '-d', 'frampp_opcode.cache_dir=' . $cache,
            $helper,
            $source,
            $artifact,
            $keyPath,
        ];
        $descriptors = [
            0 => ['file', '/dev/null', 'r'],
            1 => ['pipe', 'w'],
            2 => ['pipe', 'w'],
        ];
        $process = proc_open($command, $descriptors, $pipes, $this->config->root);
        if (!is_resource($process)) {
            throw new \RuntimeException("无法启动 opcode 编译进程: {$source}");
        }
        $stdout = stream_get_contents($pipes[1]);
        $stderr = stream_get_contents($pipes[2]);
        fclose($pipes[1]);
        fclose($pipes[2]);
        $exit = proc_close($process);
        if ($exit !== 0) {
            throw new \RuntimeException("opcode 编译失败: {$source}: " . trim((string) $stderr));
        }
        $metadata = json_decode((string) $stdout, true, 512, JSON_THROW_ON_ERROR);
        if (!is_array($metadata)) {
            throw new \RuntimeException("opcode 编译输出无效: {$source}");
        }
        return $metadata;
    }

    private function phpFiles(string $appRoot, array $relativePaths): array
    {
        if ($relativePaths === []) {
            foreach (['htdocs', 'src', 'vendor', 'bin'] as $candidate) {
                if (is_dir($appRoot . '/' . $candidate)) {
                    $relativePaths[] = $candidate;
                }
            }
        }
        $files = [];
        foreach ($relativePaths as $relative) {
            $path = $appRoot . '/' . ltrim(str_replace('\\', '/', $relative), '/');
            if (is_file($path) && str_ends_with(strtolower($path), '.php')) {
                $files[] = realpath($path) ?: $path;
                continue;
            }
            if (!is_dir($path)) {
                continue;
            }
            $iterator = new \RecursiveIteratorIterator(
                new \RecursiveDirectoryIterator($path, \FilesystemIterator::SKIP_DOTS)
            );
            foreach ($iterator as $file) {
                if (!$file->isFile() || strtolower($file->getExtension()) !== 'php') {
                    continue;
                }
                $absolute = $file->getPathname();
                if (str_contains(str_replace('\\', '/', $absolute), '/var/opcode/')) {
                    continue;
                }
                $files[] = $absolute;
            }
        }
        $files = array_values(array_unique($files));
        sort($files, SORT_STRING);
        return $files;
    }

    private function buildId(string $source): string
    {
        if (!function_exists('frampp_opcode_build_id')) {
            throw new \RuntimeException('frampp_opcode_build_id 不可用');
        }
        $buildId = frampp_opcode_build_id($source);
        if (!is_string($buildId) || $buildId === '') {
            throw new \RuntimeException('无法计算 opcode build ID');
        }
        return $buildId;
    }

    private function assertManifestCompatible(array $manifest, string $appRoot): void
    {
        if (($manifest['schema'] ?? null) !== self::SCHEMA || ($manifest['format'] ?? null) !== self::FORMAT) {
            throw new \RuntimeException('.far manifest 格式不受支持');
        }
        if (($manifest['framppVersion'] ?? null) !== $this->productVersion()) {
            throw new \RuntimeException('.far 与当前 FRAMPP 版本不匹配');
        }
        if (($manifest['phpVersion'] ?? null) !== PHP_VERSION) {
            throw new \RuntimeException('.far 与当前 PHP 版本不匹配');
        }
        $status = function_exists('frampp_opcode_status') ? frampp_opcode_status() : [];
        if (($manifest['architecture'] ?? null) !== ($status['architecture'] ?? null)) {
            throw new \RuntimeException('.far 与当前架构不匹配');
        }
        if (($manifest['appRoot'] ?? null) !== $appRoot) {
            throw new \RuntimeException(
                '.far 绑定了不同的应用绝对路径: ' . (string) ($manifest['appRoot'] ?? '?')
            );
        }
        $first = $manifest['entries'][0]['logicalPath'] ?? null;
        if (!is_string($first)) {
            throw new \RuntimeException('opcode manifest 没有文件条目');
        }
        if ($this->buildId($appRoot . '/' . $first) !== ($manifest['buildId'] ?? null)) {
            throw new \RuntimeException('.far build ID 与当前运行时不匹配');
        }
    }

    private function extractEntry(\ZipArchive $zip, string $entry, string $target, int $mode): void
    {
        $data = $zip->getFromName($entry);
        if ($data === false) {
            throw new \RuntimeException(".far 缺少条目: {$entry}");
        }
        $this->writeFile($target, $data, $mode);
    }

    private function readManifest(string $appRoot): ?array
    {
        $path = $appRoot . '/var/opcode/manifest.json';
        if (!is_file($path)) {
            return null;
        }
        $manifest = json_decode((string) file_get_contents($path), true, 512, JSON_THROW_ON_ERROR);
        return is_array($manifest) ? $manifest : null;
    }

    private function productVersion(): string
    {
        $path = $this->config->root . '/etc/VERSION';
        if (!is_file($path)) {
            $path = $this->config->root . '/VERSION';
        }
        if (!is_file($path)) {
            throw new \RuntimeException('缺少 FRAMPP VERSION');
        }
        return trim((string) file_get_contents($path));
    }

    private function appRoot(string $app): string
    {
        if (!preg_match('/^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$/', $app)) {
            throw new \InvalidArgumentException('应用名称无效');
        }
        $root = $this->config->root . '/apps/' . $app;
        if (!is_dir($root)) {
            throw new \RuntimeException("应用目录不存在: {$root}");
        }
        return str_replace('\\', '/', realpath($root) ?: $root);
    }

    private function artifactRoot(string $appRoot): string
    {
        $relative = trim((string) ini_get('frampp_opcode.artifact_dir'));
        if ($relative === '') {
            $relative = 'var/opcode/artifacts';
        }
        $relative = trim(str_replace('\\', '/', $relative), '/');
        if ($relative === '' || str_starts_with($relative, '/') || in_array('..', explode('/', $relative), true)) {
            throw new \RuntimeException('frampp_opcode.artifact_dir 必须是应用内的安全相对路径');
        }
        return $appRoot . '/' . $relative;
    }

    private function absoluteOutputPath(string $path): string
    {
        $path = str_replace('\\', '/', trim($path));
        if ($path === '') {
            throw new \InvalidArgumentException('输出路径不能为空');
        }
        if (!str_starts_with($path, '/') && !preg_match('/^[A-Za-z]:\//', $path)) {
            $path = str_replace('\\', '/', getcwd() ?: $this->config->root) . '/' . $path;
        }
        return $path;
    }

    private function writeJson(string $path, array $data, int $mode): void
    {
        $this->writeFile(
            $path,
            json_encode($data, JSON_PRETTY_PRINT | JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES) . PHP_EOL,
            $mode
        );
    }

    private function writeFile(string $path, string $data, int $mode): void
    {
        $this->ensureDirectory(dirname($path), 0700);
        $tmp = $path . '.tmp.' . getmypid();
        if (file_put_contents($tmp, $data, LOCK_EX) === false || !rename($tmp, $path)) {
            @unlink($tmp);
            throw new \RuntimeException("无法写入文件: {$path}");
        }
        @chmod($path, $mode);
    }

    private function ensureDirectory(string $path, int $mode): void
    {
        if (is_dir($path)) {
            return;
        }
        if (!mkdir($path, $mode, true) && !is_dir($path)) {
            throw new \RuntimeException("无法创建目录: {$path}");
        }
        @chmod($path, $mode);
    }

    private function removeTree(string $path): void
    {
        if (!is_dir($path)) {
            return;
        }
        $iterator = new \RecursiveIteratorIterator(
            new \RecursiveDirectoryIterator($path, \FilesystemIterator::SKIP_DOTS),
            \RecursiveIteratorIterator::CHILD_FIRST
        );
        foreach ($iterator as $file) {
            if ($file->isDir()) {
                @rmdir($file->getPathname());
            } else {
                @unlink($file->getPathname());
            }
        }
        @rmdir($path);
    }

    private function stub(): string
    {
        return "<?php /* FRAMPP-OPC-STUB */ throw new RuntimeException('FRAMPP protected opcode failed to load');\n";
    }
}

<?php

declare(strict_types=1);

namespace Frampp\ControlPanel;

/**
 * Manage the single Linux capability needed to bind ports 80/443 without
 * running FrankenPHP as root.
 */
final class CapabilityManager
{
    private const CAPABILITY = 'cap_net_bind_service';

    public function __construct(private readonly Config $config)
    {
    }

    public function status(): array
    {
        if (PHP_OS_FAMILY === 'Windows') {
            return ['supported' => false, 'enabled' => false, 'binary' => null, 'capabilities' => ''];
        }

        $binary = $this->binary();
        $getcap = $this->findTool('getcap');
        $setcap = $this->findTool('setcap');
        $capabilities = '';
        if ($getcap !== null && is_file($binary)) {
            exec(escapeshellarg($getcap) . ' ' . escapeshellarg($binary) . ' 2>/dev/null', $out, $exit);
            $capabilities = $exit === 0 ? trim(implode("\n", $out)) : '';
        }

        return [
            'supported' => $getcap !== null && $setcap !== null,
            'enabled' => str_contains($capabilities, self::CAPABILITY),
            'binary' => $binary,
            'capabilities' => $capabilities,
            'getcap' => $getcap,
            'setcap' => $setcap,
        ];
    }

    public function install(): array
    {
        $this->assertSupported();
        $this->runSetcap('+' . 'ep');
        return $this->status();
    }

    public function remove(): array
    {
        $this->assertSupported();
        $this->runSetcap('-r');
        return $this->status();
    }

    private function assertSupported(): void
    {
        $status = $this->status();
        if (empty($status['supported'])) {
            throw new \RuntimeException('当前系统缺少 getcap/setcap，或该平台不支持 Linux capabilities');
        }
    }

    private function runSetcap(string $mode): void
    {
        $setcap = $this->findTool('setcap');
        $binary = $this->binary();
        if ($setcap === null || !is_file($binary)) {
            throw new \RuntimeException("setcap 或 FrankenPHP 可执行文件不存在: {$binary}");
        }
        $operation = $mode === '-r' ? '-r' : self::CAPABILITY . '=' . $mode;
        $command = escapeshellarg($setcap) . ' ' . $operation . ' ' . escapeshellarg($binary);
        if ($this->effectiveUid() !== 0) {
            $command = 'sudo ' . $command;
        }
        passthru($command, $exit);
        if ($exit !== 0) {
            throw new \RuntimeException("设置文件能力失败 / setcap failed: exit {$exit}");
        }
    }

    private function binary(): string
    {
        return $this->config->module('frankenphp') . DIRECTORY_SEPARATOR . 'frankenphp';
    }

    private function findTool(string $name): ?string
    {
        exec('command -v ' . escapeshellarg($name) . ' 2>/dev/null', $out, $exit);
        $path = trim(implode('', $out));
        return $exit === 0 && $path !== '' ? $path : null;
    }

    private function effectiveUid(): int
    {
        if (function_exists('posix_geteuid')) {
            return posix_geteuid();
        }
        exec('id -u 2>/dev/null', $out, $exit);
        return $exit === 0 ? (int) trim(implode('', $out)) : 1;
    }
}

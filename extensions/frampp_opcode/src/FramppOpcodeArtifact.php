<?php

declare(strict_types=1);

namespace FramppOpcode;

use StaticPHP\Attribute\Artifact\AfterSourceExtract;
use StaticPHP\Util\FileSystem;

final class FramppOpcodeArtifact
{
    #[AfterSourceExtract('php-src')]
    public function copyIntoPhpSource(string $target_path): void
    {
        $source = dirname(__DIR__);
        $destination = $target_path . '/ext/frampp_opcode';
        FileSystem::createDir($destination);

        foreach (['config.m4', 'frampp_opcode.c', 'php_frampp_opcode.h'] as $file) {
            FileSystem::copy("{$source}/{$file}", "{$destination}/{$file}");
        }
    }
}

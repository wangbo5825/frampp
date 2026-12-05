<?php

declare(strict_types=1);

if ($argc !== 4) {
    fwrite(STDERR, "usage: opcode_build_one.php <source> <artifact> <key>\n");
    exit(2);
}

[, $source, $artifact, $key] = $argv;

if (!function_exists('opcache_compile_file')) {
    fwrite(STDERR, "opcache_compile_file is unavailable\n");
    exit(3);
}
if (!function_exists('frampp_opcode_bin_path') || !function_exists('frampp_opcode_seal')) {
    fwrite(STDERR, "frampp_opcode extension is unavailable\n");
    exit(4);
}

$bin = frampp_opcode_bin_path($source);
if (is_string($bin) && is_file($bin)) {
    @unlink($bin);
}

if (!opcache_compile_file($source)) {
    fwrite(STDERR, "opcache_compile_file failed: {$source}\n");
    exit(5);
}

$bin = frampp_opcode_bin_path($source);
if (!is_string($bin) || !is_file($bin)) {
    fwrite(STDERR, "OPcache bytecode cache was not generated: {$source}\n");
    exit(6);
}

$metadata = frampp_opcode_seal($bin, $artifact, $source, $key);
if (!is_array($metadata)) {
    fwrite(STDERR, "frampp_opcode_seal failed: {$source}\n");
    exit(7);
}

echo json_encode($metadata, JSON_UNESCAPED_SLASHES | JSON_UNESCAPED_UNICODE), PHP_EOL;

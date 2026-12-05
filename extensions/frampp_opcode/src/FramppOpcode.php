<?php

declare(strict_types=1);

namespace FramppOpcode;

use StaticPHP\Attribute\Package\CustomPhpConfigureArg;
use StaticPHP\Attribute\Package\Extension;
use StaticPHP\Package\PhpExtensionPackage;

#[Extension('frampp_opcode')]
final class FramppOpcode extends PhpExtensionPackage
{
    #[CustomPhpConfigureArg('Linux')]
    public function getConfigureArg(): string
    {
        return '--enable-frampp_opcode';
    }
}

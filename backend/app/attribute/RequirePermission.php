<?php

namespace app\attribute;

use Attribute;

/**
 * 权限检查装饰器
 * 使用方式：
 * #[RequirePermission('user:view')]
 * public function list() {}
 */
#[Attribute(Attribute::TARGET_METHOD)]
class RequirePermission
{
    public function __construct(public string $permission)
    {
    }
}

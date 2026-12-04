<?php

namespace app\model;

use think\Model;

class AdminLog extends Model
{
    protected $table = 'admin_logs';
    protected $pk = 'id';

    protected $type = [
        'created_at' => 'datetime',
    ];
}

<?php

namespace app\model;

use think\Model;

class CallRecord extends Model
{
    protected $table = 'call_records';
    protected $pk = 'id';

    protected $type = [
        'start_time' => 'datetime',
        'end_time' => 'datetime',
        'created_at' => 'datetime',
        'updated_at' => 'datetime',
    ];
}

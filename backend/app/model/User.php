<?php

namespace app\model;

use think\Model;

class User extends Model
{
    protected $table = 'users';
    protected $pk = 'id';

    protected $autoWriteTimestamp = 'datetime';
    protected $createTime = 'created_at';
    protected $updateTime = 'updated_at';

    protected $hidden = ['password'];

    protected $type = [
        'created_at' => 'datetime',
        'updated_at' => 'datetime',
    ];
}

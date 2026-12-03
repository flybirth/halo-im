<?php

namespace app\model;

use think\Model;

class AdminRole extends Model
{
    protected $table = 'admin_roles';
    protected $pk = 'id';
    public $timestamps = true;
}

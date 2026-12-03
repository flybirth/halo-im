<?php

namespace app\model;

use think\Model;

class RoleMenu extends Model
{
    protected $table = 'role_menus';
    protected $pk = 'id';
    public $timestamps = true;
}

<?php

namespace app\model;

use think\Model;

class Menu extends Model
{
    protected $table = 'menus';
    protected $pk = 'id';
    public $timestamps = true;

    public function permissions()
    {
        return $this->hasMany(Permission::class, 'menu_id', 'id');
    }
}

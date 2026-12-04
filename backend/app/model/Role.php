<?php

namespace app\model;

use think\Model;

class Role extends Model
{
    protected $table = 'roles';
    protected $pk = 'id';
    public $timestamps = true;

    public function menus()
    {
        return $this->belongsToMany(Menu::class, 'role_menus', 'role_id', 'menu_id');
    }
}

<?php

namespace app\model;

use think\Model;

class Permission extends Model
{
    protected $table = 'permissions';
    protected $pk = 'id';
    public $timestamps = true;

    public function menu()
    {
        return $this->belongsTo(Menu::class, 'menu_id', 'id');
    }
}

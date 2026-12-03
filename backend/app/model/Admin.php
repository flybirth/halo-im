<?php

namespace app\model;

use think\Model;

class Admin extends Model
{
    protected $table = 'admins';
    protected $pk = 'id';

    protected $hidden = ['password', 'token_version'];

    protected $type = [
        'created_at' => 'datetime',
        'updated_at' => 'datetime',
        'last_login_at' => 'datetime',
    ];

    public function roles()
    {
        return $this->belongsToMany(Role::class, 'admin_roles', 'admin_id', 'role_id');
    }
}


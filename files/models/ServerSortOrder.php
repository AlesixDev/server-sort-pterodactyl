<?php

namespace Pterodactyl\Models;

use Illuminate\Database\Eloquent\Model;

class ServerSortOrder extends Model
{
    protected $table = 'server_sort_orders';

    protected $fillable = [
        'user_id',
        'server_id',
        'sort_order',
    ];

    protected $casts = [
        'user_id'    => 'integer',
        'server_id'  => 'integer',
        'sort_order' => 'integer',
    ];
}

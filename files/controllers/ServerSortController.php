<?php

namespace Pterodactyl\Http\Controllers\Api\Client;

use Illuminate\Http\Request;
use Illuminate\Http\JsonResponse;
use Pterodactyl\Models\ServerSortOrder;

class ServerSortController extends ClientApiController
{
    public function update(Request $request): JsonResponse
    {
        $validated = $request->validate([
            'server_ids'   => 'required|array',
            'server_ids.*' => 'string',
        ]);

        $user = $request->user();

        $servers = $user->accessibleServers()
            ->whereIn('uuid', $validated['server_ids'])
            ->pluck('id', 'uuid')
            ->all();

        foreach ($validated['server_ids'] as $index => $serverUuid) {
            if (!isset($servers[$serverUuid])) {
                continue;
            }

            ServerSortOrder::updateOrCreate(
                [
                    'user_id'   => $user->id,
                    'server_id' => $servers[$serverUuid],
                ],
                [
                    'sort_order' => $index,
                ]
            );
        }

        return new JsonResponse(['success' => true]);
    }
}

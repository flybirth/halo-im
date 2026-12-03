<?php

namespace app\controller;

use app\service\I18nService;
use think\Request;
use think\facade\Db;
use think\facade\Log;

class FavoriteController
{
    public function add(Request $request)
    {
        try {
            $userId = $request->uid;
            $sourceMessageId = trim((string)$request->post('source_message_id', ''));
            $conversationId = trim((string)$request->post('source_conversation_id', ''));
            $conversationType = (int)$request->post('source_conversation_type', 1);
            $contentType = (int)$request->post('content_type', 0);
            $messageSnapshot = $request->post('message_snapshot', null);

            if (!$sourceMessageId || !$conversationId || !$contentType || $messageSnapshot === null) {
                return I18nService::fail($request, 1001, 'common.missing_params');
            }

            $snapshotText = $this->encodeSnapshot($messageSnapshot);
            if (!$snapshotText) {
                return I18nService::fail($request, 1002, 'favorite.invalid_snapshot');
            }

            $now = date('Y-m-d H:i:s');
            $data = [
                'user_id' => $userId,
                'source_message_id' => $sourceMessageId,
                'source_conversation_id' => $conversationId,
                'source_conversation_type' => $conversationType,
                'source_conversation_name' => (string)$request->post('source_conversation_name', ''),
                'sender_id' => (string)$request->post('sender_id', ''),
                'sender_name' => (string)$request->post('sender_name', ''),
                'sender_face_url' => (string)$request->post('sender_face_url', ''),
                'content_type' => $contentType,
                'content_summary' => mb_substr((string)$request->post('content_summary', ''), 0, 500),
                'message_snapshot' => $snapshotText,
                'deleted_at' => null,
                'updated_at' => $now,
            ];

            $exists = Db::table('message_favorites')
                ->where('user_id', $userId)
                ->where('source_message_id', $sourceMessageId)
                ->find();

            if ($exists) {
                Db::table('message_favorites')->where('id', $exists['id'])->update($data);
                $favoriteId = $exists['id'];
            } else {
                $data['created_at'] = $now;
                $favoriteId = Db::table('message_favorites')->insertGetId($data);
            }

            $favorite = Db::table('message_favorites')->where('id', $favoriteId)->find();
            return I18nService::ok($request, $this->formatFavorite($favorite), 'favorite.saved');
        } catch (\Exception $e) {
            Log::error('Add favorite error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function list(Request $request)
    {
        try {
            $userId = $request->uid;
            $page = max(1, (int)$request->get('page', 1));
            $pageSize = min(100, max(1, (int)$request->get('page_size', 20)));
            $keyword = trim((string)$request->get('keyword', ''));

            $query = Db::table('message_favorites')
                ->where('user_id', $userId)
                ->whereNull('deleted_at');

            if ($keyword !== '') {
                $query->where(function ($q) use ($keyword) {
                    $q->whereLike('content_summary', "%{$keyword}%")
                        ->whereOr('source_conversation_name', 'like', "%{$keyword}%")
                        ->whereOr('sender_name', 'like', "%{$keyword}%");
                });
            }

            $total = (clone $query)->count();
            $records = $query
                ->order('id', 'desc')
                ->page($page, $pageSize)
                ->select()
                ->toArray();

            return I18nService::ok($request, [
                'total' => $total,
                'page' => $page,
                'page_size' => $pageSize,
                'records' => array_map([$this, 'formatFavorite'], $records),
            ]);
        } catch (\Exception $e) {
            Log::error('List favorites error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function delete(Request $request)
    {
        try {
            $userId = $request->uid;
            $id = (int)$request->post('id', 0);

            if (!$id) {
                return I18nService::fail($request, 1001, 'common.missing_id');
            }

            $affected = Db::table('message_favorites')
                ->where('id', $id)
                ->where('user_id', $userId)
                ->whereNull('deleted_at')
                ->update([
                    'deleted_at' => date('Y-m-d H:i:s'),
                    'updated_at' => date('Y-m-d H:i:s'),
                ]);

            if (!$affected) {
                return I18nService::fail($request, 1004, 'favorite.not_found');
            }

            return I18nService::ok($request, null, 'favorite.deleted');
        } catch (\Exception $e) {
            Log::error('Delete favorite error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    private function encodeSnapshot($snapshot): string
    {
        if (is_string($snapshot)) {
            $decoded = json_decode($snapshot, true);
            if (json_last_error() !== JSON_ERROR_NONE || !is_array($decoded)) {
                return '';
            }
            return json_encode($decoded, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
        }

        if (!is_array($snapshot)) {
            return '';
        }

        return json_encode($snapshot, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    }

    private function formatFavorite(array $favorite): array
    {
        $favorite['message_snapshot'] = json_decode($favorite['message_snapshot'] ?? '{}', true) ?: [];
        $favorite['id'] = (int)$favorite['id'];
        $favorite['user_id'] = (int)$favorite['user_id'];
        $favorite['source_conversation_type'] = (int)$favorite['source_conversation_type'];
        $favorite['content_type'] = (int)$favorite['content_type'];
        return $favorite;
    }
}

<?php

namespace app\util;

use Agence104\LiveKit\AccessToken;
use Agence104\LiveKit\AccessTokenOptions;
use Agence104\LiveKit\VideoGrant;
use Agence104\LiveKit\RoomServiceClient;
use Agence104\LiveKit\RoomCreateOptions;

/**
 * LiveKit 工具类
 * 使用 agencia104/livekit-server-sdk 进行房间管理
 */
class LiveKitUtil
{
    private $key;
    private $secret;
    private $server;    // 服务端 API 地址 (http://livekit:7880)
    private $url;       // 客户端连接的 URL (ws://localhost:7880)
    private $roomClient; // RoomServiceClient 实例

    public function __construct(array $node = [])
    {
        $this->key = $node['key'] ?? config('livekit.key');
        $this->secret = $node['secret'] ?? config('livekit.secret');
        // Docker 环境使用内部地址，本地开发使用外部地址
        $this->server = $node['api_url'] ?? (getenv('LIVEKIT_SERVER') ?: 'http://livekit-server:7880');
        $this->url = $node['client_url'] ?? ($node['client_path'] ?? (getenv('LIVEKIT_URL') ?: 'wss://localhost/livekit'));

        // 初始化 RoomServiceClient（用于房间管理 API）
        $this->roomClient = new RoomServiceClient($this->server, $this->key, $this->secret);
    }

    /**
     * 获取客户端连接的 WebSocket URL
     */
    public function getServerURL(): string
    {
        return $this->url;
    }

    /**
     * 生成 API 认证用的 JWT (用于直接 HTTP 请求)
     */
    private function getApiToken(): string
    {
        $videoGrant = new VideoGrant();
        $videoGrant->setRoomAdmin(); // 管理员权限

        $token = new AccessToken($this->key, $this->secret);
        return $token->init(new AccessTokenOptions())->setGrant($videoGrant)->toJwt();
    }

    /**
     * 创建 LiveKit 房间
     * @param string $roomName        房间名
     * @param int    $maxParticipants 最大参与人数
     * @param string $metadata        元数据（JSON 字符串）
     */
    public function createRoom(string $roomName, int $maxParticipants = 4, string $metadata = ''): array
    {
        try {
            $options = new RoomCreateOptions();
            $options->setName($roomName);
            $options->setMaxParticipants($maxParticipants);
            if (!empty($metadata)) {
                $options->setMetadata($metadata);
            }

            $room = $this->roomClient->createRoom($options);
            return ['errCode' => 0, 'data' => ['name' => $room->getName()]];
        } catch (\Exception $e) {
            return ['errCode' => 1, 'errMsg' => $e->getMessage()];
        }
    }

    /**
     * 删除 LiveKit 房间
     * @param string $roomName 房间名
     */
    public function deleteRoom(string $roomName): array
    {
        try {
            $this->roomClient->deleteRoom($roomName);
            return ['errCode' => 0, 'data' => []];
        } catch (\Exception $e) {
            return ['errCode' => 1, 'errMsg' => $e->getMessage()];
        }
    }

    /**
     * 获取 LiveKit Token
     * @param string $roomName    房间名
     * @param string $identity    用户身份（userID）
     * @param string $name        用户昵称（可选）
     * @param bool   $isAdmin     是否管理员权限（可删除房间）
     */
    public function getToken(string $roomName, string $identity, string $name = '', bool $isAdmin = false): string
    {
        $videoGrant = new VideoGrant();
        $videoGrant->setRoomName($roomName);
        $videoGrant->setRoomJoin();

        if ($isAdmin) {
            $videoGrant->setRoomAdmin();
        }

        $options = new AccessTokenOptions();
        $options->setIdentity($identity);
        if (!empty($name)) {
            $options->setName($name);
        }
        // Token 有效期 4 小时
        $options->setTtl(4 * 60 * 60);

        $token = new AccessToken($this->key, $this->secret);
        return $token->init($options)->setGrant($videoGrant)->toJwt();
    }

    /**
     * 获取管理员 Token（用于房间管理操作）
     * @param string $identity 管理员身份
     */
    public function getAdminToken(string $identity = 'admin'): string
    {
        $videoGrant = new VideoGrant();
        $videoGrant->setRoomAdmin();

        $options = new AccessTokenOptions();
        $options->setIdentity($identity);

        $token = new AccessToken($this->key, $this->secret);
        return $token->init($options)->setGrant($videoGrant)->toJwt();
    }

    /**
     * 获取房间参与者列表
     * @param string $roomName 房间名
     */
    public function listParticipants(string $roomName): array
    {
        try {
            $participants = $this->roomClient->listParticipants($roomName);
            $result = [];
            foreach ($participants->getParticipants() as $p) {
                $result[] = [
                    'identity' => $p->getIdentity(),
                    'name' => $p->getName(),
                    'state' => $p->getState(),
                ];
            }
            return ['errCode' => 0, 'data' => ['participants' => $result]];
        } catch (\Exception $e) {
            // 房间不存在返回空列表
            return ['errCode' => 0, 'data' => ['participants' => []]];
        }
    }

    /**
     * 从房间移除参与者
     * @param string $roomName  房间名
     * @param string $identity  用户身份
     */
    public function removeParticipant(string $roomName, string $identity): array
    {
        try {
            $this->roomClient->removeParticipant($roomName, $identity);
            return ['errCode' => 0, 'data' => []];
        } catch (\Exception $e) {
            return ['errCode' => 1, 'errMsg' => $e->getMessage()];
        }
    }

    /**
     * 获取房间信息
     * @param string $roomName 房间名
     */
    public function getRoom(string $roomName): array
    {
        try {
            $rooms = $this->roomClient->listRooms([$roomName]);
            foreach ($rooms->getRooms() as $room) {
                if ($room->getName() === $roomName) {
                    return [
                        'errCode' => 0,
                        'data' => [
                            'name' => $room->getName(),
                            'metadata' => $room->getMetadata(),
                            'numParticipants' => $room->getNumParticipants(),
                            'numPublishers' => $room->getNumPublishers(),
                            'activeRecording' => $room->getActiveRecording(),
                            'creationTime' => $room->getCreationTime(),
                        ],
                    ];
                }
            }
            return ['errCode' => 1, 'errMsg' => 'room not found'];
        } catch (\Exception $e) {
            return ['errCode' => 1, 'errMsg' => $e->getMessage()];
        }
    }

    /**
     * 列出所有活跃房间
     */
    public function listRooms(): array
    {
        try {
            $rooms = $this->roomClient->listRooms();
            $result = [];
            foreach ($rooms->getRooms() as $room) {
                $result[] = [
                    'name' => $room->getName(),
                    'metadata' => $room->getMetadata(),
                    'numParticipants' => $room->getNumParticipants(),
                ];
            }
            return ['errCode' => 0, 'data' => ['rooms' => $result]];
        } catch (\Exception $e) {
            return ['errCode' => 1, 'errMsg' => $e->getMessage()];
        }
    }

    /**
     * 房间是否存在
     * @param string $roomName 房间名
     */
    public function roomExists(string $roomName): bool
    {
        $result = $this->listParticipants($roomName);
        return $result['errCode'] === 0;
    }

    /**
     * 踢出所有参与者并删除房间
     * @param string $roomName 房间名
     */
    public function forceEndRoom(string $roomName): array
    {
        // 先获取参与者列表
        $participants = $this->listParticipants($roomName);
        if ($participants['errCode'] === 0 && !empty($participants['data']['participants'])) {
            // 逐个移除参与者
            foreach ($participants['data']['participants'] as $p) {
                $this->removeParticipant($roomName, $p['identity']);
            }
        }

        // 删除房间
        return $this->deleteRoom($roomName);
    }
}

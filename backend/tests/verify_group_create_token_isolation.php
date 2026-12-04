<?php

declare(strict_types=1);

// Offline execution of real GroupService/OpenImService/SDK Group code.
// Fake DB and SDK transport below never connect, issue tokens or send messages.
namespace Linkx\Tests\GroupCreateToken {
    final class Fixture {
        public static array $tables = [];
        public static array $requests = [];
        public static array $response = ['errCode' => 0, 'data' => []];
        public static ?string $adminToken = 'offline-admin-token';
        public static int $userTokenCalls = 0;
        public static int $adminTokenCalls = 0;
        public static int $authTokenCalls = 0;
        public static array $cache = [];
        public static array $cacheCalls = [];
        public static ?array $authResponse = null;
        public static function reset(): void {
            self::$tables = [
                'users' => [
                    ['id' => 1, 'user_id' => 'offline-owner', 'status' => 1],
                    ['id' => 2, 'user_id' => 'offline-member', 'status' => 1],
                    ['id' => 3, 'user_id' => 'offline-stranger', 'status' => 1],
                ],
                'user_privacy_settings' => [['user_id' => 2, 'group_invite_permission' => 0]],
                'user_friends' => [], 'groups' => [], 'group_members' => [],
            ];
            self::$requests = [];
            self::$response = ['errCode' => 0, 'data' => []];
            self::$adminToken = 'offline-admin-token';
            self::$userTokenCalls = self::$adminTokenCalls = 0;
            self::$authTokenCalls = 0;
            self::$cache = ['im_token:offline-owner:5' => 'offline-owner-login-token', 'im_token:offline-member:5' => 'offline-member-login-token'];
            self::$cacheCalls = [];
            self::$authResponse = null;
        }
    }
    final class Query {
        private string $table;
        private array $filters = [];
        public function __construct(string $table) { $this->table = $table; }
        public function where($field, $value = null): self {
            // Friend relation closures are exercised as the application's
            // empty/nonempty relation result, not SQL-expression integration.
            if (!is_callable($field)) $this->filters[] = [$field, [$value]];
            return $this;
        }
        public function whereIn(string $field, array $values): self { $this->filters[] = [$field, $values]; return $this; }
        private function matches(array $row): bool {
            foreach ($this->filters as [$field, $values]) if (!in_array($row[$field] ?? null, $values, false)) return false;
            return true;
        }
        public function find(): ?array { foreach (Fixture::$tables[$this->table] ?? [] as $row) if ($this->matches($row)) return $row; return null; }
        public function select(): object {
            $rows = array_values(array_filter(Fixture::$tables[$this->table] ?? [], fn ($row) => $this->matches($row)));
            return new class($rows) { private array $rows; public function __construct(array $rows) {$this->rows=$rows;} public function toArray(): array {return $this->rows;} };
        }
        public function insert(array $row): int { Fixture::$tables[$this->table][] = $row; return 1; }
        public function insertGetId(array $row): int { $row['id'] = count(Fixture::$tables[$this->table]) + 1; $this->insert($row); return $row['id']; }
        public function delete(): int {
            $before = count(Fixture::$tables[$this->table]);
            Fixture::$tables[$this->table] = array_values(array_filter(Fixture::$tables[$this->table], fn ($row) => !$this->matches($row)));
            return $before - count(Fixture::$tables[$this->table]);
        }
    }
}

namespace think\facade {
    final class Db {
        private static array $snapshot = [];
        public static function table(string $table): \Linkx\Tests\GroupCreateToken\Query { return new \Linkx\Tests\GroupCreateToken\Query($table); }
        public static function startTrans(): void { self::$snapshot = \Linkx\Tests\GroupCreateToken\Fixture::$tables; }
        public static function rollback(): void { \Linkx\Tests\GroupCreateToken\Fixture::$tables = self::$snapshot; }
        public static function commit(): void {}
    }
    final class Log { public static function __callStatic($method, $arguments) {} }
    final class Cache {
        public static function get(string $key, $default = null) { \Linkx\Tests\GroupCreateToken\Fixture::$cacheCalls[] = ['get', $key]; return \Linkx\Tests\GroupCreateToken\Fixture::$cache[$key] ?? $default; }
        public static function set(string $key, $value, int $ttl): void { \Linkx\Tests\GroupCreateToken\Fixture::$cacheCalls[] = ['set', $key, $ttl]; \Linkx\Tests\GroupCreateToken\Fixture::$cache[$key] = $value; }
        public static function delete(string $key): void { unset(\Linkx\Tests\GroupCreateToken\Fixture::$cache[$key]); }
    }
}

namespace OpenImSdk\Core {
    final class Config { public static function setConfig(array $config): void {} }
    final class Utils {
        public static function getAdminToken(): ?string { ++\Linkx\Tests\GroupCreateToken\Fixture::$adminTokenCalls; return \Linkx\Tests\GroupCreateToken\Fixture::$adminToken; }
        public static function getUserToken(...$arguments): ?string { ++\Linkx\Tests\GroupCreateToken\Fixture::$userTokenCalls; throw new \LogicException('Issuing an actor login token is prohibited in this test'); }
        public static function send(string $path, array $data, string $error, string $token = ''): array {
            \Linkx\Tests\GroupCreateToken\Fixture::$requests[] = compact('path', 'data', 'token');
            if ($path === Url::$getUserToken) {
                ++\Linkx\Tests\GroupCreateToken\Fixture::$authTokenCalls;
                return \Linkx\Tests\GroupCreateToken\Fixture::$authResponse ?? ['errCode' => 0, 'data' => ['token' => 'offline-issued-' . $data['userID'] . '-' . $data['platformID']]];
            }
            return \Linkx\Tests\GroupCreateToken\Fixture::$response;
        }
    }
}

namespace {
    function env(string $name, $default = null) { return $default; }
    require dirname(__DIR__) . '/OpenImSdk/src/Core/Url.php';
    require dirname(__DIR__) . '/OpenImSdk/src/Api/Auth.php';
    require dirname(__DIR__) . '/OpenImSdk/src/Api/Group.php';
    require dirname(__DIR__) . '/app/service/OpenImService.php';
    require dirname(__DIR__) . '/app/service/GroupService.php';
    use Linkx\Tests\GroupCreateToken\Fixture as F;
    use app\service\GroupService;
    use app\service\OpenImService;
    $checks = 0;
    $same = static function ($expected, $actual, string $label) use (&$checks): void { ++$checks; if ($expected !== $actual) throw new \RuntimeException($label); };
    $reject = static function (callable $action, string $message) use ($same): void {
        try { $action(); } catch (\Exception $error) { $same(true, strpos($error->getMessage(), $message) !== false, 'Expected denial: ' . $message); return; }
        throw new \RuntimeException('Expected denial missing: ' . $message);
    };

    F::reset();
    $created = GroupService::create(1, 'Offline test group', null, ['offline-member', 'offline-member', 'offline-owner']);
    $same(0, F::$userTokenCalls, 'No actor login token issued');
    $same(0, F::$adminTokenCalls, 'No admin credential lookup for cached actor');
    $same(0, F::$authTokenCalls, 'Cached login token reused without signing');
    $same(1, count(F::$requests), 'One create request without automatic replay');
    $request = F::$requests[0];
    $same('/group/create_group', $request['path'], 'Existing endpoint retained');
    $same('offline-owner-login-token', $request['token'], 'Exact business-login token forwarded');
    $same('offline-owner', $request['data']['ownerUserID'], 'Authenticated owner retained');
    $same(['offline-member'], $request['data']['memberUserIDs'], 'Owner and duplicate invitees excluded');
    $same([], $request['data']['adminUserIDs'], 'No extra group-admin grant');
    $same($created['group_id'], $request['data']['groupInfo']['groupID'], 'Same local/remote group identity');
    $same(1, F::$tables['groups'][0]['owner_id'], 'Local owner unchanged');
    $same(2, F::$tables['groups'][0]['member_count'], 'Local group count unchanged');
    $same([1, 3], array_column(F::$tables['group_members'], 'role'), 'Owner/member roles unchanged');

    foreach (['missing-owner', 'empty-members', 'unknown-members', 'disabled-member', 'deny-invite', 'friends-only'] as $case) {
        F::reset(); $owner = 1; $members = ['offline-member'];
        if ($case === 'missing-owner') {$owner=999; $message='User not found';}
        elseif ($case === 'empty-members') {$members=[]; $message='群成员不能为空';}
        elseif ($case === 'unknown-members') {$members=['offline-unknown']; $message='有效群成员不能为空';}
        elseif ($case === 'disabled-member') {F::$tables['users'][1]['status']=0; $message='状态异常';}
        elseif ($case === 'deny-invite') {F::$tables['user_privacy_settings'][0]['group_invite_permission']=2; $message='禁止任何人';}
        else {F::$tables['user_privacy_settings'][0]['group_invite_permission']=1; $message='仅允许好友';}
        $reject(fn () => GroupService::create($owner, 'Offline denial', null, $members), $message);
        $same(0, count(F::$requests), $case . ' rejected before SDK write');
        $same(0, F::$adminTokenCalls, $case . ' rejected before privileged credential access');
        $same(0, F::$userTokenCalls, $case . ' cannot issue user token');
        $same([], F::$cacheCalls, $case . ' rejected before actor token cache access');
        $same([], F::$tables['groups'], $case . ' leaves no group');
    }

    F::reset(); F::$tables['user_privacy_settings'][0]['group_invite_permission']=1;
    F::$tables['user_friends'][]=['status'=>1, 'owner_user_id'=>1, 'friend_user_id'=>2];
    GroupService::create(1, 'Offline friend invitation', null, ['offline-member']);
    $same(1,count(F::$requests),'Existing friends-only invitation allowed');
    $same(0,F::$userTokenCalls,'Allowed friend invitation does not mint login token');

    foreach ([['errCode'=>1002,'errMsg'=>'offline-denied'], ['data'=>[]]] as $response) {
        F::reset(); F::$response=$response;
        $reject(fn () => GroupService::create(1,'Offline rejected group',null,['offline-member']),'createGroup failed');
        $same(1,count(F::$requests),'Error response not retried');
        $same([],F::$tables['groups'],'Rejected SDK create cleans only local group');
        $same([],F::$tables['group_members'],'Rejected SDK create cleans local members');
        $same(0,F::$userTokenCalls,'SDK error cannot fall back to actor token');
    }
    F::reset(); F::$adminToken=null;
    GroupService::create(1,'Offline cached credential',null,['offline-member']);
    $same(0,F::$adminTokenCalls,'Cached actor works without acquiring an admin credential');
    $same('offline-owner-login-token',F::$requests[0]['token'],'Missing admin does not replace cached actor');

    F::reset(); F::$adminToken=null; unset(F::$cache['im_token:offline-owner:5']);
    $reject(fn () => GroupService::create(1,'Offline missing credential',null,['offline-member']),'Failed to get user IM token');
    $same(0,count(F::$requests),'Missing credential sends no request');
    $same(0,F::$userTokenCalls,'Missing admin never invokes independent SDK user-token cache');
    $same([],F::$tables['groups'],'Missing credential cleans local group');

    // Exercise the real business token getter and real SDK Auth API together:
    // one simulated login signs once; create/invite/kick reuse that exact token.
    F::reset(); F::$cache=[];
    F::$cache['im_token:offline-owner:1']='offline-ios-token';
    $loginToken=OpenImService::getUserToken('offline-owner',5,true);
    $same(1,F::$authTokenCalls,'Business login issues exactly one user token');
    $same(['userID'=>'offline-owner','platformID'=>5],F::$requests[0]['data'],'Login signs the exact owner/platform');
    GroupService::create(1,'Offline shared login credential',null,['offline-member']);
    OpenImService::inviteToGroup('offline-group',['offline-member'],'offline-owner');
    OpenImService::kickFromGroup('offline-group',['offline-member'],'offline-owner');
    $same(1,F::$authTokenCalls,'Create/invite/kick never reissue a cached login token');
    $same(0,F::$userTokenCalls,'No independent SDK file-cache token access');
    $same([$loginToken,$loginToken,$loginToken],array_column(array_slice(F::$requests,1),'token'),'All actor mutations use the exact login token');
    $same('offline-owner',F::$requests[2]['data']['inviterUserID'],'Invite still attributes the real actor');
    $same('offline-owner',F::$requests[3]['data']['kickUserID'],'Kick still attributes the real actor');
    $same('offline-ios-token',F::$cache['im_token:offline-owner:1'],'Other platform token untouched');
    $same($loginToken,F::$cache['im_token:offline-owner:5'],'Business cache is the one source of truth');
    $same(7*24*3600,F::$cacheCalls[0][2],'Existing business-login cache TTL unchanged');

    F::reset(); unset(F::$cache['im_token:offline-owner:5']);
    OpenImService::createGroup('offline-first','First','offline-owner',['offline-member']);
    OpenImService::createGroup('offline-second','Second','offline-owner',['offline-member']);
    $same(1,F::$authTokenCalls,'Actor cache miss signs only once through the existing business path');
    $same(F::$requests[1]['token'],F::$requests[2]['token'],'Later actor operation reuses the cache-miss token');
    $same(0,F::$userTokenCalls,'Cache miss never enters the SDK user-only file cache');

    F::reset();
    OpenImService::createGroup('offline-a','Owner A','offline-owner',['offline-member']);
    OpenImService::createGroup('offline-b','Owner B','offline-member',['offline-owner']);
    $same(['offline-owner-login-token','offline-member-login-token'],array_column(F::$requests,'token'),'Users never share actor credentials');
    OpenImService::kickFromGroup('offline-system',['offline-member']);
    $same('offline-admin-token',F::$requests[2]['token'],'Existing actor-less system removal retains admin branch');
    $same('',F::$requests[2]['data']['kickUserID'],'System removal does not invent an actor');

    foreach ([['errCode'=>1507,'errMsg'=>'offline invalid'],['errCode'=>0,'data'=>['token'=>'']]] as $response) {
        F::reset(); unset(F::$cache['im_token:offline-owner:5']); F::$authResponse=$response;
        $reject(fn () => GroupService::create(1,'Offline token rejection',null,['offline-member']),isset($response['data'])?'empty user token':'Failed to get user IM token');
        $same(1,count(F::$requests),'Failed token acquisition does not submit a group write');
        $same(false,isset(F::$cache['im_token:offline-owner:5']),'Failed token response is not cached');
        $same([],F::$tables['groups'],'Failed actor token cleans local group');
    }

    F::reset(); F::$tables['user_privacy_settings'][0]['group_invite_permission']=0;
    $created = GroupService::create(1, 'Offline access group', null, ['offline-member']);
    $detail = GroupService::getDetail($created['group_id'], 1);
    $same($created['group_id'], $detail['group_id'], 'Member detail retains group identity');
    $same(false, array_key_exists('invite_code', $detail), 'Member detail omits invite_code');
    $same(true, GroupService::hasImMember($created['group_id'], 'offline-owner'), 'Owner is a group member');
    $same(true, GroupService::hasImMember($created['group_id'], 'offline-member'), 'Invitee is a group member');
    $same(false, GroupService::hasImMember($created['group_id'], 'offline-stranger'), 'Outsider is not a group member');
    $reject(fn () => GroupService::getDetail($created['group_id'], 3), '你不是该群成员');
    $same(1, count(F::$requests), 'Detail and membership checks do not call OpenIM');

    $controller=file_get_contents(dirname(__DIR__).'/app/controller/GroupController.php');
    $same(true,strpos($controller,'$ownerId = $request->uid;')!==false,'Create owner comes from authenticated middleware, not POST');
    $same(true,strpos($controller,'GroupService::create($ownerId, $name, $avatar, $memberIds)')!==false,'Controller retains checked service route');
    $same(true,strpos($controller,'GroupService::getDetail($groupId, $request->uid)')!==false,'Group detail requires the authenticated member');
    $same(true,strpos($controller,"'group.not_member'")!==false,'Outsider group detail uses the existing fail envelope');
    $users=file_get_contents(dirname(__DIR__).'/app/controller/UserController.php');
    $same(true,strpos($users,'GroupService::requireMember($groupId, $request->uid)')!==false,'Invite search requires group membership');
    $same(true,(bool)preg_match('/searchByGroup[\s\S]*->limit\(50\)/s',$users),'Invite search keeps the original array payload and caps rows');
    $calls=file_get_contents(dirname(__DIR__).'/app/controller/CallController.php');
    $same(true,strpos($calls,'GroupService::hasImMember($groupID, $userID)')!==false,'Group call media requires local membership');
    $same(true,strpos($calls,"'call.not_friends'")!==false,'Direct calls require friendship');
    $same(true,strpos($calls,"'call.blocked'")!==false,'Direct calls reject blacklist pairs');
    $same(false,strpos($calls,'return !empty($roomState[\'groupID\']);')!==false,'Group call no longer treats any login as a participant');
    $service=file_get_contents(dirname(__DIR__).'/app/service/OpenImService.php');
    $same(true,(bool)preg_match('/function inviteToGroup\([^}]+actingUserToken\(\$actorUserId\)/s',$service),'Invite actor authorization branch unchanged');
    $same(true,(bool)preg_match('/function kickFromGroup\([^}]+actingUserToken\(\$actorUserId\)/s',$service),'Kick actor authorization branch unchanged');
    $same(false,strpos($service,'SdkUtils::getUserToken(')!==false,'Actor path never enters separate SDK user-token cache');
    echo json_encode(['result'=>'PASS','evidenceLevel'=>'offline-real-services-auth-and-group-with-explicit-db-cache-and-transport-substitutes','checks'=>$checks,'realTokensIssued'=>0,'realLogins'=>0,'realMessages'=>0,'realDatabaseConnections'=>0,'openImServiceSha256'=>hash_file('sha256',dirname(__DIR__).'/app/service/OpenImService.php')], JSON_UNESCAPED_SLASHES).PHP_EOL;
}

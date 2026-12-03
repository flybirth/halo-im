<?php

namespace app\controller;

use app\model\User;
use app\service\I18nService;
use app\service\JwtService;
use app\service\MediaStorageService;
use app\service\OpenImService;
use app\service\OpenImPlatformService;
use app\service\SystemConfigService;
use app\service\UserAccountService;
use app\service\AuthSessionService;
use app\service\EmailVerificationService;
use app\service\AndroidPushService;
use app\service\PushDeviceService;
use app\service\GroupService;
use think\Request;
use think\facade\Cache;
use think\facade\Db;
use think\facade\Log;

class UserController
{
    public function register(Request $request)
    {
        try {
            $email = EmailVerificationService::normalizeEmail((string)$request->post('email'));
            $emailCode = trim((string)$request->post('email_code', $request->post('verification_code', '')));
            $password = (string)$request->post('password');
            $registrationSuperCode = trim((string)getenv('REGISTRATION_SUPER_CODE'));
            $isRegistrationSuperCode = $registrationSuperCode !== '' && hash_equals($registrationSuperCode, $emailCode);
            $username = trim((string)$request->post('username'));
            $invitationCode = trim((string)$request->post('invitation_code'));
            $platformId = OpenImPlatformService::validate($request->post('platform_id', 5));

            if (!preg_match('/^\d{6}$/', $emailCode)) {
                return I18nService::fail($request, 1001, '请输入邮箱验证码');
            }
            if ($username === '' || preg_match('/[\x00-\x1F\x7F]/u', $username)) {
                return I18nService::fail($request, 1001, 'auth.username_password_required');
            }
            if (mb_strlen($username) > 50) {
                return I18nService::fail($request, 1001, '用户名不能超过50个字符');
            }
            $passwordBytes = strlen($password);
            if ($passwordBytes < 6) {
                return I18nService::fail($request, 1001, 'user.password_too_short');
            }
            if ($passwordBytes > 72) {
                return I18nService::fail($request, 1001, '密码不能超过72个字节');
            }

            $existingByEmail = User::where('email', $email)->find();
            $existingByUsername = User::where('username', $username)->find();
            $registrationRecovered = false;
            if ($existingByEmail || $existingByUsername) {
                $sameUser = $existingByEmail && $existingByUsername
                    && (int)$existingByEmail->id === (int)$existingByUsername->id;
                if (!$sameUser) {
                    return I18nService::fail(
                        $request,
                        1101,
                        $existingByUsername ? 'auth.username_exists' : 'auth.email_exists'
                    );
                }
                if (!password_verify($password, $existingByEmail->password)) {
                    return I18nService::fail($request, 1101, 'auth.user_exists');
                }
                if ((int)$existingByEmail->status !== 1) {
                    return I18nService::fail($request, 1101, 'auth.account_disabled');
                }
                $user = UserAccountService::ensureIdentity($existingByEmail);
                $registrationRecovered = true;
            } else {
                $inviter = UserAccountService::resolveInvitation($invitationCode);
                Db::startTrans();
                try {
                    if (!$isRegistrationSuperCode) {
                        EmailVerificationService::verifyRegistrationCode($email, $emailCode);
                    }
                    $user = User::create([
                        'user_id' => 'user_' . bin2hex(random_bytes(8)),
                        'username' => $username,
                        'email' => $email,
                        'phone' => null,
                        'password' => password_hash($password, PASSWORD_DEFAULT),
                        'nickname' => $username,
                        'inviter_id' => $inviter ? $inviter->id : null,
                    ]);
                    $user = UserAccountService::ensureIdentity($user);
                    UserAccountService::recordInvitation($inviter, $user);
                    Db::commit();
                } catch (\Throwable $e) {
                    Db::rollback();
                    $concurrentUser = $this->recoverConcurrentRegistration($email, $username, $password);
                    if (!$concurrentUser) {
                        throw $e;
                    }
                    $user = UserAccountService::ensureIdentity($concurrentUser);
                    $registrationRecovered = true;
                }
            }

            OpenImService::ensureUserRegistered((string)$user->user_id, (string)$user->nickname);
            $this->prepareExclusiveLogin($user, $platformId);
            $imToken = OpenImService::getUserToken($user->user_id, $platformId, true);
            $payload = array_merge($this->authPayload($user, $imToken, $request, $platformId, null, true), [
                'registration_recovered' => $registrationRecovered,
            ]);
            return I18nService::ok($request, $payload, 'auth.register_success');
        } catch (\InvalidArgumentException $e) {
            return I18nService::fail($request, 1001, $e->getMessage());
        } catch (\Throwable $e) {
            Log::error('Register error: ' . $e->getMessage() . ' | ' . $e->getTraceAsString());
            return I18nService::fail($request, 500, 'common.server_error');
        }
    }

    public function sendRegistrationCode(Request $request)
    {
        try {
            $email = trim((string)$request->post('email'));
            if ($email === '' || !filter_var($email, FILTER_VALIDATE_EMAIL)) {
                return I18nService::fail($request, 1001, '请输入有效邮箱');
            }
            if (User::where('email', strtolower($email))->find()) {
                return I18nService::fail($request, 1101, '该邮箱已注册');
            }
            return I18nService::ok(
                $request,
                EmailVerificationService::sendRegistrationCode($email, (string)$request->ip())
            );
        } catch (\Throwable $e) {
            Log::warning('Send registration code error: ' . $e->getMessage());
            return I18nService::fail($request, 1001, $e->getMessage());
        }
    }

    public function login(Request $request)
    {
        $account = trim((string)$request->post('account'));
        $password = (string)$request->post('password');
        try {
            $platformId = OpenImPlatformService::validate($request->post('platform_id', 5));
        } catch (\InvalidArgumentException $e) {
            return I18nService::fail($request, 1001, $e->getMessage());
        }
        if ($account === '' || $password === '') {
            return I18nService::fail($request, 1001, 'auth.account_required');
        }

        $user = User::where('username', $account)
            ->whereOr('email', $account)
            ->whereOr('phone', $account)
            ->whereOr('registration_no', $account)
            ->whereOr('user_id', $account)
            ->find();
        if (!$user) {
            return I18nService::fail($request, 1101, 'auth.user_not_found');
        }
        if (!password_verify($password, $user->password)) {
            return I18nService::fail($request, 1101, 'auth.password_error');
        }
        if ((int)$user->status !== 1) {
            $banExpired = !empty($user->banned_until) && strtotime((string)$user->banned_until) <= time();
            if ($banExpired) {
                $user->status = 1;
                $user->ban_reason = null;
                $user->banned_at = null;
                $user->banned_until = null;
                $user->banned_by = null;
                $user->save();
            } else {
                return I18nService::fail($request, 1101, 'auth.account_disabled');
            }
        }

        try {
            $user = UserAccountService::ensureIdentity($user);
            OpenImService::ensureUserRegistered((string)$user->user_id, (string)$user->nickname);
            $this->prepareExclusiveLogin($user, $platformId);
            $imToken = OpenImService::getUserToken($user->user_id, $platformId, true);
        } catch (\Throwable $e) {
            Log::warning('Login OpenIM token error: ' . $e->getMessage());
            return I18nService::fail($request, 500, 'common.server_error');
        }

        return I18nService::ok($request, $this->authPayload($user, $imToken, $request, $platformId, null, true), 'auth.login_success');
    }

    public function refreshSession(Request $request)
    {
        try {
            $platformId = OpenImPlatformService::validate($request->post('platform_id', 5));
            $forceImToken = filter_var($request->post('force_im_token', false), FILTER_VALIDATE_BOOLEAN);
            $session = AuthSessionService::rotate(
                trim((string)$request->post('refresh_token')),
                $platformId,
                trim((string)$request->post('device_id')),
                (string)$request->ip(),
                (string)$request->header('User-Agent')
            );
            /** @var User $user */
            $user = $session['user'];
            unset($session['user']);
            try {
                $imToken = OpenImService::getUserToken((string)$user->user_id, $platformId, $forceImToken);
            } catch (\Throwable $openImError) {
                Log::warning('Refresh OpenIM token error: ' . $openImError->getMessage());
                $imToken = '';
            }
            return I18nService::ok($request, $this->authPayload($user, $imToken, $request, $platformId, $session));
        } catch (\Throwable $e) {
            Log::warning('Refresh session error: ' . $e->getMessage());
            return I18nService::fail($request, 401, 'auth.token_invalid', [], 401);
        }
    }

    public function logout(Request $request)
    {
        AuthSessionService::revoke((string)($request->sessionId ?? ''), (int)$request->uid);
        OpenImService::clearUserTokenCache((string)$request->userId);
        $token = (string)$request->header('Authorization');
        if (strpos($token, 'Bearer ') === 0) {
            $token = substr($token, 7);
        }
        if ($token !== '') {
            $ttl = JwtService::remainingTtl($token);
            if ($ttl > 0) {
                Cache::set(JwtService::revocationCacheKey($token), 1, $ttl);
            }
        }
        return I18nService::ok($request, null, 'common.success');
    }

    public function sendResetCode(Request $request)
    {
        try {
            $email = trim((string)$request->post('email', $request->post('account', '')));
            if ($email === '') {
                return I18nService::fail($request, 1001, '请输入邮箱');
            }
            return I18nService::ok($request, UserAccountService::sendResetCode($email, (string)$request->ip()));
        } catch (\Throwable $e) {
            Log::warning('Send password reset code error: ' . $e->getMessage());
            return I18nService::fail($request, 1001, $e->getMessage());
        }
    }

    public function resetPassword(Request $request)
    {
        try {
            $email = trim((string)$request->post('email', $request->post('account', '')));
            $code = trim((string)$request->post('code'));
            $newPassword = (string)$request->post('new_password');
            if ($email === '' || $code === '' || $newPassword === '') {
                return I18nService::fail($request, 1001, '请填写邮箱、验证码和新密码');
            }
            UserAccountService::resetPassword($email, $code, $newPassword);
            return I18nService::ok($request, null, 'user.password_updated');
        } catch (\Throwable $e) {
            return I18nService::fail($request, 1001, $e->getMessage());
        }
    }

    public function profile(Request $request)
    {
        try {
            $user = User::find($request->uid);
            if (!$user) {
                return I18nService::fail($request, 1101, 'auth.user_not_found');
            }
            $user = UserAccountService::ensureIdentity($user);
            return I18nService::ok($request, $this->privateUser($user));
        } catch (\Throwable $e) {
            Log::error('Get profile error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function info(Request $request)
    {
        try {
            $userId = trim((string)$request->get('user_id'));
            if ($userId === '') {
                return I18nService::fail($request, 1001, 'user.missing_user_id');
            }
            $user = User::where('id', $userId)->whereOr('user_id', $userId)->find();
            if (!$user) {
                return I18nService::fail($request, 1101, 'auth.user_not_found');
            }
            $user = UserAccountService::ensureIdentity($user);
            $payload = $this->publicUser($user);
            $payload['presence'] = $this->presenceForViewer($user, (int)$request->uid);
            $groupId = trim((string)$request->get('group_id', ''));
            if ($groupId !== '') {
                // A group-origin profile request is only trusted when the
                // viewer and target are both members of that active group.
                // Return capability bits only; never let a stale or forged
                // group URL turn into a full public profile disclosure.
                $group = Db::table('groups')
                    ->where('group_id', $groupId)
                    ->where('status', 1)
                    ->find();
                $viewerIsMember = Db::table('group_members')
                    ->where('group_id', $groupId)
                    ->where('user_id', (int)$request->uid)
                    ->find();
                $targetIsMember = Db::table('group_members')
                    ->where('group_id', $groupId)
                    ->where('user_id', (int)$user->id)
                    ->find();
                $targetPrivacy = UserAccountService::ensurePrivacy((int)$user->id);
                $validGroupSource = (bool)($group && $viewerIsMember && $targetIsMember);
                $groupDiscoveryDisabled = $validGroupSource
                    && (int)($group['allow_member_friend_add'] ?? 1) === 0;
                $payload['group_profile_visible'] = $validGroupSource && !$groupDiscoveryDisabled;
                $payload['can_add_from_group'] = (bool)($validGroupSource
                    && $viewerIsMember
                    && $targetIsMember
                    && !$groupDiscoveryDisabled
                    && (int)($targetPrivacy['allow_group_friend_add'] ?? 1) === 1);

                if (!$payload['group_profile_visible']) {
                    // Keep the response shape stable for the client while
                    // removing public identifiers from a restricted/invalid
                    // group-origin lookup. Global exact-ID lookups (without
                    // group_id) continue to receive the normal public card.
                    $payload['id'] = null;
                    $payload['user_id'] = '';
                    $payload['username'] = '';
                    $payload['nickname'] = '群成员';
                    $payload['registration_no_masked'] = '';
                    $payload['signature'] = '';
                    $payload['birthday'] = null;
                    $payload['presence'] = ['visible' => false];
                }
            }
            return I18nService::ok($request, $payload);
        } catch (\Throwable $e) {
            Log::error('Get user info error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function search(Request $request)
    {
        try {
            $keyword = trim((string)$request->get('keyword'));
            if ($keyword === '') {
                return I18nService::fail($request, 1001, 'user.search_keyword_required');
            }
            $page = max(1, (int)$request->get('page', 1));
            $pageSize = min(50, max(1, (int)$request->get('page_size', 20)));

            // Global discovery is exact-match only. Group nicknames, phone
            // numbers and partial fragments must not become a directory of
            // people a user merely shares a group with. A complete LINKX
            // number, account name, or IM identity remains searchable.
            $query = User::where(function ($builder) use ($keyword) {
                $builder->where('registration_no', $keyword)
                    ->whereOr('username', $keyword)
                    ->whereOr('user_id', $keyword);
            })->where('status', 1);
            $total = (clone $query)->count();
            $rows = $query->page($page, $pageSize)->select();
            $items = [];
            foreach ($rows as $user) {
                $user = UserAccountService::ensureIdentity($user);
                $items[] = $this->publicUser($user);
            }

            return I18nService::ok($request, [
                'total' => $total,
                'per_page' => $pageSize,
                'current_page' => $page,
                'last_page' => max(1, (int)ceil($total / $pageSize)),
                'data' => $items,
            ]);
        } catch (\Throwable $e) {
            Log::error('Search user error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function searchByGroup(Request $request)
    {
        try {
            $keyword = trim((string)$request->get('keyword'));
            $groupId = trim((string)$request->get('groupId'));
            if ($keyword === '' || $groupId === '') {
                return I18nService::fail($request, 1001, 'user.search_keyword_required');
            }
            try {
                GroupService::requireMember($groupId, $request->uid);
            } catch (\Exception $e) {
                $message = $e->getMessage();
                if ($message === 'Group not found') {
                    return I18nService::fail($request, 404, 'group.not_found');
                }
                if ($message === '你不是该群成员') {
                    return I18nService::fail($request, 403, 'group.not_member');
                }
                throw $e;
            }

            $users = User::alias('u')
                ->where(function ($query) use ($keyword) {
                    $query->where('u.registration_no', $keyword)
                        ->whereOr('u.user_id', $keyword)
                        ->whereOr('u.username', 'like', '%' . $keyword . '%')
                        ->whereOr('u.nickname', 'like', '%' . $keyword . '%');
                })
                ->whereRaw('NOT EXISTS (SELECT 1 FROM group_members gm WHERE gm.user_id = u.id AND gm.group_id = ?)', [$groupId])
                ->field('u.id, u.user_id, u.registration_no, u.username, u.nickname, u.avatar, u.gender, u.signature, u.birthday')
                ->limit(50)
                ->select();

            $items = [];
            foreach ($users as $user) {
                $items[] = $this->publicUser($user);
            }
            return I18nService::ok($request, $items);
        } catch (\Throwable $e) {
            Log::error('Search user by group error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function updateProfile(Request $request)
    {
        try {
            $user = User::find($request->uid);
            if (!$user) {
                return I18nService::fail($request, 1101, 'auth.user_not_found');
            }

            $updates = [];
            foreach (['nickname', 'avatar', 'signature'] as $field) {
                if ($request->has($field, 'post')) {
                    $updates[$field] = trim((string)$request->post($field));
                }
            }
            if ($request->has('gender', 'post')) {
                $gender = (int)$request->post('gender');
                if (!in_array($gender, [0, 1, 2], true)) {
                    throw new \InvalidArgumentException('性别参数无效');
                }
                $updates['gender'] = $gender;
            }
            if ($request->has('birthday', 'post')) {
                $birthday = trim((string)$request->post('birthday'));
                if ($birthday !== '' && !preg_match('/^\d{4}-\d{2}-\d{2}$/', $birthday)) {
                    throw new \InvalidArgumentException('生日格式应为 YYYY-MM-DD');
                }
                $updates['birthday'] = $birthday !== '' ? $birthday : null;
            }
            if (!$updates) {
                return I18nService::fail($request, 1001, 'user.update_info_required');
            }
            if (array_key_exists('nickname', $updates) && $updates['nickname'] === '') {
                throw new \InvalidArgumentException('昵称不能为空');
            }

            $user->save($updates);
            try {
                OpenImService::updateUserInfo($user->user_id, [
                    'nickname' => $user->nickname ?: $user->username,
                    'faceURL' => $user->avatar ?: '',
                    'gender' => (int)($user->gender ?: 0),
                    'birth' => $user->birthday ? (string)$user->birthday : '',
                    'email' => $user->email ?: '',
                    'phoneNumber' => $user->phone ?: '',
                    'ex' => json_encode(['signature' => $user->signature ?: ''], JSON_UNESCAPED_UNICODE),
                ]);
            } catch (\Throwable $e) {
                Log::warning('Sync profile to OpenIM failed: ' . $e->getMessage());
            }

            return I18nService::ok($request, $this->privateUser($user), 'user.profile_updated');
        } catch (\Throwable $e) {
            Log::error('Update profile error: ' . $e->getMessage());
            return I18nService::fail($request, 1001, $e->getMessage());
        }
    }

    public function updateFriendRemark(Request $request)
    {
        try {
            $friendUserId = trim((string)$request->post('friend_user_id', ''));
            $remark = trim((string)$request->post('remark', ''));
            if ($friendUserId === '') {
                return I18nService::fail($request, 1001, 'common.missing_params');
            }
            if (mb_strlen($remark) > 32) {
                return I18nService::fail($request, 1001, '好友备注不能超过32个字符');
            }

            $owner = User::find($request->uid);
            if (!$owner) {
                return I18nService::fail($request, 1101, 'auth.user_not_found');
            }
            $friendship = Db::table('user_friends')
                ->where('owner_user_id', $owner->id)
                ->where('friend_im_user_id', $friendUserId)
                ->where('status', 1)
                ->find();
            if (!$friendship) {
                return I18nService::fail($request, 1004, '该用户不是你的好友');
            }

            OpenImService::setFriendRemark((string)$owner->user_id, $friendUserId, $remark);
            Db::table('user_friends')->where('id', $friendship['id'])->update([
                'remark' => $remark,
                'updated_at' => date('Y-m-d H:i:s'),
            ]);
            return I18nService::ok($request, ['remark' => $remark], '好友备注已更新');
        } catch (\Throwable $e) {
            Log::error('Update friend remark error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    public function uploadAvatar(Request $request)
    {
        $storedAsset = null;
        try {
            $user = User::find($request->uid);
            $file = $request->file('file');
            if (!$user || !$file) {
                return I18nService::fail($request, 1001, '请选择头像文件');
            }
            $storedAsset = MediaStorageService::storeAvatar($file, 'avatars', (string)$user->id);
            $avatarUrl = $storedAsset['url'];

            $user->avatar = $avatarUrl;
            $user->save();
            $storedAsset = null;
            try {
                OpenImService::updateUserInfo($user->user_id, ['faceURL' => $avatarUrl]);
            } catch (\Throwable $e) {
                Log::warning('Sync avatar to OpenIM failed: ' . $e->getMessage());
            }
            return I18nService::ok($request, ['avatar' => $avatarUrl]);
        } catch (\Throwable $e) {
            if ($storedAsset !== null) {
                MediaStorageService::delete($storedAsset);
            }
            Log::error('Upload avatar error: ' . $e->getMessage());
            return I18nService::fail($request, 1001, $e->getMessage());
        }
    }

    public function privacy(Request $request)
    {
        return I18nService::ok($request, UserAccountService::ensurePrivacy((int)$request->uid));
    }

    public function updatePrivacy(Request $request)
    {
        try {
            return I18nService::ok($request, UserAccountService::updatePrivacy((int)$request->uid, $request->post()));
        } catch (\Throwable $e) {
            return I18nService::fail($request, 1001, $e->getMessage());
        }
    }

    public function inviteInfo(Request $request)
    {
        $user = User::find($request->uid);
        if (!$user) {
            return I18nService::fail($request, 1101, 'auth.user_not_found');
        }
        $user = UserAccountService::ensureIdentity($user);
        $base = (string)SystemConfigService::get('invite_link_base', 'https://app.linkx.buzz/#/pages/login/register');
        $separator = strpos($base, '?') === false ? '?' : '&';
        $inviterId = (int)$user->id;
        $today = date('Y-m-d 00:00:00');
        $weekStart = date('Y-m-d 00:00:00', strtotime('-6 days'));

        $total = (int)Db::table('user_invitations')->where('inviter_id', $inviterId)->count();
        $todayCount = (int)Db::table('user_invitations')
            ->where('inviter_id', $inviterId)
            ->where('created_at', '>=', $today)
            ->count();
        $weekCount = (int)Db::table('user_invitations')
            ->where('inviter_id', $inviterId)
            ->where('created_at', '>=', $weekStart)
            ->count();
        $activeCount = (int)Db::table('user_invitations')->alias('ui')
            ->join('users u', 'u.id = ui.invitee_id')
            ->where('ui.inviter_id', $inviterId)
            ->where('u.status', 1)
            ->count();

        $dailyRows = Db::table('user_invitations')
            ->where('inviter_id', $inviterId)
            ->where('created_at', '>=', $weekStart)
            ->field('DATE(created_at) as date, COUNT(*) as count')
            ->group('date')
            ->order('date', 'asc')
            ->select()
            ->toArray();
        $dailyMap = [];
        foreach ($dailyRows as $row) {
            $dailyMap[(string)$row['date']] = (int)$row['count'];
        }
        $trend = [];
        for ($offset = 6; $offset >= 0; $offset--) {
            $date = date('Y-m-d', strtotime("-{$offset} days"));
            $trend[] = [
                'date' => $date,
                'label' => date('m/d', strtotime($date)),
                'count' => $dailyMap[$date] ?? 0,
            ];
        }

        $recordRows = Db::table('user_invitations')->alias('ui')
            ->join('users u', 'u.id = ui.invitee_id')
            ->where('ui.inviter_id', $inviterId)
            ->field('ui.id, ui.created_at, u.nickname, u.username, u.registration_no, u.status')
            ->order('ui.created_at', 'desc')
            ->limit(20)
            ->select()
            ->toArray();
        $records = array_map(function (array $row) {
            $nickname = trim((string)($row['nickname'] ?: $row['username'] ?: 'LINKX 用户'));
            $isActive = (int)$row['status'] === 1;
            return [
                'id' => (int)$row['id'],
                'nickname' => mb_substr($nickname, 0, 30),
                'registration_no_masked' => UserAccountService::maskRegistrationNo((string)$row['registration_no']),
                'status' => $isActive ? 'active' : 'disabled',
                'status_label' => $isActive ? '有效' : '已停用',
                'created_at' => (string)$row['created_at'],
            ];
        }, $recordRows);

        return I18nService::ok($request, [
            'invite_code' => $user->invite_code,
            'invite_link' => $base . $separator . 'invitation_code=' . rawurlencode($user->invite_code),
            'invited_count' => $total,
            'stats' => [
                'total' => $total,
                'today' => $todayCount,
                'week' => $weekCount,
                'active' => $activeCount,
                'active_rate' => $total > 0 ? round($activeCount * 100 / $total, 1) : 0,
            ],
            'trend' => $trend,
            'records' => $records,
        ]);
    }

    public function submitFeedback(Request $request)
    {
        $content = trim((string)$request->post('content'));
        if ($content === '') {
            return I18nService::fail($request, 1001, '请填写反馈内容');
        }
        if (mb_strlen($content) > 1000) {
            return I18nService::fail($request, 1001, '反馈内容不能超过1000字');
        }
        $id = Db::table('user_feedback')->insertGetId([
            'user_id' => (int)$request->uid,
            'content' => $content,
            'app_version' => trim((string)$request->post('app_version', '1.0.0')),
            'device_info' => mb_substr(trim((string)$request->post('device_info')), 0, 500),
            'status' => 0,
            'created_at' => date('Y-m-d H:i:s'),
            'updated_at' => date('Y-m-d H:i:s'),
        ]);
        return I18nService::ok($request, ['id' => $id]);
    }

    public function submitReport(Request $request)
    {
        $targetType = trim((string)$request->post('target_type'));
        $targetId = trim((string)$request->post('target_id'));
        $reason = trim((string)$request->post('reason'));
        $description = trim((string)$request->post('description'));
        if (!in_array($targetType, ['user', 'message', 'group', 'system'], true) || $targetId === '' || $reason === '') {
            return I18nService::fail($request, 1001, '举报参数不完整');
        }
        if (mb_strlen($reason) > 100 || mb_strlen($description) > 1000) {
            return I18nService::fail($request, 1001, '举报内容过长');
        }

        $snapshot = $request->post('snapshot');
        $id = Db::table('user_reports')->insertGetId([
            'reporter_user_id' => (int)$request->uid,
            'reporter_im_user_id' => (string)$request->userId,
            'target_type' => $targetType,
            'target_id' => mb_substr($targetId, 0, 128),
            'reason' => $reason,
            'description' => $description,
            'snapshot_json' => $snapshot === null ? null : json_encode($snapshot, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES),
            'source' => 'user',
            'status' => 0,
            'created_at' => date('Y-m-d H:i:s'),
            'updated_at' => date('Y-m-d H:i:s'),
        ]);
        return I18nService::ok($request, ['id' => $id]);
    }

    public function changePassword(Request $request)
    {
        try {
            $user = User::find($request->uid);
            if (!$user) {
                return I18nService::fail($request, 1101, 'auth.user_not_found');
            }
            $oldPassword = (string)$request->post('old_password');
            $newPassword = (string)$request->post('new_password');
            if ($oldPassword === '' || $newPassword === '') {
                return I18nService::fail($request, 1001, 'user.password_fields_required');
            }
            if (strlen($newPassword) < 6) {
                return I18nService::fail($request, 1001, 'user.password_too_short');
            }
            if (!password_verify($oldPassword, $user->password)) {
                return I18nService::fail($request, 1101, 'user.old_password_error');
            }
            $user->password = password_hash($newPassword, PASSWORD_DEFAULT);
            $user->token_version = (int)($user->token_version ?? 0) + 1;
            $user->save();
            AuthSessionService::revokeAll((int)$user->id);
            OpenImService::clearUserTokenCache((string)$user->user_id);
            OpenImService::forceLogoutAllPlatforms((string)$user->user_id);
            return I18nService::ok($request, null, 'user.password_updated');
        } catch (\Throwable $e) {
            Log::error('Change password error: ' . $e->getMessage());
            return I18nService::fail($request, 500, $e->getMessage());
        }
    }

    private function authPayload(User $user, string $imToken, Request $request, int $platformId, ?array $session = null, bool $exclusive = false): array
    {
        $session = $session ?: ($exclusive ? AuthSessionService::createExclusive(
            $user,
            $platformId,
            trim((string)$request->post('device_id')),
            (string)$request->ip(),
            (string)$request->header('User-Agent')
        ) : AuthSessionService::create(
            $user,
            $platformId,
            trim((string)$request->post('device_id')),
            (string)$request->ip(),
            (string)$request->header('User-Agent')
        ));
        return array_merge($this->privateUser($user), [
            'token' => JwtService::encode([
                'user_id' => $user->user_id,
                'username' => $user->username,
                'db_id' => $user->id,
                'token_version' => (int)($user->token_version ?? 0),
                'session_id' => $session['session_id'],
            ]),
            'im_token' => $imToken,
        ], $session);
    }

    /** Invalidate old OpenIM connections and push bindings before issuing a
     * token for the newly active device.  The platform that is logging in
     * now is not kicked: that kick arrives after the new token is in use and
     * the phone treats it as another device taking over.  Other platforms
     * are still kicked.  These calls are best-effort: a transient push/IM
     * outage must not prevent normal business login. */
    private function prepareExclusiveLogin(User $user, int $keepPlatformId): void
    {
        $userId = (string)$user->user_id;
        try { OpenImService::clearUserTokenCache($userId); } catch (\Throwable $e) { Log::warning('Clear OpenIM token cache failed: ' . $e->getMessage()); }
        try { OpenImService::forceLogoutAllPlatforms($userId, $keepPlatformId); } catch (\Throwable $e) { Log::warning('Force OpenIM logout failed: ' . $e->getMessage()); }
        try { AndroidPushService::revokeUser($userId); } catch (\Throwable $e) { Log::warning('Revoke Android push bindings failed: ' . $e->getMessage()); }
        try { (new PushDeviceService())->unbind($userId, 'apns_voip'); } catch (\Throwable $e) { Log::warning('Revoke iOS push bindings failed: ' . $e->getMessage()); }
    }

    private function recoverConcurrentRegistration(string $email, string $username, string $password): ?User
    {
        $user = User::where('email', $email)->where('username', $username)->find();
        if (!$user || (int)$user->status !== 1 || !password_verify($password, $user->password)) {
            return null;
        }
        return $user;
    }

    private function privateUser(User $user): array
    {
        return array_merge($this->publicUser($user), [
            'email' => $user->email,
            'phone' => $user->phone,
            'registration_no' => $user->registration_no,
            'invite_code' => $user->invite_code,
            'status' => (int)$user->status,
            'privacy' => UserAccountService::ensurePrivacy((int)$user->id),
        ]);
    }

    private function publicUser(User $user): array
    {
        return [
            'id' => $user->id,
            'user_id' => $user->user_id,
            'username' => $user->username,
            'nickname' => $user->nickname,
            'avatar' => $user->avatar,
            'gender' => (int)($user->gender ?: 0),
            'signature' => $user->signature,
            'birthday' => $user->birthday ? (string)$user->birthday : null,
            'registration_no_masked' => UserAccountService::maskRegistrationNo($user->registration_no),
        ];
    }

    private function presenceForViewer(User $target, int $viewerId): array
    {
        $targetId = (int)$target->id;
        $visible = $targetId === $viewerId;

        if (!$visible) {
            $privacy = UserAccountService::ensurePrivacy($targetId);
            $visibility = (int)($privacy['online_visibility'] ?? 0);

            if ($visibility === 0) {
                $visible = true;
            } elseif ($visibility === 1) {
                $visible = Db::table('user_friends')
                    ->where('status', 1)
                    ->where(function ($query) use ($viewerId, $targetId) {
                        $query->where(function ($pair) use ($viewerId, $targetId) {
                            $pair->where('owner_user_id', $viewerId)
                                ->where('friend_user_id', $targetId);
                        })->whereOr(function ($pair) use ($viewerId, $targetId) {
                            $pair->where('owner_user_id', $targetId)
                                ->where('friend_user_id', $viewerId);
                        });
                    })
                    ->find() !== null;
            }
        }

        if (!$visible) {
            return ['visible' => false];
        }

        $presence = Db::table('user_presence')
            ->where('user_im_id', (string)$target->user_id)
            ->find();

        return [
            'visible' => true,
            'is_online' => (bool)($presence['is_online'] ?? false),
            'last_online_at' => $presence['last_online_at'] ?? null,
            'last_offline_at' => $presence['last_offline_at'] ?? null,
        ];
    }
}

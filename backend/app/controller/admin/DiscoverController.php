<?php

namespace app\controller\admin;

use app\attribute\RequirePermission;
use app\config\Permission;
use app\service\MediaStorageService;
use think\Request;
use think\facade\Db;
use think\facade\Log;

class DiscoverController
{
    #[RequirePermission(Permission::DISCOVER_APP_VIEW)]
    public function ads(Request $request)
    {
        try {
            $rows = Db::table('discover_ads')
                ->order('sort', 'asc')
                ->order('id', 'asc')
                ->select()
                ->toArray();
            return json(['code' => 0, 'msg' => 'Success', 'data' => $rows]);
        } catch (\Throwable $e) {
            Log::error('Discover ad list error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => '广告列表加载失败']);
        }
    }

    #[RequirePermission(Permission::DISCOVER_APP_EDIT)]
    public function createAd(Request $request)
    {
        try {
            $id = Db::table('discover_ads')->insertGetId($this->validatedAdPayload($request));
            return json(['code' => 0, 'msg' => '广告已创建', 'data' => ['id' => $id]]);
        } catch (\InvalidArgumentException $e) {
            return json(['code' => 1001, 'msg' => $e->getMessage()]);
        } catch (\Throwable $e) {
            Log::error('Discover ad create error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => '广告创建失败']);
        }
    }

    #[RequirePermission(Permission::DISCOVER_APP_EDIT)]
    public function updateAd(Request $request)
    {
        try {
            $id = (int)$request->post('id', 0);
            if ($id < 1 || !Db::table('discover_ads')->where('id', $id)->find()) {
                throw new \InvalidArgumentException('广告不存在');
            }
            Db::table('discover_ads')->where('id', $id)->update($this->validatedAdPayload($request));
            return json(['code' => 0, 'msg' => '广告已更新']);
        } catch (\InvalidArgumentException $e) {
            return json(['code' => 1001, 'msg' => $e->getMessage()]);
        } catch (\Throwable $e) {
            Log::error('Discover ad update error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => '广告更新失败']);
        }
    }

    #[RequirePermission(Permission::DISCOVER_APP_EDIT)]
    public function deleteAd(Request $request)
    {
        $id = (int)$request->post('id', 0);
        if ($id < 1) {
            return json(['code' => 1001, 'msg' => '缺少广告 ID']);
        }
        Db::table('discover_ads')->where('id', $id)->delete();
        return json(['code' => 0, 'msg' => '广告已删除']);
    }

    #[RequirePermission(Permission::DISCOVER_APP_VIEW)]
    public function apps(Request $request)
    {
        try {
            $rows = Db::table('discover_apps')
                ->order('sort', 'asc')
                ->order('id', 'asc')
                ->select()
                ->toArray();
            return json(['code' => 0, 'msg' => 'Success', 'data' => $rows]);
        } catch (\Throwable $e) {
            Log::error('Discover app list error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => '应用列表加载失败']);
        }
    }

    #[RequirePermission(Permission::DISCOVER_APP_EDIT)]
    public function create(Request $request)
    {
        try {
            $payload = $this->validatedPayload($request);
            $id = Db::table('discover_apps')->insertGetId($payload);
            return json(['code' => 0, 'msg' => '应用已创建', 'data' => ['id' => $id]]);
        } catch (\InvalidArgumentException $e) {
            return json(['code' => 1001, 'msg' => $e->getMessage()]);
        } catch (\Throwable $e) {
            Log::error('Discover app create error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => '应用创建失败']);
        }
    }

    #[RequirePermission(Permission::DISCOVER_APP_EDIT)]
    public function update(Request $request)
    {
        try {
            $id = (int)$request->post('id', 0);
            if ($id < 1 || !Db::table('discover_apps')->where('id', $id)->find()) {
                throw new \InvalidArgumentException('应用不存在');
            }
            $payload = $this->validatedPayload($request);
            Db::table('discover_apps')->where('id', $id)->update($payload);
            return json(['code' => 0, 'msg' => '应用已更新']);
        } catch (\InvalidArgumentException $e) {
            return json(['code' => 1001, 'msg' => $e->getMessage()]);
        } catch (\Throwable $e) {
            Log::error('Discover app update error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => '应用更新失败']);
        }
    }

    #[RequirePermission(Permission::DISCOVER_APP_EDIT)]
    public function delete(Request $request)
    {
        $id = (int)$request->post('id', 0);
        if ($id < 1) {
            return json(['code' => 1001, 'msg' => '缺少应用 ID']);
        }
        Db::table('discover_apps')->where('id', $id)->delete();
        return json(['code' => 0, 'msg' => '应用已删除']);
    }

    #[RequirePermission(Permission::DISCOVER_APP_EDIT)]
    public function uploadIcon(Request $request)
    {
        try {
            $file = $request->file('file');
            $asset = MediaStorageService::storeDiscoverImage($file, 'icons');
            return json([
                'code' => 0,
                'msg' => '图标上传成功',
                'data' => ['url' => $asset['url']],
            ]);
        } catch (\InvalidArgumentException $e) {
            return json(['code' => 1001, 'msg' => $e->getMessage()]);
        } catch (\Throwable $e) {
            Log::error('Discover icon upload error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => '图标上传失败']);
        }
    }

    #[RequirePermission(Permission::DISCOVER_APP_EDIT)]
    public function uploadAdImage(Request $request)
    {
        try {
            $file = $request->file('file');
            $asset = MediaStorageService::storeDiscoverImage($file, 'ads');
            return json([
                'code' => 0,
                'msg' => '广告图片上传成功',
                'data' => ['url' => $asset['url']],
            ]);
        } catch (\InvalidArgumentException $e) {
            return json(['code' => 1001, 'msg' => $e->getMessage()]);
        } catch (\Throwable $e) {
            Log::error('Discover ad image upload error: ' . $e->getMessage());
            return json(['code' => 500, 'msg' => '广告图片上传失败']);
        }
    }

    private function validatedPayload(Request $request): array
    {
        $name = trim((string)$request->post('name', ''));
        $description = trim((string)$request->post('description', ''));
        $iconUrl = trim((string)$request->post('icon_url', ''));
        $targetUrl = trim((string)$request->post('target_url', ''));

        if ($name === '' || mb_strlen($name) > 60) {
            throw new \InvalidArgumentException('应用名称为必填项，最多 60 个字符');
        }
        if (mb_strlen($description) > 160) {
            throw new \InvalidArgumentException('应用说明最多 160 个字符');
        }
        if (!$this->isHttpUrl($iconUrl)) {
            throw new \InvalidArgumentException('请上传图标或填写有效的 HTTPS/HTTP 图标地址');
        }
        if (!$this->isHttpUrl($targetUrl)) {
            throw new \InvalidArgumentException('应用地址必须是完整的 HTTPS/HTTP 地址');
        }

        return [
            'name' => $name,
            'description' => $description,
            'icon_url' => $iconUrl,
            'target_url' => $targetUrl,
            'sort' => max(0, min(9999, (int)$request->post('sort', 0))),
            'status' => (int)$request->post('status', 1) === 1 ? 1 : 0,
        ];
    }

    private function validatedAdPayload(Request $request): array
    {
        $title = trim((string)$request->post('title', ''));
        $subtitle = trim((string)$request->post('subtitle', ''));
        $badge = trim((string)$request->post('badge', ''));
        $imageUrl = trim((string)$request->post('image_url', ''));
        $targetUrl = trim((string)$request->post('target_url', ''));

        if ($title === '' || mb_strlen($title) > 100) {
            throw new \InvalidArgumentException('广告标题为必填项，最多 100 个字符');
        }
        if (mb_strlen($subtitle) > 240) {
            throw new \InvalidArgumentException('广告说明最多 240 个字符');
        }
        if (mb_strlen($badge) > 40) {
            throw new \InvalidArgumentException('广告角标最多 40 个字符');
        }
        if ($imageUrl !== '' && !$this->isHttpUrl($imageUrl)) {
            throw new \InvalidArgumentException('广告图片必须是有效的 HTTPS/HTTP 地址');
        }
        if ($targetUrl !== '' && !$this->isAdTarget($targetUrl)) {
            throw new \InvalidArgumentException('跳转地址必须是 HTTPS/HTTP 地址或 linkx://article/{文章ID}');
        }

        return [
            'title' => $title,
            'subtitle' => $subtitle,
            'badge' => $badge,
            'image_url' => $imageUrl,
            'target_url' => $targetUrl,
            'sort' => max(0, min(9999, (int)$request->post('sort', 0))),
            'status' => (int)$request->post('status', 1) === 1 ? 1 : 0,
        ];
    }

    private function isHttpUrl(string $url): bool
    {
        if ($url === '' || filter_var($url, FILTER_VALIDATE_URL) === false) {
            return false;
        }
        $scheme = strtolower((string)parse_url($url, PHP_URL_SCHEME));
        return in_array($scheme, ['http', 'https'], true);
    }

    private function isAdTarget(string $target): bool
    {
        if ($this->isHttpUrl($target)) {
            return true;
        }
        return preg_match('#^linkx://article/[A-Za-z0-9_-]{1,100}$#', $target) === 1;
    }
}

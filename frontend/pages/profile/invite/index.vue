<template>
  <view class="page-container">
    <NavBar title="邀请好友" />

    <scroll-view v-if="status === 'ready'" class="invite-scroll" scroll-y>
      <view class="invite-content">
        <view class="invite-card">
          <view class="invite-card-heading">
            <view>
              <text class="invite-kicker">邀请好友加入 LINKX</text>
              <text class="invite-heading">分享您的专属邀请码或注册链接，邀请好友一起畅聊</text>
            </view>
            <image class="invite-brand" src="/static/icons/reference-user-plus-blue.png" mode="aspectFit" alt="邀请好友" />
          </view>

          <view class="code-panel">
            <view class="code-copy">
              <text class="code-label">我的邀请码</text>
              <text class="code">{{ info.invite_code || '—' }}</text>
            </view>
            <view class="invite-total"><text>{{ stats.total }}</text><text>累计邀请</text></view>
          </view>

          <view class="invite-actions">
            <button class="primary" @click="copy(info.invite_code, '邀请码')">复制邀请码</button>
            <button class="secondary" @click="copy(info.invite_link, '邀请链接')">复制邀请链接</button>
          </view>
          <view class="link-strip" @click="copy(info.invite_link, '邀请链接')">
            <view class="link-indicator" />
            <view class="link-copy"><text>专属注册链接</text><text>{{ inviteDomain }}</text></view>
            <text class="link-action">复制</text>
          </view>
        </view>

        <view class="report-section">
          <view class="section-heading">
            <view><text class="section-title">邀请数据</text><text class="section-subtitle">注册结果实时汇总</text></view>
            <text class="report-range">数据概览</text>
          </view>
          <view class="metric-grid">
            <view v-for="metric in metricItems" :key="metric.label" class="metric-card">
              <text class="metric-label">{{ metric.label }}</text>
              <view class="metric-value-row"><text class="metric-value">{{ metric.value }}</text><text class="metric-unit">{{ metric.unit }}</text></view>
              <text class="metric-note">{{ metric.note }}</text>
            </view>
          </view>

          <view class="trend-card">
            <view class="trend-heading"><view><text>近 7 日邀请趋势</text><text>每日成功注册人数</text></view><text>{{ stats.week }} 人</text></view>
            <view class="trend-chart" aria-label="近7日邀请趋势图">
              <view v-for="item in trend" :key="item.date" class="trend-column">
                <text class="trend-count">{{ item.count }}</text>
                <view class="trend-track"><view class="trend-fill" :style="{ height: trendHeight(item.count) }" /></view>
                <text class="trend-label">{{ item.label }}</text>
              </view>
            </view>
          </view>
        </view>

        <view class="records-section">
          <view class="section-heading">
            <view><text class="section-title">邀请记录</text><text class="section-subtitle">最近成功注册的好友</text></view>
            <text class="record-total">共 {{ stats.total }} 人</text>
          </view>
          <view v-if="records.length" class="record-list">
            <view v-for="record in records" :key="record.id" class="record-row">
              <view class="record-avatar">{{ recordInitial(record) }}</view>
              <view class="record-main">
                <view class="record-name-row"><text class="record-name">{{ record.nickname || 'LINKX 用户' }}</text><text class="record-status" :class="record.status">{{ record.status_label || '有效' }}</text></view>
                <text class="record-id">LINKX号：{{ record.registration_no_masked || '—' }}</text>
              </view>
              <text class="record-time">{{ formatRecordTime(record.created_at) }}</text>
            </view>
          </view>
          <view v-else class="record-empty">
            <view class="empty-symbol"><image src="/static/icons/users.png" mode="aspectFit" /></view>
            <text>还没有邀请记录</text>
            <text>复制邀请码给好友，成功注册后会显示在这里</text>
          </view>
        </view>

        <view class="invite-guide">
          <text class="guide-title">如何邀请</text>
          <view class="guide-steps">
            <view><text>1</text><text>分享邀请码或注册链接</text></view>
            <view><text>2</text><text>好友完成 LINKX 注册</text></view>
            <view><text>3</text><text>数据与记录自动更新</text></view>
          </view>
        </view>
      </view>
    </scroll-view>

    <view v-else-if="status === 'error'" class="invite-state"><view>!</view><text>邀请信息加载失败</text><button @click="loadInfo">重新加载</button></view>
    <view v-else class="invite-state"><view class="invite-loading" /><text>正在加载邀请数据...</text></view>
  </view>
</template>

<script setup>
import { computed, reactive, ref } from 'vue'
import { onLoad } from '@dcloudio/uni-app'
import { getInviteInfo } from '../../../api/user.js'
import NavBar from '../../../components/NavBar/index.vue'

const info = reactive({})
const status = ref('loading')
const stats = computed(() => ({
  total: Number(info.stats?.total ?? info.invited_count ?? 0),
  today: Number(info.stats?.today ?? 0),
  week: Number(info.stats?.week ?? 0),
  active: Number(info.stats?.active ?? info.invited_count ?? 0),
  activeRate: Number(info.stats?.active_rate ?? 0),
}))
const trend = computed(() => Array.isArray(info.trend) ? info.trend : [])
const records = computed(() => Array.isArray(info.records) ? info.records : [])
const inviteDomain = computed(() => {
  try { return new URL(info.invite_link || '').hostname || '注册链接已生成' }
  catch { return '注册链接已生成' }
})
const metricItems = computed(() => [
  { label: '累计邀请', value: stats.value.total, unit: '人', note: '全部成功注册' },
  { label: '今日新增', value: stats.value.today, unit: '人', note: '今日注册' },
  { label: '近 7 日', value: stats.value.week, unit: '人', note: '最近一周' },
  { label: '有效用户', value: stats.value.active, unit: '人', note: `有效率 ${stats.value.activeRate}%` },
])
const maxTrend = computed(() => Math.max(1, ...trend.value.map((item) => Number(item.count || 0))))

onLoad(loadInfo)

async function loadInfo() {
  status.value = 'loading'
  try {
    Object.assign(info, (await getInviteInfo()).data || {})
    status.value = 'ready'
  } catch {
    status.value = 'error'
  }
}

function trendHeight(count) {
  const value = Number(count || 0)
  if (value <= 0) return '6%'
  return `${Math.max(18, Math.round(value * 100 / maxTrend.value))}%`
}

function recordInitial(record) {
  return String(record?.nickname || 'L').slice(0, 1).toUpperCase()
}

function formatRecordTime(value) {
  const text = String(value || '')
  if (!text) return '—'
  const [date, time = ''] = text.replace('T', ' ').split(' ')
  const currentYear = String(new Date().getFullYear())
  const conciseDate = date.startsWith(currentYear) ? date.slice(5).replace('-', '/') : date.replaceAll('-', '/')
  return time ? `${conciseDate} ${time.slice(0, 5)}` : conciseDate
}

function copy(value, label) {
  if (!value) return
  uni.setClipboardData({ data: value, success: () => uni.showToast({ title: `${label}已复制`, icon: 'success' }) })
}
</script>

<style scoped>
.page-container { height: 100vh; height: 100dvh; display: flex; flex-direction: column; overflow: hidden; background: linear-gradient(180deg,#ebf3ff 0,#f4f8fd 42%,#f7fafc 100%); }
.invite-scroll { flex: 1; height: 0; min-height: 0; }
.invite-content { max-width:960px; margin:0 auto; padding:16px 16px calc(24px + env(safe-area-inset-bottom)); box-sizing:border-box; }
.invite-card,.report-section,.records-section,.invite-guide { border:1px solid #f1f5f9; border-radius:32px; background:#fff; box-shadow:0 25px 50px -12px rgba(15,23,42,.10); }
.invite-card { position:relative; overflow:hidden; padding:24px; box-sizing:border-box; }
.invite-card::before { display:none; }
.invite-card-heading { display:flex; align-items:center; flex-direction:column-reverse; text-align:center; }
.invite-kicker,.invite-heading { display:block; }.invite-kicker { margin-top:12px; color:#0f172a; font-size:16px; font-weight:600; line-height:24px; }.invite-heading { max-width:280px; margin-top:2px; color:#64748b; font-size:12px; font-weight:400; line-height:18px; }
.invite-brand { width:56px; height:56px; flex:0 0 56px; margin:0; padding:14px; border-radius:50%; background:#eff6ff; box-sizing:border-box; }
.code-panel { min-height:72px; margin-top:20px; padding:12px; display:flex; align-items:center; justify-content:space-between; border:1px solid #e2e8f0; border-radius:16px; background:#f8fafc; box-sizing:border-box; }
.code-label,.code { display:block; }.code-label { color:#94a3b8; font-size:11px; line-height:16px; }.code { margin-top:2px; color:#2563eb; font-family:var(--linkx-font-sans); font-size:24px; font-weight:600; letter-spacing:3px; line-height:30px; }
.invite-total { min-width:78px; padding-left:12px; border-left:1px solid #e2e8f0; text-align:center; }.invite-total text { display:block; }.invite-total text:first-child { color:#0f172a; font-size:20px; font-weight:600; line-height:26px; }.invite-total text:last-child { margin-top:1px; color:#94a3b8; font-size:10px; line-height:15px; }
.invite-actions { display:grid; grid-template-columns:1fr 1fr; gap:8px; margin-top:16px; }.primary,.secondary { height:40px; min-height:40px; margin:0; padding:10px 8px; border:0; border-radius:12px; box-sizing:border-box; font-size:12px; font-weight:600; line-height:20px; }.primary::after,.secondary::after { border:0; }.primary { color:#fff; background:#2563eb; box-shadow:0 4px 8px rgba(37,99,235,.20); }.secondary { border:0; color:#475569; background:#f1f5f9; }.primary:active,.secondary:active { transform:scale(.98); }
.link-strip { min-height:56px; margin-top:12px; padding:10px 12px; display:flex; align-items:center; border-radius:16px; background:#f8fafc; box-sizing:border-box; }.link-indicator { width:4px; height:28px; flex:0 0 4px; border-radius:999px; background:#2563eb; }.link-copy { flex:1; min-width:0; margin-left:10px; }.link-copy text { display:block; }.link-copy text:first-child { color:#475569; font-size:11px; line-height:16px; }.link-copy text:last-child { margin-top:1px; overflow:hidden; color:#94a3b8; font-size:10px; line-height:15px; text-overflow:ellipsis; white-space:nowrap; }.link-action { flex:0 0 auto; padding:6px 8px; color:#2563eb; font-size:11px; font-weight:600; }
.report-section,.records-section,.invite-guide { margin-top:16px; padding:24px; box-sizing:border-box; }
.section-heading { min-height: 66rpx; display: flex; align-items: flex-start; justify-content: space-between; }.section-title,.section-subtitle { display: block; }.section-title { color: var(--im-ink); font-size: 28rpx; font-weight: 550; }.section-subtitle { margin-top: 5rpx; color: var(--im-muted); font-size: 20rpx; }.report-range,.record-total { flex: 0 0 auto; padding: 7rpx 12rpx; border-radius: 999rpx; color: #315b9d; background: #eef4ff; font-size: 18rpx; }
.metric-grid { display:grid; grid-template-columns:repeat(2,minmax(0,1fr)); gap:8px; margin-top:12px; }.metric-card { min-height:82px; padding:12px; border:0; border-radius:16px; background:#f8fafc; box-sizing:border-box; }.metric-label { display:block; color:#94a3b8; font-size:11px; line-height:16px; }.metric-value-row { display:flex; align-items:baseline; margin-top:4px; }.metric-value { color:#0f172a; font-size:22px; font-weight:600; line-height:26px; }.metric-unit { margin-left:4px; color:#94a3b8; font-size:10px; }.metric-note { display:block; margin-top:3px; color:#94a3b8; font-size:10px; line-height:15px; }
.trend-card { margin-top: 14rpx; padding: 20rpx 18rpx 16rpx; border: 1rpx solid rgba(31,75,156,.075); border-radius: 24rpx; background: #fbfcff; }.trend-heading { display: flex; align-items: flex-start; justify-content: space-between; }.trend-heading view text { display: block; }.trend-heading view text:first-child { color: var(--im-ink); font-size: 23rpx; font-weight: 550; }.trend-heading view text:last-child { margin-top: 4rpx; color: var(--im-muted); font-size: 18rpx; }.trend-heading > text { color: var(--im-primary); font-size: 22rpx; font-weight: 550; }
.trend-chart { height: 190rpx; margin-top: 18rpx; display: flex; align-items: stretch; justify-content: space-between; gap: 9rpx; }.trend-column { min-width: 0; flex: 1; display: flex; align-items: center; flex-direction: column; }.trend-count { height: 25rpx; color: #7589a8; font-size: 16rpx; }.trend-track { width: 100%; max-width: 38rpx; flex: 1; display: flex; align-items: flex-end; overflow: hidden; border-radius: 999rpx; background: #edf2fa; }.trend-fill { width: 100%; min-height: 5rpx; border-radius: 999rpx; background: linear-gradient(180deg,#5aa4ff,#1747ff); transition: height .25s ease; }.trend-label { margin-top: 8rpx; color: var(--im-muted); font-size: 16rpx; white-space: nowrap; }
.record-list { margin-top:10px; overflow:hidden; }.record-row { min-height:64px; margin-bottom:8px; padding:12px; display:flex; align-items:center; border:0; border-radius:16px; background:#f8fafc; box-sizing:border-box; }.record-row:last-child { margin-bottom:0; }.record-avatar { width:36px; height:36px; flex:0 0 36px; display:flex; align-items:center; justify-content:center; border-radius:50%; color:#fff; background:#2563eb; font-size:13px; font-weight:600; }.record-main { flex:1; min-width:0; margin-left:12px; }.record-name-row { display:flex; align-items:center; gap:6px; }.record-name { min-width:0; overflow:hidden; color:#0f172a; font-size:13px; font-weight:600; line-height:19px; text-overflow:ellipsis; white-space:nowrap; }.record-status { flex:0 0 auto; padding:2px 6px; border-radius:999px; color:#047857; background:#d1fae5; font-size:9px; }.record-status.disabled { color:#a16207; background:#fef3c7; }.record-id { display:block; margin-top:1px; color:#94a3b8; font-size:10px; line-height:15px; }.record-time { flex:0 0 auto; margin-left:8px; color:#94a3b8; font-size:10px; white-space:nowrap; }
.record-empty { min-height: 230rpx; display: flex; align-items: center; justify-content: center; flex-direction: column; border-top: 1rpx solid var(--im-line); text-align: center; }.empty-symbol { width: 76rpx; height: 76rpx; display: flex; align-items: center; justify-content: center; border-radius: 25rpx; background: var(--im-primary-soft); }.empty-symbol image { width: 38rpx; height: 38rpx; opacity: .62; }.record-empty > text { margin-top: 13rpx; color: var(--im-ink-soft); font-size: 23rpx; }.record-empty > text:last-child { max-width: 430rpx; margin-top: 7rpx; color: var(--im-muted); font-size: 19rpx; line-height: 1.5; }
.guide-title { display: block; color: var(--im-ink); font-size: 26rpx; font-weight: 550; }.guide-steps { display: grid; grid-template-columns: repeat(3,minmax(0,1fr)); gap: 10rpx; margin-top: 16rpx; }.guide-steps > view { min-width: 0; min-height: 98rpx; padding: 14rpx; display: flex; align-items: flex-start; flex-direction: column; border-radius: 20rpx; background: #f7f9fd; box-sizing: border-box; }.guide-steps > view text:first-child { width: 34rpx; height: 34rpx; display: flex; align-items: center; justify-content: center; border-radius: 11rpx; color: #fff; background: var(--im-primary); font-size: 17rpx; }.guide-steps > view text:last-child { margin-top: 10rpx; color: var(--im-muted); font-size: 18rpx; line-height: 1.45; }
.invite-state { flex: 1; display: flex; align-items: center; justify-content: center; flex-direction: column; color: var(--im-muted); }.invite-state > view:first-child:not(.invite-loading) { width: 82rpx; height: 82rpx; display: flex; align-items: center; justify-content: center; border-radius: 27rpx; color: var(--im-primary); background: var(--im-primary-soft); font-size: 38rpx; }.invite-state text { margin-top: 18rpx; }.invite-state button { min-width: 120px; min-height: 44px; margin-top: 22rpx; border: 0; border-radius: 20rpx; color: #fff; background: var(--im-primary); line-height: 44px; }.invite-loading { width: 46rpx; height: 46rpx; border: 5rpx solid #dbe7fb; border-top-color: var(--im-primary); border-radius: 50%; animation: invite-spin .8s linear infinite; }@keyframes invite-spin { to { transform: rotate(360deg); } }
@media (min-width: 720px) { .invite-content { display: grid; grid-template-columns: .92fr 1.08fr; gap: 18px; padding-top: 16px; }.invite-card { grid-column: 1; }.report-section { grid-column: 2; grid-row: 1 / 3; margin-top: 0; }.records-section { grid-column: 1; margin-top: 0; }.invite-guide { grid-column: 1 / -1; margin-top: 0; }.metric-grid { grid-template-columns: repeat(4,minmax(0,1fr)); }.metric-card { padding: 14px; }.trend-chart { height: 128px; } }
@media (orientation: landscape) and (max-height: 500px) { .invite-content { max-width: none; display: block; padding: 8px 24px 24px; }.invite-card { height: 246px; padding: 18px 22px; display: grid; grid-template-columns: 1fr 1fr; grid-template-rows: 70px 100px 48px; gap: 6px 20px; box-sizing: border-box; }.invite-card-heading { grid-column: 1; grid-row: 1; }.invite-kicker { font-size: 10px; }.invite-heading { margin-top: 3px; font-size: 19px; white-space: nowrap; }.invite-brand { width: 42px; height: 42px; flex-basis: 42px; }.code-panel { grid-column: 1; grid-row: 2 / 4; min-height: 0; height: 142px; margin: 0; padding: 12px 16px; }.code-label { font-size: 12px; }.code { margin-top: 4px; font-size: 30px; letter-spacing: 4px; }.invite-total { min-width: 70px; padding-left: 12px; }.invite-total text:first-child { font-size: 24px; }.invite-total text:last-child { font-size: 11px; }.invite-actions { grid-column: 2; grid-row: 1 / 3; align-self: center; grid-template-columns: 1fr; gap: 8px; margin: 0; }.primary,.secondary { height: 46px; min-height: 46px; font-size: 14px; line-height: 46px; }.link-strip { grid-column: 2; grid-row: 3; min-height: 46px; height: 46px; margin: 0; padding: 3px 10px; }.link-copy { margin-left: 8px; }.link-copy text:first-child { font-size: 12px; }.link-copy text:last-child { margin-top: 1px; font-size: 10px; }.link-action { padding: 4px 7px; font-size: 12px; }.report-section,.records-section,.invite-guide { margin-top: 12px; }.metric-grid { grid-template-columns: repeat(4,minmax(0,1fr)); }.metric-card { min-height: 100px; }.trend-chart { height: 120px; } }
@media (max-width: 340px) { .invite-content { padding-right: 18rpx; padding-left: 18rpx; }.invite-heading { font-size: 27rpx; }.code { font-size: 36rpx; letter-spacing: 4rpx; }.invite-actions { grid-template-columns: 1fr; }.guide-steps { grid-template-columns: 1fr; }.guide-steps > view { min-height: 70rpx; flex-direction: row; align-items: center; }.guide-steps > view text:last-child { margin: 0 0 0 10rpx; }.record-time { display: none; } }
</style>

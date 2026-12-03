<template>
  <view class="empty-state">
    <view class="empty-visual">
      <view class="empty-orbit orbit-one" />
      <view class="empty-orbit orbit-two" />
      <image class="empty-logo" src="/static/images/linkx-mark.png" mode="aspectFit" alt="LINKX" />
    </view>
    <text class="empty-text">{{ text }}</text>
    <text v-if="hint" class="empty-hint">{{ hint }}</text>
  </view>
</template>

<script setup>
defineProps({
  text: { type: String, default: '暂无数据' },
  hint: { type: String, default: '连接正在发生，新的消息会出现在这里' },
})
</script>

<style scoped>
.empty-state {
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  padding: 150rpx 32rpx;
}

.empty-visual {
  position: relative;
  width: 156rpx;
  height: 156rpx;
  display: flex;
  align-items: center;
  justify-content: center;
  margin-bottom: 30rpx;
}

.empty-orbit {
  position: absolute;
  border: 1rpx solid rgba(23,71,255,.22);
  border-radius: 50%;
}

.orbit-one { inset: 0; animation: empty-spin 9s linear infinite; }
.orbit-two { inset: 22rpx; border-style: dashed; animation: empty-spin 7s linear infinite reverse; }

.empty-logo {
  position: relative;
  z-index: 1;
  width: 96rpx;
  height: 96rpx;
  padding: 10rpx;
  border: 1rpx solid rgba(23,71,255,.10);
  border-radius: 32rpx;
  background: rgba(255,255,255,.76);
  box-shadow: 0 20rpx 44rpx rgba(7,38,112,.15);
}

.empty-text {
  color: var(--im-ink);
  font-size: 30rpx;
  font-weight: 500;
}

.empty-hint {
  margin-top: 12rpx;
  color: var(--im-muted);
  font-size: 23rpx;
}

@keyframes empty-spin {
  to { transform: rotate(360deg); }
}

@media (orientation: landscape) and (max-height: 500px) {
  .empty-state { padding: 26px 20px; }
  .empty-visual { width: 80px; height: 80px; margin-bottom: 12px; }
  .orbit-two { inset: 11px; }
  .empty-logo { width: 48px; height: 48px; padding: 5px; border-radius: 15px; box-shadow: 0 10px 22px rgba(7,38,112,.15); }
  .empty-text { font-size: 18px; }
  .empty-hint { margin-top: 6px; font-size: 13px; }
}
</style>

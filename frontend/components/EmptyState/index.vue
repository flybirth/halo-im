<template>
  <view class="empty-state">
    <view class="empty-visual">
      <image class="empty-logo" src="/static/images/linkx-mark.png" mode="aspectFit" alt="Halo" />
    </view>
    <text class="empty-text">{{ text }}</text>
    <text v-if="hint" class="empty-hint">{{ hint }}</text>
  </view>
</template>

<script setup>
defineProps({
  text: { type: String, default: '暂无数据' },
  hint: { type: String, default: '还没有新消息，点右上角开始聊天' },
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
  width: 120rpx;
  height: 120rpx;
  display: flex;
  align-items: center;
  justify-content: center;
  margin-bottom: 20rpx;
}

.empty-logo {
  position: relative;
  z-index: 1;
  width: 88rpx;
  height: 88rpx;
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

@media (orientation: landscape) and (max-height: 500px) {
  .empty-state { padding: 26px 20px; }
  .empty-visual { width: 64px; height: 64px; margin-bottom: 12px; }
  .empty-logo { width: 48px; height: 48px; }
  .empty-text { font-size: 16px; }
  .empty-hint { margin-top: 6px; font-size: 13px; }
}
</style>

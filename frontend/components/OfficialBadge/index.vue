<template>
  <view class="official-badge" :class="{ compact, 'icon-only': iconOnly }" aria-label="LINKX 官方客服认证">
    <text class="official-check">✓</text>
    <text v-if="!iconOnly" class="official-label">官方客服</text>
  </view>
</template>

<script setup>
defineProps({
  compact: { type: Boolean, default: false },
  iconOnly: { type: Boolean, default: false },
})
</script>

<style scoped>
.official-badge {
  flex: 0 0 auto;
  display: inline-flex;
  align-items: center;
  gap: 6rpx;
  padding: 5rpx 11rpx 5rpx 7rpx;
  border: 1rpx solid rgba(23,71,255,.14);
  border-radius: 999rpx;
  color: #123cc8;
  background: #edf3ff;
  font-size: 19rpx;
  font-weight: 600;
  line-height: 1;
  white-space: nowrap;
}

.official-check {
  width: 23rpx;
  height: 23rpx;
  display: inline-flex;
  align-items: center;
  justify-content: center;
  border-radius: 50%;
  color: #fff;
  background: #1747ff;
  font-size: 15rpx;
  line-height: 23rpx;
  text-align: center;
}

.official-badge.compact {
  gap: 4rpx;
  padding: 4rpx 8rpx 4rpx 5rpx;
  font-size: 17rpx;
}

.official-badge.compact .official-check {
  width: 20rpx;
  height: 20rpx;
  font-size: 13rpx;
  line-height: 20rpx;
}

.official-badge.icon-only {
  padding: 0;
  border: 0;
  background: transparent;
}

.official-badge.icon-only .official-check {
  width: 19rpx;
  height: 19rpx;
  box-shadow: none;
  font-size: 12rpx;
  line-height: 19rpx;
}
</style>

<template>
  <view
    class="avatar-wrapper"
    :class="{ 'is-official-service': isOfficialService }"
    :style="{
      width: size + 'rpx',
      height: size + 'rpx',
      borderRadius: round ? '50%' : '16rpx',
    }"
  >
    <image
      v-if="displaySrc"
      class="avatar-img"
      :src="displaySrc"
      :style="{ width: size + 'rpx', height: size + 'rpx', borderRadius: round ? '50%' : '16rpx' }"
      mode="aspectFill"
    />
    <view
      v-else
      class="avatar-default"
      :style="{
        width: size + 'rpx',
        height: size + 'rpx',
        borderRadius: round ? '50%' : '16rpx',
        fontSize: (size * 0.4) + 'rpx',
      }"
    >
      <text class="avatar-text">{{ initial }}</text>
    </view>
    <view v-if="isOfficialService" class="official-avatar-badge" aria-label="官方客服认证">✓</view>
  </view>
</template>

<script setup>
import { computed } from 'vue'
import { isOfficialCustomerService } from '../../utils/storage.js'
import config from '../../config/index.js'

const props = defineProps({
  src: { type: String, default: '' },
  name: { type: String, default: '' },
  size: { type: Number, default: 80 },
  round: { type: Boolean, default: true },
  userId: { type: String, default: '' },
  official: { type: Boolean, default: false },
})

const isOfficialService = computed(() => props.official || isOfficialCustomerService(props.userId))
const displaySrc = computed(() => (
  isOfficialService.value ? '/static/images/linkx-app-icon.png' : config.resolveMediaUrl(props.src)
))

const initial = computed(() => {
  if (!props.name) return '?'
  return props.name.charAt(0).toUpperCase()
})
</script>

<style scoped>
.avatar-wrapper {
  position: relative;
  flex-shrink: 0;
  background: transparent;
  box-shadow: 0 12rpx 30rpx rgba(39,48,82,.11);
  overflow: visible;
}

.avatar-img {
  display: block;
  overflow: hidden;
  transition: transform .28s ease;
}

.avatar-wrapper.is-official-service {
  box-shadow: 0 0 0 2rpx rgba(23,71,255,.14), 0 12rpx 30rpx rgba(23,71,255,.16);
}

.official-avatar-badge {
  position: absolute;
  z-index: 3;
  right: -4rpx;
  bottom: -3rpx;
  width: 28%;
  min-width: 18rpx;
  height: 28%;
  min-height: 18rpx;
  display: flex;
  align-items: center;
  justify-content: center;
  border: 3rpx solid #fff;
  border-radius: 50%;
  color: #fff;
  background: #1747ff;
  box-sizing: content-box;
  font-size: 16rpx;
  font-weight: 600;
  line-height: 1;
}

.avatar-default {
  position: relative;
  overflow: hidden;
  background:
    radial-gradient(circle at 76% 20%, rgba(255,255,255,.32), transparent 26%),
    linear-gradient(145deg, #0b2dd1 0%, #1747ff 54%, #63b6ff 100%);
  display: flex;
  justify-content: center;
  align-items: center;
}

.avatar-default::after {
  position: absolute;
  right: -18%;
  bottom: -34%;
  width: 70%;
  height: 70%;
  border: 1rpx solid rgba(255,255,255,.2);
  border-radius: 50%;
  box-shadow: 0 0 0 12rpx rgba(255,255,255,.055);
  content: '';
}

.avatar-text {
  position: relative;
  z-index: 1;
  color: #ffffff;
  font-family: var(--linkx-font-display);
  font-weight: 600;
}
</style>

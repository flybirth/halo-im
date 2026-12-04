<template>
  <view
    class="nav-bar"
    :class="[`nav-bar--${variant}`, `nav-bar--align-${align}`, { 'nav-bar--no-back': !showBack, 'nav-bar--labeled-back': showBack && backLabel }]"
    :style="{ '--nav-status-bar-height': statusBarHeight + 'px' }"
  >
    <view class="nav-content">
      <view class="nav-left">
        <button
          v-if="showBack"
          class="back-button"
          aria-label="返回"
          @click="goBack"
        >
          <image class="back-icon" src="/static/icons/reference-chevron-left.png" mode="aspectFit" />
          <text v-if="backLabel" class="back-label">{{ backLabel }}</text>
        </button>
        <slot v-else name="left"></slot>
      </view>
      <slot name="title">
        <text class="nav-title text-ellipsis">{{ title }}</text>
      </slot>
      <view class="nav-right">
        <slot name="right"></slot>
      </view>
    </view>
  </view>
</template>

<script setup>
const props = defineProps({
  title: { type: String, default: '' },
  showBack: { type: Boolean, default: true },
  variant: { type: String, default: 'compact' },
  align: { type: String, default: 'center' },
  backLabel: { type: String, default: '' },
})

const statusBarHeight = uni.getSystemInfoSync().statusBarHeight || 0

function goBack() {
  uni.navigateBack({
    fail: () => uni.switchTab({
      url: '/pages/conversation/list/index',
      success: () => {
        // #ifdef APP-PLUS
        setTimeout(() => {
          try {
            if (typeof uni.showTabBar === 'function') uni.showTabBar({ animation: false })
          } catch {}
        }, 80)
        // #endif
      },
    }),
  })
}
</script>

<style scoped>
.nav-bar {
  --nav-status-bar-height: 0px;
  position: relative;
  z-index: 30;
  padding-top: max(env(safe-area-inset-top), var(--nav-status-bar-height));
  border-bottom: 1px solid #f1f5f9;
  color: #0f172a;
  background: rgba(255, 255, 255, .95);
  box-shadow: none;
  backdrop-filter: blur(16px);
  -webkit-backdrop-filter: blur(16px);
}

.nav-content {
  --nav-title-side-guard: 56px;
  position: relative;
  display: flex;
  align-items: center;
  justify-content: space-between;
  min-height: 56px;
  padding: 0 12px;
  box-sizing: border-box;
}

.nav-bar--primary {
  border-bottom: 0;
  color: #fff;
  background: #0068FF;
  backdrop-filter: none;
  -webkit-backdrop-filter: none;
}

.nav-bar--primary .nav-title,
.nav-bar--primary .back-button,
.nav-bar--primary .back-label {
  color: #fff;
}

.nav-bar--primary .back-icon,
.nav-bar--primary .nav-add-icon,
.nav-bar--primary :deep(image) {
  filter: brightness(0) invert(1);
}

.nav-bar--primary .back-button:active {
  background: rgba(255, 255, 255, .16);
}

.nav-bar--primary .nav-content {
  --nav-title-side-guard: 76px;
  min-height: 64px;
  padding: 8px 16px 0;
}

.nav-bar--profile {
  border-bottom: 0;
  background: rgba(255, 255, 255, .7);
}

.nav-bar--profile .nav-content {
  min-height: 56px;
  padding: 8px 16px 0;
}

.nav-bar--profile .nav-left,
.nav-bar--profile .nav-right {
  min-height: 48px;
}

.nav-bar :deep(.nav-content:has(.chat-header-actions)) {
  --nav-title-side-guard: 140px;
}

.nav-left,
.nav-right {
  position: relative;
  z-index: 1;
  width: 56px;
  min-width: 56px;
  min-height: 56px;
  display: flex;
  align-items: center;
}

.nav-bar--primary .nav-left,
.nav-bar--primary .nav-right {
  width: 76px;
  min-width: 76px;
  min-height: 56px;
}

.nav-bar--labeled-back .nav-left {
  width: 76px;
  min-width: 76px;
}

.nav-bar--align-start.nav-bar--no-back .nav-left {
  display: none;
}

.nav-right {
  justify-content: flex-end;
}

.back-button {
  min-width: 44px;
  min-height: 44px;
  width: 44px;
  height: 44px;
  margin: 0 0 0 -4px;
  padding: 8px;
  display: flex;
  align-items: center;
  justify-content: center;
  border: 0;
  border-radius: 50%;
  color: #334155;
  background: transparent;
  transition: color .12s ease, background-color .12s ease;
}

.back-button::after {
  border: 0;
}

.back-button:active {
  background: #F0F2F5;
}

.back-icon {
  width: 24px;
  height: 24px;
  display: block;
}

.nav-bar--labeled-back .back-button {
  width: auto;
  padding: 8px 6px;
  gap: 2px;
}

.nav-bar--labeled-back .back-icon { width: 20px; height: 20px; }
.back-label { color: #334155; font-size: 14px; font-weight: 600; line-height: 20px; }

.nav-title {
  position: absolute;
  left: 50%;
  width: max-content;
  max-width: calc(100% - (2 * var(--nav-title-side-guard)));
  overflow: hidden;
  transform: translateX(-50%);
  pointer-events: none;
  text-align: center;
  text-overflow: ellipsis;
  white-space: nowrap;
  color: #1A1A1A;
  font-family: var(--linkx-font-sans);
  font-size: 17px;
  font-weight: 600;
  line-height: 22px;
}

.nav-bar--primary .nav-title {
  font-size: 17px;
  line-height: 22px;
}

.nav-bar--align-start .nav-title {
  position: static;
  max-width: calc(100% - 52px);
  margin-right: auto;
  transform: none;
  pointer-events: auto;
  text-align: left;
}

@media (orientation: landscape) and (max-height: 500px) {
  .nav-bar { --nav-status-bar-height: 0px!important; }
  .nav-content { --nav-title-side-guard: 56px; min-height: 50px; padding: 0 12px; }
  .nav-bar--primary .nav-content { --nav-title-side-guard: 76px; min-height: 50px; padding-top: 0; }
  .nav-bar :deep(.nav-content:has(.chat-header-actions)) { --nav-title-side-guard: 152px; }
  .nav-left,
  .nav-right { width: 56px; min-width: 56px; min-height: 50px; }
  .nav-bar--primary .nav-left,
  .nav-bar--primary .nav-right { width: 76px; min-width: 76px; min-height: 50px; }
  .back-icon { width: 24px; height: 24px; }
}
</style>

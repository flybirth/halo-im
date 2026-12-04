<template>
  <view
    class="attachment-upload-progress"
    role="progressbar"
    aria-label="附件上传进度"
    :aria-valuenow="normalizedProgress"
    aria-valuemin="0"
    aria-valuemax="100"
  >
    <view class="attachment-upload-ring" :style="ringStyle">
      <view class="attachment-upload-ring-inner">
        <text class="attachment-upload-value">{{ normalizedProgress }}%</text>
      </view>
    </view>
  </view>
</template>

<script setup>
import { computed } from 'vue'

const props = defineProps({
  progress: {
    type: Number,
    default: 0,
  },
})

const normalizedProgress = computed(() => {
  const value = Number(props.progress)
  if (!Number.isFinite(value)) return 0
  return Math.max(0, Math.min(100, Math.round(value)))
})

const ringStyle = computed(() => ({
  background: `conic-gradient(#fff ${Math.max(2, normalizedProgress.value * 3.6)}deg, rgba(255,255,255,.24) 0deg)`,
}))
</script>

<style scoped>
.attachment-upload-progress {
  position: absolute;
  inset: 0;
  z-index: 4;
  display: flex;
  align-items: center;
  justify-content: center;
  border-radius: inherit;
  background: rgba(4, 10, 24, .34);
}

.attachment-upload-ring {
  width: 52px;
  height: 52px;
  display: flex;
  align-items: center;
  justify-content: center;
  border-radius: 50%;
  box-shadow: 0 4px 18px rgba(0, 0, 0, .24);
}

.attachment-upload-ring-inner {
  width: 42px;
  height: 42px;
  display: flex;
  align-items: center;
  justify-content: center;
  border-radius: 50%;
  background: rgba(9, 17, 36, .82);
}

.attachment-upload-value {
  color: #fff;
  font-size: 11px;
  font-weight: 600;
  line-height: 1;
}
</style>

<template>
  <view class="video-message-preview" role="button" aria-label="播放视频" @tap.stop="emitPlay">
    <image v-if="poster" class="video-message-poster" :src="poster" mode="aspectFill" lazy-load />
    <view v-else class="video-message-placeholder">
      <image src="/static/icons/video.png" mode="aspectFit" aria-hidden="true" />
    </view>
    <view class="video-message-shade"></view>
    <view class="video-message-play" aria-hidden="true">
      <image src="/static/icons/play.png" mode="aspectFit" />
    </view>
    <text v-if="duration" class="video-message-duration">{{ duration }}</text>
  </view>
</template>

<script setup>
defineProps({
  poster: { type: String, default: '' },
  duration: { type: String, default: '' },
})

const emit = defineEmits(['play'])

function emitPlay() {
  emit('play')
}
</script>

<style scoped>
.video-message-preview {
  position: relative;
  width: 420rpx;
  max-width: 62vw;
  height: 300rpx;
  overflow: hidden;
  border-radius: 18rpx;
  background: #101319;
  box-sizing: border-box;
}

.video-message-poster,
.video-message-placeholder,
.video-message-shade {
  position: absolute;
  inset: 0;
  width: 100%;
  height: 100%;
}

.video-message-placeholder {
  display: flex;
  align-items: center;
  justify-content: center;
  background: #161c27;
}

.video-message-placeholder image {
  width: 64rpx;
  height: 64rpx;
  filter: brightness(0) invert(1);
  opacity: .42;
}

.video-message-shade { background: rgba(0, 0, 0, .12); }

.video-message-play {
  position: absolute;
  top: 50%;
  left: 50%;
  width: 82rpx;
  height: 82rpx;
  display: flex;
  align-items: center;
  justify-content: center;
  border: 2rpx solid rgba(255,255,255,.86);
  border-radius: 50%;
  background: rgba(0,0,0,.34);
  transform: translate(-50%, -50%);
  box-sizing: border-box;
}

.video-message-play image {
  width: 42rpx;
  height: 42rpx;
  margin-left: 4rpx;
  filter: brightness(0) invert(1);
}

.video-message-duration {
  position: absolute;
  right: 12rpx;
  bottom: 10rpx;
  padding: 3rpx 8rpx;
  border-radius: 6rpx;
  color: #fff;
  background: rgba(0,0,0,.54);
  font-size: 21rpx;
  line-height: 1.35;
  font-variant-numeric: tabular-nums;
}
</style>

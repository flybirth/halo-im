<template>
  <view v-if="signedIn" class="wallet-page">
    <view class="wallet-page-nav"><NavBar title="我的积分" /></view>
    <PointsWallet />
  </view>
</template>

<script setup>
import { ref } from 'vue'
import { onLoad } from '@dcloudio/uni-app'
import PointsWallet from '@/components/PointsWallet.vue'
import NavBar from '@/components/NavBar/index.vue'
import { isLoggedIn } from '@/utils/storage.js'

const signedIn = ref(false)
onLoad(() => {
  signedIn.value = isLoggedIn()
  if (!signedIn.value) uni.reLaunch({ url: '/pages/login/index' })
})
</script>

<style scoped>
.wallet-page{min-height:100vh;min-height:100dvh;background:#f4f7fb}
.wallet-page-nav{position:sticky;top:0;z-index:30}
</style>

<template>
  <view class="article-page">
    <NavBar title="资讯详情" />
    <scroll-view class="article-scroll" scroll-y><article class="article-card">
      <view class="article-header"><text class="article-category">{{ article.category }}</text><image src="/static/icons/reference-square-pen.png" mode="aspectFit" /></view>
      <view class="article-content">
        <text class="article-title">{{ article.title }}</text>
        <view class="article-meta"><view><image src="/static/icons/reference-calendar-blue.png" mode="aspectFit" /><text>{{ article.date }}</text></view><view><image src="/static/icons/reference-clock-blue.png" mode="aspectFit" /><text>{{ article.readTime }}</text></view></view>
        <text class="article-summary">{{ article.summary }}</text>
        <view class="article-body"><text v-for="(paragraph, index) in article.paragraphs" :key="index">{{ paragraph }}</text></view>
      </view>
      <view class="article-footer"><view><image src="/static/icons/reference-shield-blue.png" mode="aspectFit" /><view><text>LINKX 官方资讯</text><text>信息仅用于平台功能说明，请以实际服务状态为准</text></view></view><button @click="closeArticle">关闭阅读</button></view>
    </article></scroll-view>
  </view>
</template>

<script setup>
import { ref } from 'vue'
import { onLoad } from '@dcloudio/uni-app'
import NavBar from '../../../components/NavBar/index.vue'
import { getDiscoverArticle } from '../../../config/discover.js'

const article = ref(getDiscoverArticle(''))
onLoad((query) => { article.value = getDiscoverArticle(query.id || '') })
function closeArticle() { uni.navigateBack({ fail: () => uni.switchTab({ url: '/pages/discover/index/index' }) }) }
</script>

<style scoped>
.article-page{height:100vh;height:100dvh;display:flex;flex-direction:column;overflow:hidden;background:#edf5ff}.article-scroll{flex:1;min-height:0}.article-card{width:calc(100% - 32px);max-width:680px;margin:20px auto calc(24px + env(safe-area-inset-bottom));display:block;overflow:hidden;border:1px solid #e2e8f0;border-radius:32px;background:#fff;box-shadow:0 24px 56px rgba(15,23,42,.1);box-sizing:border-box}.article-header{height:54px;padding:0 18px;display:flex;align-items:center;justify-content:space-between;border-bottom:1px solid #f1f5f9;background:#fff}.article-category{padding:4px 9px;border-radius:999px;color:#2563eb;background:#eff6ff;font-size:10px;font-weight:600}.article-header image{width:20px;height:20px;opacity:.55}.article-content{padding:22px}.article-title{display:block;color:#0f172a;font-size:20px;font-weight:600;line-height:1.4;letter-spacing:-.02em}.article-meta{margin-top:12px;padding-bottom:14px;display:flex;align-items:center;gap:16px;border-bottom:1px solid #f1f5f9}.article-meta>view{display:flex;align-items:center;gap:5px;color:#94a3b8}.article-meta image{width:14px;height:14px}.article-meta text{font-size:10px}.article-summary{display:block;margin-top:17px;padding:14px 16px;border-left:3px solid #2563eb;border-radius:0 14px 14px 0;color:#334155;background:#f8fafc;font-size:13px;font-weight:600;line-height:1.7}.article-body{margin-top:18px}.article-body text{display:block;margin-bottom:15px;color:#475569;font-size:13px;line-height:1.85}.article-body text:last-child{margin-bottom:0}
.article-footer{min-height:78px;padding:13px 16px;display:flex;align-items:center;justify-content:space-between;gap:12px;border-top:1px solid #f1f5f9;background:#f8fafc;box-sizing:border-box}.article-footer>view{min-width:0;display:flex;align-items:center}.article-footer>view>image{width:20px;height:20px;flex:0 0 20px;padding:9px;border-radius:13px;background:#eff6ff}.article-footer>view>view{min-width:0;margin-left:10px}.article-footer>view>view text{display:block}.article-footer>view>view text:first-child{color:#334155;font-size:11px;font-weight:700}.article-footer>view>view text:last-child{margin-top:2px;color:#94a3b8;font-size:8px;line-height:13px}.article-footer button{height:38px;min-height:38px;flex:0 0 auto;margin:0;padding:0 13px;border:0;border-radius:999px;color:#fff;background:#2563eb;font-size:10px;font-weight:600;line-height:38px}.article-footer button::after{border:0}
@media(max-width:340px){.article-card{width:calc(100% - 20px);margin-top:10px;border-radius:26px}.article-content{padding:18px 16px}.article-title{font-size:18px}.article-footer>view>view text:last-child{display:none}}
@media(orientation:landscape) and (max-height:500px){.article-card{max-width:920px;margin:8px auto 14px}.article-content{padding:16px 22px}.article-title{font-size:18px}.article-summary{margin-top:12px;padding:9px 13px}.article-body{margin-top:12px;display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:0 22px}.article-body text{margin-bottom:9px;font-size:12px}.article-footer{min-height:60px}.article-header{height:46px}}
</style>

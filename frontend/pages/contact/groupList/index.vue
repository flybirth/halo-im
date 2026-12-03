<template>
  <view class="group-list-page">
    <NavBar title="群聊与频道" back-label="返回" />

    <view class="search-section">
      <view class="search-field">
        <image class="search-icon" src="/static/icons/reference-search.png" mode="aspectFit" />
        <input v-model="keyword" class="search-input" placeholder="搜索群名称" confirm-type="search" />
        <button v-if="keyword" class="search-clear" aria-label="清除搜索" @click="keyword = ''">×</button>
      </view>
    </view>

    <scroll-view class="group-list" scroll-y>
      <view class="group-list-content">
        <view class="section-heading">
          <text>{{ keyword.trim() ? '搜索结果' : '我的群组' }}</text>
          <text>{{ filteredGroups.length }}</text>
        </view>

        <view
          v-for="group in filteredGroups"
          :key="group.groupID"
          class="group-item"
          hover-class="group-item-hover"
          hover-stay-time="80"
          @click="goGroupCard(group)"
        >
          <MyAvatar :src="group.faceURL" :name="group.groupName" :size="88" :round="false" />
          <view class="group-info">
            <text class="group-name text-ellipsis">{{ group.groupName }}</text>
            <text class="group-count text-ellipsis">{{ group.memberCount || 0 }} 位成员</text>
          </view>
          <image class="group-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
        </view>

        <view v-if="filteredGroups.length === 0" class="empty-wrap">
          <EmptyState
            :text="keyword ? '未找到匹配群组' : '暂未加入任何群组'"
            :hint="keyword ? '换个群名称试试' : '通过群邀请码加入新的群聊'"
          />
        </view>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { computed, ref } from 'vue'
import { storeToRefs } from 'pinia'
import { useContactStore } from '../../../store/contact.js'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'
import EmptyState from '../../../components/EmptyState/index.vue'

const contactStore = useContactStore()
const { groupList } = storeToRefs(contactStore)
const keyword = ref('')
const filteredGroups = computed(() => {
  const value = keyword.value.trim().toLocaleLowerCase()
  if (!value) return groupList.value
  return groupList.value.filter((group) => [group.groupName, group.groupID].some((item) => String(item || '').toLocaleLowerCase().includes(value)))
})

function goGroupCard(group) {
  uni.navigateTo({ url: `/pages/common/groupCard/index?group_id=${group.groupID}` })
}
</script>

<style scoped>
.group-list-page {
  display: flex;
  flex-direction: column;
  height: 100vh;
  height: 100dvh;
  overflow: hidden;
  color: var(--im-ink);
  background: #fff;
}

.search-section { padding: 8px 16px; }
.search-field { height: 36px; padding: 0 16px; display: flex; align-items: center; gap: 8px; border-radius: 999px; background: rgba(241, 245, 249, .9); box-sizing: border-box; }
.search-icon { flex: 0 0 auto; width: 16px; height: 16px; }
.search-input { flex: 1; min-width: 0; height: 36px; padding: 0; color: #1e293b; font-family: var(--linkx-font-sans); font-size: 14px; line-height: 36px; }
.search-clear { width: 32px; min-width: 32px; height: 32px; min-height: 32px; margin: 0 -10px 0 0; padding: 0; border: 0; border-radius: 50%; color: #94a3b8; background: transparent; font-size: 20px; line-height: 32px; }
.search-clear::after { border: 0; }

.group-list { flex: 1; min-height: 0; }
.group-list :deep(.uni-scroll-view-content) { padding-bottom: calc(32px + env(safe-area-inset-bottom)); box-sizing: border-box; }
.group-list-content { padding: 0 16px 32px; }
.section-heading { height: 30px; padding: 6px 8px 0; display: flex; align-items: center; justify-content: space-between; color: #94a3b8; font-size: 11px; font-weight: 600; letter-spacing: .06em; line-height: 16px; text-transform: uppercase; box-sizing: border-box; }

.group-item { min-height: 64px; padding: 10px; display: flex; align-items: center; gap: 14px; border-radius: 16px; box-sizing: border-box; transition: background-color .15s ease, transform .15s ease; }
.group-item-hover { background: #f8fafc; transform: scale(.99); }
.group-item :deep(.avatar-wrapper), .group-item :deep(.avatar-img), .group-item :deep(.avatar-default) { width: 44px !important; height: 44px !important; border-radius: 16px !important; box-shadow: 0 1px 2px rgba(15, 23, 42, .08) !important; }
.group-info { flex: 1; min-width: 0; }
.group-name { display: block; color: #0f172a; font-size: 15px; font-weight: 600; line-height: 20px; }
.group-count { display: block; margin-top: 2px; color: #94a3b8; font-size: 12px; line-height: 17px; }
.group-arrow { flex: 0 0 auto; width: 16px; height: 16px; }
.empty-wrap :deep(.empty-state) { padding: 76px 20px; }
</style>

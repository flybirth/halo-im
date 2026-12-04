<template>
  <view class="contact-page">
    <NavBar title="通讯录" :showBack="false" variant="primary" align="start">
      <template #right>
        <button class="add-icon" aria-label="添加联系人" @click="goAddContact">
          <image class="nav-add-icon" src="/static/icons/reference-user-plus.png" mode="aspectFit" />
        </button>
      </template>
    </NavBar>

    <scroll-view class="contact-scroll" scroll-y>
      <view class="search-section">
        <view class="search-field">
          <image class="search-icon" src="/static/icons/reference-search.png" mode="aspectFit" />
          <input
            v-model="searchKeyword"
            class="search-input"
            type="text"
            confirm-type="search"
            placeholder="搜索好友、群组"
            placeholder-class="search-placeholder"
          />
        </view>
      </view>

      <view class="quick-actions">
        <view class="quick-action" hover-class="quick-action-hover" hover-stay-time="80" @click="goApplicationList('friend')">
          <view class="quick-icon quick-icon-friend"><image src="/static/icons/reference-user-plus-white.png" mode="aspectFit" /></view>
          <view class="quick-copy">
            <view class="quick-title-row">
              <text class="quick-title">新的好友</text>
              <text v-if="newFriendApplicationCount > 0" class="quick-badge">{{ displayCount(newFriendApplicationCount) }}</text>
            </view>
            <text class="quick-description">处理好友请求</text>
          </view>
          <image class="quick-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
        </view>

        <view class="quick-action" hover-class="quick-action-hover" hover-stay-time="80" @click="goApplicationList('group')">
          <view class="quick-icon quick-icon-request"><image src="/static/icons/reference-clock-white.png" mode="aspectFit" /></view>
          <view class="quick-copy">
            <view class="quick-title-row">
              <text class="quick-title">入群申请</text>
              <text v-if="newGroupApplicationCount > 0" class="quick-badge">{{ displayCount(newGroupApplicationCount) }}</text>
            </view>
            <text class="quick-description">处理入群申请</text>
          </view>
          <image class="quick-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
        </view>

        <view class="quick-action" hover-class="quick-action-hover" hover-stay-time="80" @click="goGroupList">
          <view class="quick-icon quick-icon-group"><image src="/static/icons/reference-users-white.png" mode="aspectFit" /></view>
          <view class="quick-copy">
            <text class="quick-title">群聊</text>
            <text class="quick-description">已加入 {{ groupList.length }} 个群</text>
          </view>
          <image class="quick-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
        </view>

        <view class="quick-action" hover-class="quick-action-hover" hover-stay-time="80" @click="goPhoneContacts">
          <view class="quick-icon quick-icon-phone"><image src="/static/icons/reference-phone.png" mode="aspectFit" /></view>
          <view class="quick-copy">
            <text class="quick-title">手机通讯录</text>
            <text class="quick-description">邀请手机联系人加入 Halo</text>
          </view>
          <image class="quick-arrow" src="/static/icons/reference-chevron-right.png" mode="aspectFit" />
        </view>
      </view>

      <view class="section-divider" />

      <view class="contacts-section">
        <view class="section-heading">
          <text>{{ searchKeyword.trim() ? '搜索结果' : '我的好友' }}</text>
          <text>{{ filteredFriendList.length }}</text>
        </view>

        <view
          v-for="friend in filteredFriendList"
          :key="friend.friendUserID || friend.userID"
          class="friend-item"
          hover-class="friend-item-hover"
          hover-stay-time="80"
          @click="goUserCard(friend)"
        >
          <MyAvatar
            :src="friend.faceURL"
            :name="friend.remark || friend.nickname || friend.friendUserID"
            :user-id="friend.friendUserID || friend.userID"
            :size="88"
          />
          <view class="friend-info">
            <view class="friend-heading">
              <text class="friend-name text-ellipsis">{{ friend.remark || friend.nickname || friend.friendUserID }}</text>
              <text v-if="friend.registration_no_masked" class="friend-account text-ellipsis">{{ friend.registration_no_masked }}</text>
            </view>
            <text class="friend-subtitle text-ellipsis">{{ friend.signature || (friend.remark && friend.nickname ? friend.nickname : 'Halo 联系人') }}</text>
          </view>
        </view>

        <view v-if="filteredFriendList.length === 0" class="contact-empty">
          <EmptyState
            :text="searchKeyword.trim() ? '未找到联系人' : '暂无好友'"
            :hint="searchKeyword.trim() ? '换个昵称或 Halo 号试试' : '点击右上角添加新的好友'"
          />
        </view>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { computed, ref } from 'vue'
import { onShow } from '@dcloudio/uni-app'
import { storeToRefs } from 'pinia'
import { useContactStore } from '../../../store/contact.js'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'
import EmptyState from '../../../components/EmptyState/index.vue'

const contactStore = useContactStore()
const { friendList, groupList, recvFriendApplications, recvGroupApplications } = storeToRefs(contactStore)
const searchKeyword = ref('')

const newFriendApplicationCount = computed(() => (
  recvFriendApplications.value.filter((application) => Number(application.handleResult) === 0).length
))

const newGroupApplicationCount = computed(() => (
  recvGroupApplications.value.filter((application) => Number(application.handleResult) === 0).length
))

const filteredFriendList = computed(() => {
  const keyword = searchKeyword.value.trim().toLocaleLowerCase()
  if (!keyword) return friendList.value
  return friendList.value.filter((friend) => (
    [friend.remark, friend.nickname, friend.friendUserID, friend.userID, friend.registration_no, friend.registration_no_masked, friend.signature]
      .some((value) => String(value || '').toLocaleLowerCase().includes(keyword))
  ))
})

onShow(() => {
  Promise.allSettled([
    contactStore.getFriendList(),
    contactStore.getGroupList(),
    contactStore.getFriendApplicationList(),
    contactStore.getGroupApplicationList(),
  ])
})

function displayCount(count) {
  return count > 99 ? '99+' : count
}

function goAddContact() {
  uni.navigateTo({ url: '/pages/contact/addContact/index' })
}

function goApplicationList(tab) {
  uni.navigateTo({ url: `/pages/contact/applicationList/index?tab=${tab}` })
}

function goGroupList() {
  uni.navigateTo({ url: '/pages/contact/groupList/index' })
}

function goPhoneContacts() {
  uni.navigateTo({ url: '/pages/contact/phoneContacts/index' })
}

function goUserCard(friend) {
  uni.navigateTo({ url: `/pages/common/userCard/index?user_id=${friend.friendUserID || friend.userID}` })
}
</script>

<style scoped>
.contact-page {
  display: flex;
  flex-direction: column;
  height: 100vh;
  height: 100dvh;
  overflow: hidden;
  color: var(--im-ink);
  background: #fff;
}

.add-icon {
  width: 44px;
  min-width: 44px;
  height: 44px;
  min-height: 44px;
  margin: 0 -4px 0 0;
  padding: 12px;
  display: flex;
  align-items: center;
  justify-content: center;
  border: 0;
  border-radius: 50%;
  background: transparent;
  box-shadow: none;
  box-sizing: border-box;
  transition: background-color .15s ease, transform .15s ease;
}

.add-icon::after { border: 0; }
.add-icon:active { transform: scale(.95); background: rgba(255,255,255,.16); }
.nav-add-icon { width: 20px; height: 20px; display: block; }

.contact-scroll {
  flex: 1;
  min-height: 0;
  overflow: hidden;
  background: #fff;
  box-sizing: border-box;
}

.contact-scroll :deep(.uni-scroll-view-content) {
  padding-bottom: calc(88px + env(safe-area-inset-bottom));
  box-sizing: border-box;
}

.search-section { padding: 8px 16px; }

.search-field {
  height: 36px;
  padding: 0 12px;
  display: flex;
  align-items: center;
  gap: 8px;
  border-radius: 8px;
  background: #F0F2F5;
  box-sizing: border-box;
}

.search-icon { flex: 0 0 auto; width: 16px; height: 16px; }

.search-input {
  flex: 1;
  min-width: 0;
  height: 36px;
  padding: 0;
  color: #1e293b;
  font-family: var(--linkx-font-sans);
  font-size: 14px;
  line-height: 36px;
}

.search-placeholder { color: #94a3b8; }
.quick-actions { padding: 4px 16px; }

.quick-action {
  min-height: 56px;
  padding: 8px 4px;
  display: flex;
  align-items: center;
  gap: 12px;
  border-radius: 0;
  box-sizing: border-box;
  transition: background-color .12s ease;
}

.quick-action-hover { background: #F0F2F5; }

.quick-icon {
  flex: 0 0 auto;
  width: 40px;
  height: 40px;
  display: flex;
  align-items: center;
  justify-content: center;
  border-radius: 50%;
  box-shadow: 0 1px 2px rgba(15, 23, 42, .06);
}

.quick-icon image { width: 20px; height: 20px; display: block; }
.quick-icon-friend { background: linear-gradient(45deg, #f59e0b, #f97316); }
.quick-icon-request { background: linear-gradient(45deg, #3b82f6, #4f46e5); }
.quick-icon-group { background: linear-gradient(45deg, #10b981, #0d9488); }
.quick-icon-phone { background: linear-gradient(45deg, #0090FC, #38bdf8); }

.quick-copy { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.quick-title-row { display: flex; align-items: center; gap: 7px; }
.quick-title { color: #1A1A1A; font-size: 16px; font-weight: 400; line-height: 22px; }
.quick-description { overflow: hidden; color: #94a3b8; font-size: 12px; line-height: 17px; text-overflow: ellipsis; white-space: nowrap; }

.quick-badge {
  min-width: 18px;
  height: 18px;
  padding: 0 5px;
  border-radius: 9px;
  color: #fff;
  background: #ef4444;
  box-sizing: border-box;
  font-size: 10px;
  font-weight: 600;
  line-height: 18px;
  text-align: center;
}

.quick-arrow { flex: 0 0 auto; width: 16px; height: 16px; }

.section-divider {
  height: 8px;
  margin: 8px 0;
  border-top: 1px solid #f1f5f9;
  border-bottom: 1px solid #f1f5f9;
  background: #f8fafc;
  box-sizing: border-box;
}

.contacts-section { padding: 0 16px 32px; }

.section-heading {
  height: 26px;
  padding: 4px 8px 0;
  display: flex;
  align-items: center;
  justify-content: space-between;
  color: #94a3b8;
  font-size: 13px;
  font-weight: 400;
  line-height: 16px;
  box-sizing: border-box;
}

.friend-item {
  min-height: 60px;
  padding: 8px 4px;
  display: flex;
  align-items: center;
  gap: 12px;
  border-radius: 0;
  box-sizing: border-box;
  transition: background-color .12s ease;
}

.friend-item-hover { background: #F0F2F5; }

.friend-item :deep(.avatar-wrapper),
.friend-item :deep(.avatar-img),
.friend-item :deep(.avatar-default) {
  width: 44px !important;
  height: 44px !important;
  border-radius: 50% !important;
  box-shadow: 0 1px 2px rgba(15, 23, 42, .08) !important;
}

.friend-info { flex: 1; min-width: 0; }
.friend-heading { display: flex; align-items: center; justify-content: space-between; gap: 8px; }

.friend-name {
  flex: 1;
  min-width: 0;
  color: #0f172a;
  font-size: 15px;
  font-weight: 600;
  line-height: 20px;
}

.friend-account {
  flex: 0 1 auto;
  max-width: 42%;
  padding: 2px 6px;
  border-radius: 6px;
  color: #0090FC;
  background: #eff6ff;
  font-family: var(--linkx-font-display);
  font-size: 11px;
  line-height: 16px;
}

.friend-subtitle {
  display: block;
  max-width: 100%;
  margin-top: 2px;
  color: #94a3b8;
  font-size: 12px;
  line-height: 17px;
}

.contact-empty :deep(.empty-state) { padding: 76px 20px 96px; }

@media (orientation: landscape) and (max-height: 500px) {
  .contact-scroll :deep(.uni-scroll-view-content) { padding-bottom: 72px; }
  .section-divider { margin: 4px 0; }
  .contacts-section { padding-bottom: 16px; }
}
</style>

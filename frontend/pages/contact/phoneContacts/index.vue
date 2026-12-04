<template>
  <view class="phone-page">
    <NavBar title="手机通讯录" back-label="返回" />

    <view class="search-section">
      <view class="search-field">
        <image class="search-icon" src="/static/icons/reference-search.png" mode="aspectFit" />
        <input v-model="keyword" class="search-input" placeholder="搜索姓名或号码" confirm-type="search" />
      </view>
    </view>

    <scroll-view class="phone-list" scroll-y>
      <view v-if="loading" class="state-card">
        <view class="status-spinner" />
        <text>正在读取通讯录...</text>
      </view>
      <view v-else-if="error" class="state-card">
        <text>{{ error }}</text>
        <button class="state-btn" @click="denied ? openSettings() : loadContacts()">{{ denied ? '去设置开启' : '重新读取' }}</button>
      </view>
      <view v-else>
        <view class="section-heading">
          <text>{{ keyword.trim() ? '搜索结果' : '手机联系人' }}</text>
          <text>{{ visibleContacts.length }}</text>
        </view>
        <view
          v-for="contact in visibleContacts"
          :key="contact.id"
          class="phone-item"
        >
          <view class="phone-avatar">{{ initial(contact.name) }}</view>
          <view class="phone-copy">
            <text class="phone-name text-ellipsis">{{ contact.name }}</text>
            <text class="phone-number text-ellipsis">{{ contact.phones.join(' / ') }}</text>
          </view>
          <button class="invite-btn" @click="invite(contact)">邀请</button>
        </view>
        <view v-if="visibleContacts.length === 0" class="empty-wrap">
          <EmptyState
            :text="keyword.trim() ? '未找到联系人' : '通讯录是空的'"
            :hint="keyword.trim() ? '换个姓名或号码试试' : '授权后可邀请手机联系人加入 Halo'"
          />
        </view>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { computed, onUnmounted, ref } from 'vue'
import { onShow } from '@dcloudio/uni-app'
import { useUserStore } from '../../../store/user.js'
import { isHaloShell, requestHaloOpenSettings, requestHaloPhoneContacts } from '../../../services/halo-shell.js'
import NavBar from '../../../components/NavBar/index.vue'
import EmptyState from '../../../components/EmptyState/index.vue'

const keyword = ref('')
const loading = ref(true)
const error = ref('')
const denied = ref(false)
const contacts = ref([])
let waiting = false

const visibleContacts = computed(() => {
  const query = keyword.value.trim().toLocaleLowerCase()
  if (!query) return contacts.value
  return contacts.value.filter((contact) => (
    contact.name.toLocaleLowerCase().includes(query)
    || contact.phones.some((phone) => phone.toLocaleLowerCase().includes(query))
  ))
})

onShow(() => { loadContacts() })
onUnmounted(() => { stopListening() })

function loadContacts() {
  error.value = ''
  denied.value = false
  loading.value = true
  if (!isHaloShell()) {
    loading.value = false
    error.value = '请在 Halo App 中打开手机通讯录'
    return
  }
  startListening()
  if (!requestHaloPhoneContacts()) {
    loading.value = false
    error.value = '未能读取通讯录，请稍后重试'
  }
}

function startListening() {
  if (waiting) return
  waiting = true
  try { window.addEventListener('halo:phone-contacts', onNativeContacts) } catch {}
}

function stopListening() {
  waiting = false
  try { window.removeEventListener('halo:phone-contacts', onNativeContacts) } catch {}
}

function onNativeContacts(event) {
  const detail = event?.detail || {}
  loading.value = false
  if (!detail.granted) {
    contacts.value = []
    denied.value = detail.status === 'permanentlyDenied' || detail.status === 'denied' || detail.status === 'restricted'
    error.value = denied.value ? '尚未允许访问手机通讯录' : '未能读取通讯录，请稍后重试'
    return
  }
  contacts.value = (Array.isArray(detail.contacts) ? detail.contacts : []).map((item, index) => ({
    id: `${item?.name || ''}-${index}`,
    name: String(item?.name || '').trim() || '未备注',
    phones: Array.isArray(item?.phones) ? item.phones.map((phone) => String(phone || '').trim()).filter(Boolean) : [],
  })).filter((item) => item.phones.length)
}

function openSettings() {
  if (!requestHaloOpenSettings()) uni.showToast({ title: '请在系统设置中允许通讯录权限', icon: 'none' })
}

function initial(name) {
  return String(name || '友').trim().slice(0, 1)
}

function invite(contact) {
  const me = useUserStore().selfInfo || {}
  const account = String(me.username || me.registration_no || '').trim()
  const text = account
    ? `我在 Halo，搜账号 ${account} 加我。`
    : '来 Halo 找我。'
  uni.setClipboardData({
    data: text,
    success: () => uni.showToast({ title: '邀请口令已复制', icon: 'success' }),
    fail: () => uni.showToast({ title: '复制失败，请稍后重试', icon: 'none' }),
  })
}
</script>

<style scoped>
.phone-page { display: flex; flex-direction: column; height: 100vh; height: 100dvh; overflow: hidden; color: var(--im-ink); background: #fff; }
.search-section { padding: 8px 16px; }
.search-field { height: 36px; padding: 0 12px; display: flex; align-items: center; gap: 8px; border-radius: 8px; background: #F0F2F5; box-sizing: border-box; }
.search-icon { width: 16px; height: 16px; }
.search-input { flex: 1; min-width: 0; height: 36px; padding: 0; color: #1e293b; font-size: 14px; line-height: 36px; }
.phone-list { flex: 1; min-height: 0; }
.phone-list :deep(.uni-scroll-view-content) { padding: 0 16px 32px; box-sizing: border-box; }
.section-heading { height: 26px; padding: 4px 8px 0; display: flex; align-items: center; justify-content: space-between; color: #94a3b8; font-size: 13px; }
.phone-item { min-height: 60px; padding: 8px 4px; display: flex; align-items: center; gap: 12px; }
.phone-avatar { width: 44px; height: 44px; border-radius: 50%; display: flex; align-items: center; justify-content: center; color: #fff; background: #0090FC; font-size: 16px; font-weight: 600; }
.phone-copy { flex: 1; min-width: 0; display: flex; flex-direction: column; }
.phone-name { color: #1A1A1A; font-size: 16px; line-height: 22px; }
.phone-number { color: #94a3b8; font-size: 12px; line-height: 17px; }
.invite-btn { min-width: 56px; height: 32px; margin: 0; padding: 0 12px; border: 0; border-radius: 16px; color: #0090FC; background: #e8f1ff; font-size: 13px; line-height: 32px; }
.invite-btn::after { border: 0; }
.state-card { min-height: 180px; padding: 40px 16px; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 12px; color: #64748b; font-size: 14px; }
.state-btn { margin: 0; padding: 0 16px; height: 36px; border: 0; border-radius: 18px; color: #fff; background: #0090FC; font-size: 14px; line-height: 36px; }
.state-btn::after { border: 0; }
.status-spinner { width: 22px; height: 22px; border: 2px solid #dbeafe; border-top-color: #0090FC; border-radius: 50%; animation: spin .8s linear infinite; }
@keyframes spin { to { transform: rotate(360deg); } }
.empty-wrap { padding: 48px 0; }
</style>

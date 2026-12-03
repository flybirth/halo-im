<template>
  <view class="page-container">
    <NavBar title="编辑资料" back-label="返回" />

    <scroll-view class="edit-scroll" scroll-y>
      <view class="edit-card">
        <view class="avatar-section">
          <view class="avatar-preview" @click="changeAvatar">
            <MyAvatar :src="avatarPreview || selfInfo.faceURL || selfInfo.avatar" :name="nickname" :size="160" />
            <view v-if="avatarUploading" class="avatar-uploading">上传中</view>
          </view>
          <button class="avatar-action" @click="changeAvatar">{{ avatarPreview ? '已选择新头像' : '修改头像' }}</button>
        </view>

        <view class="fields">
          <view class="field">
            <view class="field-heading"><text class="field-label">昵称</text><text>{{ nickname.length }} / 20</text></view>
            <input v-model="nickname" class="field-input" maxlength="20" placeholder="请输入昵称" />
          </view>

          <view class="field">
            <text class="field-label">LINKX号（唯一注册标识）</text>
            <button
              class="field-input readonly-field registration-copy"
              :disabled="!selfInfo.registration_no"
              aria-label="复制 LINKX号"
              @click="copyRegistrationNo"
            >
              <text class="registration-number">{{ selfInfo.registration_no || '—' }}</text>
              <text v-if="selfInfo.registration_no" class="copy-label">复制</text>
            </button>
          </view>

          <view class="field">
            <text class="field-label">注册账号（手机号或邮箱）</text>
            <view class="field-input readonly-field registration-account">{{ registrationAccount || '—' }}</view>
          </view>

          <view class="field-grid">
            <view class="field">
              <text class="field-label">性别</text>
              <picker :range="genderOptions" :value="gender" @change="gender = Number($event.detail.value)">
                <view class="field-input picker-field">{{ genderOptions[gender] }}</view>
              </picker>
            </view>
            <view class="field">
              <text class="field-label">生日</text>
              <picker mode="date" :value="birthday" @change="birthday = $event.detail.value">
                <view class="field-input picker-field">{{ birthday || '请选择' }}</view>
              </picker>
            </view>
          </view>

          <view class="field">
            <view class="field-heading"><text class="field-label">个性签名</text><text>{{ signature.length }} / 255</text></view>
            <textarea v-model="signature" class="field-textarea" maxlength="255" placeholder="介绍一下自己" />
          </view>
        </view>

        <button class="profile-save" :loading="loading" :disabled="loading || avatarUploading || !isDirty" @click="handleSave">
          {{ isDirty ? '保存更改' : '资料已是最新' }}
        </button>
      </view>
    </scroll-view>
  </view>
</template>

<script setup>
import { computed, ref } from 'vue'
import { onBackPress, onLoad } from '@dcloudio/uni-app'
import { storeToRefs } from 'pinia'
import { setSelfInfo } from '@/composables/useIMSDK.js'
import config from '../../../config/index.js'
import { getBusinessToken } from '../../../utils/storage.js'
import { useUserStore } from '../../../store/user.js'
import { updateProfile } from '../../../api/user.js'
import { maskRegistrationAccount } from '../../../utils/maskAccount.mjs'
import NavBar from '../../../components/NavBar/index.vue'
import MyAvatar from '../../../components/MyAvatar/index.vue'

const userStore = useUserStore()
const { selfInfo } = storeToRefs(userStore)
const nickname = ref('')
const gender = ref(0)
const birthday = ref('')
const signature = ref('')
const avatarPreview = ref('')
const avatarFile = ref('')
const loading = ref(false)
const avatarUploading = ref(false)
const initialSnapshot = ref('')
const genderOptions = ['未设置', '男', '女']
const snapshot = computed(() => JSON.stringify({ nickname: nickname.value.trim(), gender: gender.value, birthday: birthday.value, signature: signature.value.trim(), avatarFile: avatarFile.value }))
const isDirty = computed(() => Boolean(initialSnapshot.value) && snapshot.value !== initialSnapshot.value)
const registrationAccount = computed(() => maskRegistrationAccount({
  phone: selfInfo.value.phone,
  email: selfInfo.value.email,
}))

onLoad(() => {
  nickname.value = selfInfo.value.nickname || ''
  gender.value = Number(selfInfo.value.gender || 0)
  birthday.value = selfInfo.value.birthday || ''
  signature.value = selfInfo.value.signature || ''
  initialSnapshot.value = snapshot.value
})

onBackPress(() => {
  if (!isDirty.value || loading.value) return false
  uni.showModal({ title: '放弃本次修改？', content: '尚未保存的资料将不会保留。', confirmText: '放弃', confirmColor: '#c83f49', success: ({ confirm }) => { if (confirm) { initialSnapshot.value = snapshot.value; uni.navigateBack() } } })
  return true
})

function changeAvatar() {
  uni.chooseImage({ count: 1, sizeType: ['compressed'], success: (res) => {
    avatarFile.value = res.tempFilePaths[0]
    avatarPreview.value = res.tempFilePaths[0]
  } })
}

function copyRegistrationNo() {
  const registrationNo = String(selfInfo.value.registration_no || '')
  if (!registrationNo) return
  uni.setClipboardData({
    data: registrationNo,
    success: () => uni.showToast({ title: 'LINKX号已复制', icon: 'success' }),
    fail: () => uni.showToast({ title: '复制失败，请重试', icon: 'none' }),
  })
}

function uploadAvatar() {
  if (!avatarFile.value) return Promise.resolve('')
  avatarUploading.value = true
  return new Promise((resolve, reject) => {
    uni.uploadFile({
      url: config.getBusinessUrl() + '/front/api/user/upload_avatar',
      filePath: avatarFile.value,
      name: 'file',
      header: { Authorization: `Bearer ${getBusinessToken()}` },
      success: (res) => {
        try {
          const data = JSON.parse(res.data)
          if (data.code !== 0) throw new Error(data.msg || '头像上传失败')
          resolve(data.data.avatar)
        } catch (e) { reject(e) }
      },
      fail: reject,
      complete: () => { avatarUploading.value = false },
    })
  })
}

async function handleSave() {
  if (!nickname.value.trim()) return uni.showToast({ title: '昵称不能为空', icon: 'none' })
  loading.value = true
  try {
    const avatar = await uploadAvatar()
    await updateProfile({ nickname: nickname.value.trim(), gender: gender.value, birthday: birthday.value, signature: signature.value.trim() })
    const imData = { nickname: nickname.value.trim() }
    if (avatar) imData.faceURL = avatar
    try {
      await setSelfInfo(imData)
    } catch (error) {
      console.warn('OpenIM profile sync deferred:', error?.message || error)
    }
    await userStore.getSelfInfo()
    avatarFile.value = ''
    avatarPreview.value = ''
    initialSnapshot.value = snapshot.value
    uni.showToast({ title: '保存成功', icon: 'success' })
    setTimeout(() => uni.navigateBack(), 500)
  } catch (e) {
    uni.showToast({ title: e.message || '保存失败', icon: 'none' })
  } finally {
    loading.value = false
  }
}
</script>

<style scoped>
.page-container {
  display: flex;
  flex-direction: column;
  height: 100vh;
  height: 100dvh;
  overflow: hidden;
  color: var(--im-ink);
  background: linear-gradient(180deg, #ebf3ff 0%, #f4f8fd 44%, #f7fafc 100%);
}

.edit-scroll { flex: 1; min-height: 0; }
.edit-scroll :deep(.uni-scroll-view-content) { padding-bottom: calc(32px + env(safe-area-inset-bottom)); box-sizing: border-box; }

.edit-card {
  margin: 16px;
  padding: 24px;
  border: 1px solid #f1f5f9;
  border-radius: 32px;
  background: #fff;
  box-shadow: 0 12px 32px rgba(15, 23, 42, .1);
}

.avatar-section { margin-bottom: 24px; display: flex; flex-direction: column; align-items: center; }
.avatar-preview { position: relative; }
.avatar-preview :deep(.avatar-wrapper), .avatar-preview :deep(.avatar-img), .avatar-preview :deep(.avatar-default) { width: 80px !important; height: 80px !important; border-radius: 50% !important; box-shadow: 0 0 0 4px #dbeafe, 0 4px 8px rgba(15, 23, 42, .12) !important; }
.avatar-uploading { position: absolute; inset: 0; display: flex; align-items: center; justify-content: center; border-radius: 50%; color: #fff; background: rgba(15, 23, 42, .58); font-size: 11px; }
.avatar-action { min-height: 32px; margin: 8px 0 0; padding: 0 8px; border: 0; color: #2563eb; background: transparent; box-shadow: none; font-size: 12px; font-weight: 600; line-height: 32px; }
.avatar-action::after { border: 0; }

.fields { display: flex; flex-direction: column; gap: 14px; }
.field { min-width: 0; }
.field-heading { display: flex; align-items: center; justify-content: space-between; color: #94a3b8; font-size: 11px; line-height: 16px; }
.field-label { display: block; margin-bottom: 4px; color: #64748b; font-size: 12px; font-weight: 500; line-height: 17px; }
.field-heading .field-label { margin-bottom: 4px; }

.field-input, .field-textarea {
  width: 100%;
  padding: 0 14px;
  border: 1px solid #e2e8f0;
  border-radius: 12px;
  color: #1e293b;
  background: #f8fafc;
  box-sizing: border-box;
  font-family: var(--linkx-font-sans);
  font-size: 14px;
  outline: 0;
  transition: border-color .15s ease, box-shadow .15s ease;
}

.field-input { height: 42px; line-height: 42px; }
.field-input:focus, .field-textarea:focus { border-color: #60a5fa; box-shadow: 0 0 0 3px rgba(59, 130, 246, .1); }
.readonly-field { color: #64748b; background: #f1f5f9; font-family: var(--linkx-font-display); font-size: 12px; }
.registration-copy { margin: 0; display: flex; align-items: center; justify-content: space-between; border: 1px solid #e2e8f0; text-align: left; }
.registration-copy::after { border: 0; }
.registration-copy:active { background: #e2e8f0; }
.registration-copy[disabled] { opacity: 1; }
.registration-number { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.copy-label { flex: none; margin-left: 12px; color: #2563eb; font-family: var(--linkx-font-sans); font-size: 12px; font-weight: 600; }
.registration-account { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.field-grid { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 12px; }
.picker-field { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.field-textarea { height: 96px; padding-top: 10px; padding-bottom: 10px; line-height: 20px; }

.profile-save {
  width: 100%;
  min-height: 44px;
  margin: 24px 0 0;
  border: 0;
  border-radius: 12px;
  color: #fff;
  background: #2563eb;
  box-shadow: 0 4px 8px rgba(37, 99, 235, .2);
  font-size: 12px;
  font-weight: 600;
  line-height: 44px;
  transition: transform .15s ease, background-color .15s ease;
}

.profile-save::after { border: 0; }
.profile-save:active { transform: scale(.98); background: #1d4ed8; }
.profile-save[disabled] { color: #94a3b8; background: #f1f5f9; box-shadow: none; }

@media (orientation: landscape) and (max-height: 500px) {
  .edit-card { margin: 10px 18px; padding: 18px 22px; display: grid; grid-template-columns: 140px minmax(0, 1fr) 140px; gap: 16px; align-items: center; }
  .avatar-section { margin: 0; }
  .fields { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 10px 12px; }
  .fields > .field:last-child { grid-column: 1 / -1; }
  .field-textarea { height: 54px; }
  .profile-save { margin: 0; }
}
</style>

import { prepareImage } from './image.mjs'

const listeners = new Set([
  'setConversationListener', 'setAdvancedMsgListener', 'setFriendListener',
  'setGroupListener', 'setUserListener', 'setCustomBusinessListener',
])

const objectMethods = new Set([
  'getAdvancedHistoryMessageList',
  'getAdvancedHistoryMessageListReverse', 'revokeMessage', 'createCustomMessage',
  'getGroupMemberList', 'acceptFriendApplication', 'refuseFriendApplication', 'joinGroup',
])

const listMethods = new Set([
  'getGroupMemberList', 'getUsersInfo', 'getGroupsInfo',
  'getGroupMembersInfo', 'checkFriend',
])

function callbackType(event) {
  return event[0].toLowerCase() + event.slice(1)
}

function requireSuccess(response) {
  if (response.errCode !== 0) throw response
  return response.data
}

export function createBridge({
  makeSdk, events, loggedOut, emit, storage,
  preparePicture = prepareImage, releasePreview = value => URL.revokeObjectURL(value),
}) {
  let config
  let active
  let teardown = Promise.resolve()

  function draftKey(session, conversationID) {
    return 'halo:im:draft:' + JSON.stringify([session.userID, conversationID])
  }

  function withDraft(session, conversation) {
    const draft = storage?.getItem(draftKey(session, conversation.conversationID))
    return draft == null ? conversation : { ...conversation, draftText: draft }
  }

  function close() {
    const previous = active
    active = undefined
    if (previous) {
      previous.cancelLogin({ errCode: 'session_closed' })
      for (const image of previous.images.values()) releasePreview(image.preview)
      previous.images.clear()
      teardown = teardown.then(async () => {
        // The SDK only closes a socket once its WebSocket handshake finishes.
        // Wait for the in-flight open so switching accounts also closes it.
        try {
          await previous.opening
        } catch (_) {}
        // The SDK rejects logout after an initial connection failure.
        try {
          await previous.sdk.logout()
        } catch (_) {}
      })
    }
    return teardown
  }

  function listen(session) {
    const { sdk } = session
    const on = (name, handler) => {
      sdk.on(events[name], event => {
        if (active === session) handler(event)
      })
    }
    const dispatch = (method, name, data, extra = {}) => {
      emit({ method, arguments: { type: callbackType(name), data, ...extra } })
    }
    const forward = (method, names, convert = data => data) => {
      for (const name of names.split(' ')) {
        on(name, event => dispatch(method, name, convert(event.data), {
          errCode: event.errCode, errMsg: event.errMsg,
        }))
      }
    }
    forward('connectListener', 'OnConnecting OnConnectSuccess OnConnectFailed OnKickedOffline OnUserTokenExpired OnUserTokenInvalid')
    forward('conversationListener', 'OnSyncServerStart OnSyncServerFinish OnSyncServerFailed OnSyncServerProgress OnTotalUnreadMessageCountChanged')
    forward('conversationListener', 'OnNewConversation OnConversationChanged', data =>
      JSON.stringify((data ?? []).map(item => withDraft(session, item))))
    forward('conversationListener', 'OnConversationUserInputStatusChanged', JSON.stringify)
    forward('friendListener', 'OnBlackAdded OnBlackDeleted OnFriendAdded OnFriendDeleted OnFriendInfoChanged OnFriendApplicationAccepted OnFriendApplicationAdded OnFriendApplicationDeleted OnFriendApplicationRejected', JSON.stringify)
    forward('groupListener', 'OnJoinedGroupAdded OnJoinedGroupDeleted OnGroupDismissed OnGroupInfoChanged OnGroupMemberAdded OnGroupMemberDeleted OnGroupMemberInfoChanged OnGroupApplicationAccepted OnGroupApplicationAdded OnGroupApplicationDeleted OnGroupApplicationRejected', JSON.stringify)
    forward('customBusinessListener', 'OnRecvCustomBusinessMessage')
    forward('msgSendProgressListener', 'OnProgress')

    // This version of the JS SDK emits batches for incoming messages.
    for (const name of ['OnRecvNewMessage', 'OnRecvOfflineNewMessage', 'OnRecvOnlineOnlyMessage']) {
      on(`${name}s`, ({ data }) => {
        for (const message of data ?? []) {
          dispatch('advancedMsgListener', name, { message: JSON.stringify(message) })
        }
      })
    }
    on('OnNewRecvMessageRevoked', ({ data }) => {
      dispatch('advancedMsgListener', 'OnNewRecvMessageRevoked', { messageRevoked: JSON.stringify(data) })
    })
    on('OnRecvC2CReadReceipt', ({ data }) => {
      dispatch('advancedMsgListener', 'OnRecvC2CReadReceipt', { msgReceiptList: JSON.stringify(data ?? []) })
    })
  }

  async function login({ userID, token }) {
    const closed = close()
    const connection = config
    const sdk = makeSdk()
    let connected
    let cancelLogin
    const handshake = new Promise((resolve, reject) => {
      connected = resolve
      cancelLogin = reject
    })
    const session = { sdk, cancelLogin, userID, images: new Map() }
    active = session
    listen(session)
    sdk.on(events.OnConnectSuccess, connected)
    for (const event of ['OnConnectFailed', 'OnUserTokenExpired', 'OnUserTokenInvalid', 'OnKickedOffline']) {
      sdk.on(events[event], cancelLogin)
    }
    const timer = setTimeout(() => cancelLogin({ errCode: 'web_im_timeout' }), 12000)
    try {
      // WebSocket opening and the gateway's successful login response are
      // separate steps. Wait for both before Dart reads the current user.
      await Promise.all([
        closed.then(() => {
          if (active !== session) throw { errCode: 'session_closed' }
          session.opening = sdk.login({ ...connection, userID, token, logLevel: 4 }).then(requireSuccess)
          return session.opening
        }),
        handshake,
      ])
    } catch (error) {
      if (active === session) await close()
      throw error
    } finally {
      clearTimeout(timer)
      sdk.off(events.OnConnectSuccess, connected)
      for (const event of ['OnConnectFailed', 'OnUserTokenExpired', 'OnUserTokenInvalid', 'OnKickedOffline']) {
        sdk.off(events[event], cancelLogin)
      }
    }
  }

  async function allPages(sdk, method) {
    const result = []
    const count = 100
    for (let offset = 0; ; offset += count) {
      const page = requireSuccess(await sdk[method]({ offset, count })) ?? []
      result.push(...page)
      if (page.length < count) return result
    }
  }

  function forgetImage(session, id) {
    const image = session.images.get(id)
    if (image) releasePreview(image.preview)
    session.images.delete(id)
  }

  async function createImage(session, path) {
    const image = await preparePicture(path)
    try {
      if (active !== session) throw { errCode: 'session_closed' }
      const { picture, preview } = image
      const message = requireSuccess(await session.sdk.createImageMessageByURL({
        sourcePath: preview,
        sourcePicture: { ...picture },
        bigPicture: { ...picture },
        snapshotPicture: { ...picture },
      }))
      if (active !== session) throw { errCode: 'session_closed' }
      session.images.set(message.clientMsgID, image)
      return message
    } catch (error) {
      releasePreview(image.preview)
      throw error
    }
  }

  async function sendMessage(session, args) {
    const { sdk } = session
    const message = {
      ...args.message,
      senderNickname: args.message.senderNickname ?? '',
      senderFaceUrl: args.message.senderFaceUrl ?? '',
    }
    const payload = {
      recvID: args.userID ?? '',
      groupID: args.groupID ?? '',
      isOnlineOnly: args.isOnlineOnly ?? false,
      message,
      offlinePushInfo: args.offlinePushInfo && {
        title: args.offlinePushInfo.title ?? '',
        desc: args.offlinePushInfo.desc ?? '',
        ex: args.offlinePushInfo.ex ?? '',
        iOSPushSound: args.offlinePushInfo.iOSPushSound ?? '',
        iOSBadgeCount: args.offlinePushInfo.iOSBadgeCount ?? false,
        signalInfo: '',
      },
    }
    if (message.contentType !== 102) return requireSuccess(await sdk.sendMessage(payload))

    const id = message.clientMsgID
    const image = session.images.get(id)
    const picture = message.pictureElem
    if (image && !image.url) {
      try {
        const { url } = requireSuccess(await sdk.uploadFile({ file: image.file }))
        if (!url) throw new Error('Missing upload URL')
        image.url = url
        image.file = undefined
      } catch (_) {
        throw { errCode: 'web_im_image_upload_failed' }
      }
    }
    if (active !== session) throw { errCode: 'session_closed' }
    const url = image?.url ?? picture?.sourcePicture?.url ?? ''
    if (!/^https?:\/\//i.test(url)) throw { errCode: 'web_im_image_missing' }
    message.pictureElem = {
      ...picture, sourcePath: '',
      sourcePicture: { ...picture.sourcePicture, url },
      bigPicture: { ...picture.bigPicture, url: image ? url : (picture.bigPicture?.url || url) },
      snapshotPicture: { ...picture.snapshotPicture, url: image ? url : (picture.snapshotPicture?.url || url) },
    }
    const sent = requireSuccess(await sdk.sendMessageNotOss(payload))
    forgetImage(session, id)
    return sent
  }

  async function invoke(method, { operationID, ...args }) {
    if (listeners.has(method)) return
    switch (method) {
      case 'initSDK':
        config = { apiAddr: args.apiAddr, wsAddr: args.wsAddr, platformID: args.platformID }
        return true
      case 'login':
        return login(args)
      case 'logout':
      case 'unInitSDK':
        return close()
      case 'getLoginStatus':
        return active ? requireSuccess(await active.sdk.getLoginStatus()) : loggedOut
    }
    const session = active
    if (!session) throw { errCode: 'session_closed' }
    const { sdk } = session
    const call = async (name, ...params) => requireSuccess(await sdk[name](...params))
    let result
    switch (method) {
      case 'getSelfUserInfo':
        result = await call(method)
        if (result?.userID !== session.userID) throw { errCode: 'web_im_wrong_user' }
        break
      case 'createTextMessage':
        result = await call(method, args.text)
        break
      case 'createTextAtMessage':
        result = await call(method, {
          text: args.text, atUserIDList: args.atUserIDList,
          atUsersInfo: args.atUserInfoList, message: args.quoteMessage ?? undefined,
        })
        break
      case 'createQuoteMessage':
        result = await call(method, { text: args.quoteText, message: JSON.stringify(args.quoteMessage) })
        break
      case 'createForwardMessage':
        result = await call(method, args.message)
        break
      case 'createImageMessageFromFullPath':
        result = await createImage(session, args.imagePath)
        break
      case 'getConversationListSplit':
        result = ((await call(method, args)) ?? []).map(item => withDraft(session, item))
        break
      case 'getMultipleConversation': {
        const ids = new Set(args.conversationIDList)
        const found = new Map()
        const count = 100
        for (let offset = 0; ids.size; offset += count) {
          if (active !== session) throw { errCode: 'session_closed' }
          const page = (await call('getConversationListSplit', { offset, count })) ?? []
          for (const item of page) {
            if (ids.delete(item.conversationID)) {
              found.set(item.conversationID, withDraft(session, item))
            }
          }
          if (page.length < count) break
        }
        result = args.conversationIDList.flatMap(id => found.has(id) ? [found.get(id)] : [])
        break
      }
      case 'getOneConversation':
        result = await call(method, args)
        if (result) result = withDraft(session, result)
        break
      case 'setConversation':
        result = await call(method, {
          ...Object.fromEntries(Object.entries(args.req).filter(([, value]) => value != null)),
          conversationID: args.conversationID,
        })
        break
      case 'setConversationDraft':
        if (args.draftText) storage?.setItem(draftKey(session, args.conversationID), args.draftText)
        else storage?.removeItem(draftKey(session, args.conversationID))
        break
      case 'sendMessage':
        result = await sendMessage(session, args)
        break
      case 'deleteMessageFromLocalAndSvr':
        result = await call('deleteMessage', args)
        forgetImage(session, args.clientMsgID)
        break
      case 'markConversationMessageAsRead':
      case 'deleteConversationAndDeleteAllMsg':
        result = await call(method, args.conversationID)
        break
      case 'quitGroup':
        result = await call(method, args.groupID)
        break
      case 'getUsersInfo':
      case 'checkFriend':
        result = await call(method, args.userIDList)
        break
      case 'getGroupsInfo':
        result = await call('getSpecifiedGroupsInfo', args.groupIDList)
        break
      case 'getGroupMembersInfo':
        result = await call('getSpecifiedGroupMembersInfo', args)
        break
      case 'getJoinedGroupList':
        result = await allPages(sdk, 'getJoinedGroupListPage')
        break
      case 'getBlacklist':
      case 'getBlackList':
        result = (await allPages(sdk, 'getBlackList')).map(user => ({
          ...user, blockUserID: user.userID,
        }))
        break
      case 'getFriendList':
        result = await allPages(sdk, 'getFriendListPage')
        if (args.filterBlack) {
          const blocked = await allPages(sdk, 'getBlackList')
          const ids = new Set(blocked.map(user => user.userID))
          result = result.filter(friend => !ids.has(friend.userID))
        }
        break
      case 'acceptGroupApplication':
      case 'refuseGroupApplication':
        result = await call(method, { ...args, fromUserID: args.userID })
        break
      case 'setSelfInfo':
        await call(method, Object.fromEntries(Object.entries(args).filter(([, value]) => value != null)))
        break
      default:
        if (!objectMethods.has(method)) throw { errCode: 'web_im_unsupported' }
        result = await call(method, args)
    }
    if (active !== session) throw { errCode: 'session_closed' }
    if (listMethods.has(method)) result ??= []
    // flutter_openim_sdk decodes native models and lists from JSON strings.
    return result != null && typeof result === 'object' ? JSON.stringify(result) : result
  }

  return async (method, input) => {
    try {
      const value = await invoke(method, JSON.parse(input))
      return JSON.stringify({ ok: true, value: value ?? null })
    } catch (error) {
      return JSON.stringify({ ok: false, code: error?.errCode || 'web_im_error' })
    }
  }
}

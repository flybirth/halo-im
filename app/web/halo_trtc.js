(() => {
  let sdkLoad;
  function loadSdk() {
    if (window.TRTC) return Promise.resolve(window.TRTC);
    sdkLoad ??= new Promise((resolve, reject) => {
      const script = document.createElement('script');
      script.src = new URL('trtc.js', document.baseURI).href;
      script.onload = () => window.TRTC ? resolve(window.TRTC) : reject(new Error('TRTC unavailable'));
      script.onerror = () => reject(new Error('TRTC unavailable'));
      document.head.appendChild(script);
    }).catch(error => {
      sdkLoad = undefined;
      throw error;
    });
    return sdkLoad;
  }

  window.haloOpenTrtc = async emitRaw => {
    const TRTC = await loadSdk();
    const client = TRTC.create();
    const emit = (name, args = {}) => emitRaw(JSON.stringify({name, ...args}));
    const stream = sub => sub ? TRTC.TYPE.STREAM_TYPE_SUB : TRTC.TYPE.STREAM_TYPE_MAIN;
    const element = id => id == null ? undefined : document.getElementById('halo-trtc-' + id) || undefined;
    let joined = false;
    let leaving = false;
    let audio = false;
    let video = false;
    let screen = false;
    let shellCapture;
    let screenEpoch = 0;
    let reconnecting = false;
    let outputVolume = 100;
    const audioUsers = new Set();
    let queue = Promise.resolve();
    client.on(TRTC.EVENT.REMOTE_USER_EXIT, ({userId}) => {
      audioUsers.delete(userId);
      emit('userExit', {userId});
    });
    client.on(TRTC.EVENT.REMOTE_AUDIO_AVAILABLE, ({userId}) => {
      audioUsers.add(userId);
      client.setRemoteAudioVolume(userId, outputVolume);
      emit('audio', {userId, available: true});
    });
    client.on(TRTC.EVENT.REMOTE_AUDIO_UNAVAILABLE, ({userId}) => {
      audioUsers.delete(userId);
      emit('audio', {userId, available: false});
    });
    for (const [event, available] of [
      [TRTC.EVENT.REMOTE_VIDEO_AVAILABLE, true],
      [TRTC.EVENT.REMOTE_VIDEO_UNAVAILABLE, false],
    ]) {
      client.on(event, ({userId, streamType}) =>
        emit(streamType === TRTC.TYPE.STREAM_TYPE_SUB ? 'screen' : 'video', {userId, available}));
    }
    client.on(TRTC.EVENT.CONNECTION_STATE_CHANGED, ({state, isReconnecting}) => {
      if (leaving || !joined) return;
      if (state === 'CONNECTING' && isReconnecting && !reconnecting) {
        reconnecting = true;
        emit('connectionLost');
      }
      if (state === 'CONNECTED' && reconnecting) {
        reconnecting = false;
        emit('connectionRecovery');
      }
      if (state === 'DISCONNECTED') emit('error', {message: '媒体连接已断开'});
    });
    client.on(TRTC.EVENT.SCREEN_SHARE_STOPPED, () => {
      if (!screen) return;
      screen = false;
      void shellCapture?.stop();
      shellCapture = undefined;
      emit('screenStopped');
    });
    client.on(TRTC.EVENT.ERROR, error => emit('error', {code: Number(error?.code) || -1}));

    const actions = {
      async enter(args) {
        try {
          await client.enterRoom({
            sdkAppId: args.sdkAppId, userId: args.userId,
            userSig: args.userSig, roomId: args.roomId,
            scene: args.live ? TRTC.TYPE.SCENE_LIVE : TRTC.TYPE.SCENE_RTC,
            ...(args.live ? {role: args.audience ? TRTC.TYPE.ROLE_AUDIENCE : TRTC.TYPE.ROLE_ANCHOR} : {}),
          });
          joined = true;
          if (!leaving) emit('entered', {code: 0});
        } catch (error) {
          emit('entered', {code: -Math.abs(Number(error?.code) || 1)});
        }
      },
      async exit() {
        try {
          if (joined) await client.exitRoom();
        } finally {
          joined = false;
          client.destroy();
          emit('exited', {code: 0});
        }
      },
      async startAudio() {
        if (!audio) await client.startLocalAudio();
        audio = true;
        emit('micReady');
      },
      async stopAudio() {
        if (audio) await client.stopLocalAudio();
        audio = false;
      },
      async muteAudio({muted}) {
        if (audio) await client.updateLocalAudio({mute: muted});
      },
      async startVideo({front, id}) {
        const options = {view: element(id), option: {useFrontCamera: front}};
        if (video) await client.updateLocalVideo(options);
        else await client.startLocalVideo(options);
        video = true;
      },
      async stopVideo() {
        if (video) await client.stopLocalVideo();
        video = false;
      },
      async muteVideo({muted}) {
        if (video) await client.updateLocalVideo({mute: muted});
      },
      async switchCamera({front}) {
        if (video) await client.updateLocalVideo({option: {useFrontCamera: front}});
      },
      async startRemote({userId, sub, id}) {
        const view = element(id);
        if (view) await client.startRemoteVideo({userId, streamType: stream(sub), view});
      },
      async stopRemote({userId, sub}) {
        await client.stopRemoteVideo({userId, streamType: stream(sub)});
      },
      async outputVolume({value}) {
        outputVolume = value;
        for (const userId of audioUsers) client.setRemoteAudioVolume(userId, value);
      },
      async startScreen({id}, epoch) {
        if (epoch !== screenEpoch) return;
        try {
          const options = {view: element(id)};
          if (window.HaloPush) {
            shellCapture = window.haloCreateScreenCapture(() => {
              if (epoch === screenEpoch && !leaving) dispatch('stopScreen', '{}');
            });
            const capture = await shellCapture.ready;
            if (epoch !== screenEpoch) return;
            options.option = {videoTrack: capture.getVideoTracks()[0]};
          }
          await client.startScreenShare(options);
          screen = true;
          if (epoch === screenEpoch) emit('screenStarted');
        } catch (error) {
          await shellCapture?.stop();
          shellCapture = undefined;
          if (epoch === screenEpoch) emit('screenFailed', {message: error?.message || '屏幕共享未能启动'});
        }
      },
      async stopScreen() {
        await shellCapture?.stop();
        shellCapture = undefined;
        if (!screen) return;
        screen = false;
        await client.stopScreenShare();
        emit('screenStopped');
      },
    };
    function dispatch(name, raw) {
      if (leaving || !Object.hasOwn(actions, name)) return;
      if (name === 'exit') leaving = true;
      if (name === 'exit' || name === 'stopScreen') {
        ++screenEpoch;
        void shellCapture?.stop();
      }
      const epoch = screenEpoch;
      queue = queue.then(async () => {
        if (!leaving || name === 'exit') await actions[name](JSON.parse(raw), epoch);
      }).catch(error => emit('error', {code: Number(error?.code) || -1}));
    }
    return dispatch;
  };
})();

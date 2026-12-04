(() => {
  let nonce;
  let next = 0;
  const pending = new Map();
  const connected = new Promise(resolve => {
    window.haloPushConnect = value => {
      if (nonce || typeof value !== 'string') return;
      nonce = value;
      resolve();
    };
  });

  window.haloPushInvoke = async raw => {
    if (!nonce) {
      let timer;
      try {
        await Promise.race([
          connected,
          new Promise((_, reject) => {
            timer = setTimeout(() => reject(new Error('Shell unavailable')), 5000);
          }),
        ]);
      } finally {
        clearTimeout(timer);
      }
    }
    return new Promise((resolve, reject) => {
      const id = ++next;
      const timer = setTimeout(() => {
        pending.delete(id);
        reject(new Error('Shell timeout'));
      }, 12000);
      pending.set(id, reply => {
        clearTimeout(timer);
        resolve(JSON.stringify(reply));
      });
      try {
        window.HaloPush.postMessage(JSON.stringify({ ...JSON.parse(raw), nonce, id }));
      } catch (error) {
        pending.delete(id);
        clearTimeout(timer);
        reject(error);
      }
    });
  };

  window.haloPushReply = (key, id, reply) => {
    if (key !== nonce) return;
    const respond = pending.get(id);
    pending.delete(id);
    respond?.(reply);
  };
  window.haloPushKey = () => nonce;

  window.haloCreateScreenCapture = onStopped => {
    let id;
    let stream;
    let stopped = false;
    let timer;
    let wake;
    const call = async (method, args) => {
      const reply = JSON.parse(await window.haloPushInvoke(JSON.stringify({method, args})));
      if (!reply.ok) throw new Error('屏幕共享服务不可用，请更新 App 后重试');
      return reply.value;
    };
    const stop = () => {
      stopped = true;
      clearTimeout(timer);
      wake?.();
      stream?.getTracks().forEach(track => track.stop());
      if (id == null) return Promise.resolve();
      const session = id;
      id = null;
      return call('shellScreenStop', session).catch(() => {});
    };
    const next = () => new Promise(resolve => {
      wake = resolve;
      timer = setTimeout(resolve, 120);
    });
    const canvas = document.createElement('canvas');
    const context = canvas.getContext('2d');
    const read = async () => {
      const frame = await call('shellScreenFrame', id);
      if (stopped) return false;
      if (frame.state === 'ended') {
        throw new Error(frame.reason === 'denied' ? '未允许屏幕共享' : '屏幕共享已停止');
      }
      if (!frame.image) return false;
      const image = new Image();
      image.src = 'data:image/jpeg;base64,' + frame.image;
      await image.decode();
      if (stopped) return false;
      if (canvas.width !== image.width || canvas.height !== image.height) {
        canvas.width = image.width;
        canvas.height = image.height;
      }
      context.drawImage(image, 0, 0);
      return true;
    };
    const pump = async () => {
      try {
        while (!stopped) {
          await next();
          if (!stopped) await read();
        }
      } catch (_) {
        if (stopped) return;
        await stop();
        onStopped();
      }
    };
    const ready = (async () => {
      try {
        id = await call('shellScreenStart');
        const expires = Date.now() + 50000;
        while (!stopped && Date.now() < expires) {
          if (await read()) {
            stream = canvas.captureStream(8);
            // Ensure the first frame is available even when the content is static.
            stream.getVideoTracks()[0]?.requestFrame?.();
            void pump();
            return stream;
          }
          await next();
        }
        throw new Error(stopped ? '屏幕共享已取消' : '屏幕共享授权超时');
      } catch (error) {
        await stop();
        throw error;
      }
    })();
    return {ready, stop};
  };
})();

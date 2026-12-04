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
})();

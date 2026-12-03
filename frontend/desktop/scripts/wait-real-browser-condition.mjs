import { setTimeout as delay } from 'node:timers/promises'

// Page.waitForFunction treats a returned Promise as a truthy value in the
// installed Playwright poller. Evaluate/await it explicitly before accepting.
export async function waitForRealBrowserCondition(page, predicate, arg, { timeout = 45000, polling = 250 } = {}) {
  if (!(timeout > 0) || !(polling >= 0)) throw new Error('Invalid polling bounds')
  const deadline = Date.now() + timeout
  while (Date.now() < deadline) {
    let timer
    try {
      const value = await Promise.race([
        page.evaluate(predicate, arg),
        new Promise((_, reject) => {
          timer = setTimeout(() => reject(new Error('Real browser condition timed out')), Math.max(1, deadline - Date.now()))
        }),
      ])
      if (value === true) return
    } finally { clearTimeout(timer) }
    if (Date.now() < deadline) await delay(Math.min(polling, deadline - Date.now()))
  }
  throw new Error('Real browser condition timed out')
}

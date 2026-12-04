// Local incoming-call ringtone for the App runtime.
//
// APNs can play the iOS system sound while the app is backgrounded, but an
// app that is in the foreground does not receive a system notification banner
// by default.  Keep a small local player for the foreground ringing state and
// stop it as soon as the call is accepted or dismissed.
//
// Android lockscreen/background ringing is owned by the KeepAlive service so
// hangup can stop the sound while UniApp JS is frozen.

import { isAndroidAppRuntime, startAndroidIncomingRingtone, stopAndroidIncomingRingtone } from './android-keepalive.js'

const RINGTONE_SRC = '_www/static/audio/call-ringtone.wav'
const RINGTONE_WEB_SRC = '/static/audio/call-ringtone.wav'
const RINGTONE_RESTART_DELAY_MS = 450
const RINGTONE_WATCHDOG_MS = 5200

let plusPlayer = null
let innerAudio = null
let restartTimer = null
let started = false

function clearRestartTimer() {
  if (restartTimer) clearTimeout(restartTimer)
  restartTimer = null
}

function schedulePlusRestart(delay = RINGTONE_RESTART_DELAY_MS) {
  clearRestartTimer()
  restartTimer = setTimeout(() => {
    restartTimer = null
    if (!started || !plusPlayer) return
    playPlusCycle()
  }, delay)
}

function playPlusCycle() {
  if (!started || !plusPlayer) return
  clearRestartTimer()
  try {
    plusPlayer.stop()
    plusPlayer.play(() => schedulePlusRestart(), (error) => {
      console.warn('[CallRingtone] native playback failed:', error)
    })
    // Some native player versions do not reliably invoke the completion
    // callback. Keep a watchdog just beyond the full ringtone duration.
    schedulePlusRestart(RINGTONE_WATCHDOG_MS)
  } catch (error) {
    console.warn('[CallRingtone] native restart failed:', error)
  }
}

function stopPlusPlayer() {
  if (!plusPlayer) return
  try { plusPlayer.stop() } catch {}
  try { plusPlayer.close() } catch {}
  plusPlayer = null
}

function stopInnerAudio() {
  if (!innerAudio) return
  try { innerAudio.stop() } catch {}
  try { innerAudio.destroy() } catch {}
  innerAudio = null
}

export function stopCallRingtone() {
  started = false
  clearRestartTimer()
  stopPlusPlayer()
  stopInnerAudio()
  stopAndroidIncomingRingtone()
}

export function startCallRingtone() {
  stopCallRingtone()
  started = true

  // Android incoming/ringback audio must live in the KeepAlive process so a
  // lockscreen hangup can stop it without waiting for the JS runtime.
  if (isAndroidAppRuntime()) {
    try {
      if (startAndroidIncomingRingtone()) return true
    } catch (error) {
      console.warn('[CallRingtone] android incoming ringtone unavailable:', error)
    }
  }

  // App-Plus has a native audio player that is not subject to browser
  // autoplay policy.  It is the preferred path for iOS and Android builds.
  try {
    if (typeof plus !== 'undefined' && plus.audio?.createPlayer) {
      plusPlayer = plus.audio.createPlayer({ src: RINGTONE_SRC })
      playPlusCycle()
      return true
    }
  } catch (error) {
    console.warn('[CallRingtone] native player unavailable:', error)
    stopPlusPlayer()
  }

  // This fallback keeps H5/dev behavior useful. Browsers may require a user
  // gesture before playing audio; the call page already exposes an unlock UI.
  try {
    if (typeof uni !== 'undefined' && typeof uni.createInnerAudioContext === 'function') {
      innerAudio = uni.createInnerAudioContext()
      innerAudio.src = RINGTONE_WEB_SRC
      innerAudio.loop = true
      innerAudio.volume = 1
      innerAudio.onError?.((error) => console.warn('[CallRingtone] audio playback failed:', error))
      innerAudio.play()
      return true
    }
  } catch (error) {
    console.warn('[CallRingtone] fallback playback failed:', error)
    stopInnerAudio()
  }
  started = false
  return false
}

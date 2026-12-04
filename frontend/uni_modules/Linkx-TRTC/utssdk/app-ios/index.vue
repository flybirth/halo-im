<template><view class="linkx-native-trtc"></view></template>
<script lang="uts">
import { UIView } from "UIKit";
import { nativeTRTCSession } from "./session.uts";

export default {
  name: "linkx-trtc",
  NVLoad(): UIView { return nativeTRTCSession.createVideoLayout(); },
  NVLoaded() { nativeTRTCSession.refreshVideoLayout(); },
  NVLayouted() { nativeTRTCSession.refreshVideoLayout(); },
  NVBeforeUnload() { nativeTRTCSession.releaseVideoLayout(); },
  unmounted() { nativeTRTCSession.releaseVideoLayout(); }
}
</script>
<style>.linkx-native-trtc { background-color: #040f2f; }</style>

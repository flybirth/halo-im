<template><view class="linkx-native-trtc"></view></template>
<script lang="uts">
import FrameLayout from "android.widget.FrameLayout";
import { nativeTRTCSession } from "./session.uts";

export default {
  name: "linkx-trtc",
  NVLoad(): FrameLayout {
    return nativeTRTCSession.createVideoLayout(this.$androidContext!);
  },
  NVLoaded() {
    nativeTRTCSession.refreshVideoLayout();
  },
  NVLayouted() {
    nativeTRTCSession.refreshVideoLayout();
  },
  NVBeforeUnload() {
    nativeTRTCSession.releaseVideoLayout();
  },
  unmounted() {
    nativeTRTCSession.releaseVideoLayout();
  }
}
</script>
<style>.linkx-native-trtc { background-color: #040f2f; }</style>

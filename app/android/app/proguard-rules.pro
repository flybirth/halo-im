# Tencent RTC/LiteAV uses JNI and reflection, including
# com.tencent.liteav.base.JNIUtils during JNI_OnLoad at application startup.
# Its Flutter dependency does not export these required consumer rules.
# https://intl.cloud.tencent.com/ind/document/product/647/64203
-keep class com.tencent.** { *; }

# flutter_openim_sdk finds imManager/login/initSDK by those exact names
# (FlutterOpenimSdkPlugin.parse). The plugin ships no consumer rules, so a
# minified release deletes the fields, methods, and listeners. Account login
# is ordinary HTTP and still succeeds; the message connection then never starts.
-keep class io.openim.flutter_openim_sdk.** { *; }
-keep class open_im_sdk.** { *; }
-keep class open_im_sdk_callback.** { *; }

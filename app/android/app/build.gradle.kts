import buzz.linkx.screen.ScreenCaptureIconFactory
import com.android.build.api.instrumentation.FramesComputationMode
import com.android.build.api.instrumentation.InstrumentationScope
import java.io.File
import java.util.Base64

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Use Flutter's actual compiler defines, not a second Gradle/environment flag.
// A test routing file must never produce an APK that overwrites the production
// Flutter installation and inherits its sessions/database/native push service.
val linkxDefines = linkedMapOf<String, String>()
val encodedDefines = providers.gradleProperty("dart-defines").orNull.orEmpty()
if (encodedDefines.isNotEmpty()) {
    encodedDefines.split(',').forEach { encoded ->
        val decoded = try {
            String(Base64.getDecoder().decode(encoded), Charsets.UTF_8)
        } catch (_: IllegalArgumentException) {
            throw GradleException("Invalid dart-defines encoding")
        }
        val separator = decoded.indexOf('=')
        if (separator < 1) throw GradleException("Invalid dart-define entry")
        val key = decoded.substring(0, separator)
        val value = decoded.substring(separator + 1)
        if (key.startsWith("LINKX_") && linkxDefines.containsKey(key)) {
            throw GradleException("Duplicate LINKX dart-define: $key")
        }
        linkxDefines[key] = value
    }
}
val linkxEnvironment = linkxDefines["LINKX_ENVIRONMENT"] ?: "production"
val linkxTestOrigin = linkxDefines["LINKX_TEST_ORIGIN"].orEmpty()
when (linkxEnvironment) {
    "production" -> if (linkxTestOrigin.isNotEmpty()) {
        throw GradleException("Test origin requires LINKX_ENVIRONMENT=test")
    }
    "test" -> if (linkxTestOrigin != "https://test.linkx.buzz") {
        throw GradleException("Test builds require the approved test origin")
    }
    else -> throw GradleException("Unsupported LINKX_ENVIRONMENT")
}

// flutter drive can uninstall its target application during cleanup. Live
// diagnostics must never share the normal test client's identity/session.
val linkxLiveProbe = when (linkxDefines["LINKX_LIVE_PROBE"] ?: "false") {
    "true" -> true
    "false" -> false
    else -> throw GradleException("LINKX_LIVE_PROBE must be true or false")
}
val linkxFlutterRoot = rootProject.projectDir.parentFile
val linkxTarget = providers.gradleProperty("target").orNull ?: "lib/main.dart"
val linkxTargetFile = File(linkxTarget).let {
    if (it.isAbsolute) it else linkxFlutterRoot.resolve(linkxTarget)
}.canonicalFile
val linkxIsLiveProbeTarget = linkxTargetFile == linkxFlutterRoot.resolve(
    "integration_test/live_webrtc_probe_test.dart"
).canonicalFile
val linkxIsRemoteShellTarget =
    linkxTargetFile == linkxFlutterRoot.resolve("lib/remote_shell.dart").canonicalFile
if (linkxLiveProbe) {
    if (linkxEnvironment != "test") {
        throw GradleException("Live diagnostics require LINKX_ENVIRONMENT=test")
    }
    if (!linkxIsLiveProbeTarget) {
        throw GradleException("LINKX_LIVE_PROBE requires the live WebRTC probe target")
    }
} else if (linkxIsLiveProbeTarget) {
    throw GradleException("The live WebRTC probe target requires LINKX_LIVE_PROBE=true")
}
// The legacy production identity is opt-in. Debug/profile previews and test
// builds must never silently replace the user's production installation.
val linkxProductionRelease = when (linkxDefines["LINKX_ANDROID_PRODUCTION_RELEASE"] ?: "false") {
    "true" -> true
    "false" -> false
    else -> throw GradleException("LINKX_ANDROID_PRODUCTION_RELEASE must be true or false")
}
if (linkxProductionRelease) {
    if (linkxEnvironment != "production" || linkxLiveProbe ||
        !linkxIsRemoteShellTarget) {
        throw GradleException("Production distribution requires lib/remote_shell.dart")
    }
    if (linkxDefines["LINKX_REMOTE_CONFIG_URL"] !=
        "https://haloim-cfg-1467009550.cos.ap-singapore.myqcloud.com/ga.json") {
        throw GradleException("Production distribution requires the Halo routing document")
    }
    val permitted = setOf("LINKX_ENVIRONMENT", "LINKX_ANDROID_PRODUCTION_RELEASE", "LINKX_REMOTE_CONFIG_URL")
    if (linkxDefines.keys.any { it.startsWith("LINKX_") && it !in permitted }) {
        throw GradleException("Unexpected production distribution define")
    }
    if (gradle.startParameter.taskNames.none { it.endsWith("Release", ignoreCase = true) } ||
        gradle.startParameter.taskNames.any { it.contains("Debug", ignoreCase = true) ||
            it.contains("Profile", ignoreCase = true) }) {
        throw GradleException("Production distribution requires a release build")
    }
}
fun linkxSigningValue(name: String): String =
    providers.environmentVariable(name).orNull?.takeIf { it.isNotBlank() }
        ?: throw GradleException("Missing production signing environment variable: $name")

val linkxApplicationId = when {
    linkxProductionRelease -> "top.haloim.app"
    linkxLiveProbe -> "top.haloim.app.liveprobe"
    linkxIsRemoteShellTarget -> "top.haloim.app.webshell"
    linkxEnvironment == "test" -> "top.haloim.app.test"
    else -> "top.haloim.app.debug"
}

android {
    namespace = "buzz.linkx.linkx_flutter"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Production retains the owner's legacy identity; previews coexist.
        applicationId = linkxApplicationId
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Some plugins ship every ABI. Do not advertise an ABI that has no
        // matching Flutter engine in a platform-specific preview APK.
        ndk {
            val requested = (project.findProperty("target-platform") as String?
                ?: "android-arm,android-arm64,android-x64").split(",")
            val abi = mapOf("android-arm" to "armeabi-v7a",
                "android-arm64" to "arm64-v8a", "android-x64" to "x86_64")
            if (project.findProperty("split-per-abi")?.toString() != "true") {
                abiFilters.addAll(requested.map { abi.getValue(it) })
            }
        }
    }

    buildTypes {
        getByName("release") {
            // Native SDKs look up Java classes by name through JNI/reflection.
            // These rules are required for every minified release, not debug.
            proguardFiles("proguard-rules.pro")
        }
    }

    // OpenIM libgojni.so aborts when Android maps it from inside the APK.
    // Extract native libraries for every installable build, including the
    // test-server profile package. Installed size is larger than the APK.
    packaging {
        jniLibs.useLegacyPackaging = true
    }

    // Noto Sans SC is 17MB raw and about 11MB inside the APK. Android already
    // has a Chinese system font. Drop the file after Flutter copies assets,
    // and again before compression in case that copy was skipped.
    tasks.configureEach {
        if (name == "copyFlutterAssetsRelease") {
            doLast { stripBundledHanFont() }
        }
        if (name == "compressReleaseAssets") {
            doFirst { stripBundledHanFont() }
        }
    }

    if (linkxProductionRelease) {
        signingConfigs {
            create("linkxProduction") {
                storeFile = File(linkxSigningValue("HALO_ANDROID_KEYSTORE")).also {
                    if (!it.isAbsolute || !it.isFile) {
                        throw GradleException("Production keystore must be an existing absolute file")
                    }
                }
                storeType = "PKCS12"
                keyAlias = linkxSigningValue("HALO_ANDROID_KEY_ALIAS")
                storePassword = linkxSigningValue("HALO_ANDROID_STORE_PASSWORD")
                keyPassword = linkxSigningValue("HALO_ANDROID_KEY_PASSWORD")
            }
        }
        buildTypes {
            getByName("release") {
                signingConfig = signingConfigs.getByName("linkxProduction")
                isDebuggable = false
                isMinifyEnabled = true
                isShrinkResources = true
            }
        }
    }
}

fun stripBundledHanFont() {
    val merged = layout.buildDirectory.file(
        "intermediates/assets/release/mergeReleaseAssets/flutter_assets/assets/fonts/NotoSansSC.ttf"
    ).get().asFile
    if (merged.exists()) merged.delete()
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

androidComponents {
    onVariants { variant ->
        variant.instrumentation.transformClassesWith(
            ScreenCaptureIconFactory::class.java,
            InstrumentationScope.ALL,
        ) {}
        variant.instrumentation.setAsmFramesComputationMode(
            FramesComputationMode.COMPUTE_FRAMES_FOR_INSTRUMENTED_METHODS,
        )
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Native push keeps the existing LINKX WSS protocol; no new push vendor.
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    // Tencent's transitive 1.0.0 manifests share a namespace; current AndroidX
    // artifacts fix that incompatibility with AGP 9's manifest validation.
    implementation("androidx.vectordrawable:vectordrawable:1.2.0")
    implementation("androidx.vectordrawable:vectordrawable-animated:1.2.0")
}

package buzz.linkx.linkx_flutter

import android.app.LocaleManager
import android.content.Context
import android.content.res.Configuration
import android.os.Build
import android.os.LocaleList
import android.util.Log
import java.util.Locale

/** Keep native app-owned UI aligned with Flutter's Chinese-only interface. */
internal object LinkxLocale {
    private const val LANGUAGE_TAG = "zh-CN"

    fun activityContext(base: Context): Context {
        // Before Android 13 there is no platform per-app locale API. Limit this
        // override to our Activity; never write the device's system language.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) return base
        val configuration = Configuration(base.resources.configuration)
        configuration.setLocale(Locale.forLanguageTag(LANGUAGE_TAG))
        return base.createConfigurationContext(configuration)
    }

    fun syncApplicationLanguage(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        // App-scoped system configuration also lets compatible system surfaces
        // use our language. External apps/OEM permission UI can still follow the
        // device language; this does not translate or replace security dialogs.
        try {
            val manager = context.getSystemService(LocaleManager::class.java) ?: return
            val chinese = LocaleList.forLanguageTags(LANGUAGE_TAG)
            if (manager.applicationLocales != chinese) manager.applicationLocales = chinese
        } catch (_: RuntimeException) {
            // A vendor locale-service failure must not block opening LINKX.
            Log.w("LinkxLocale", "Unable to synchronize app language")
        }
    }
}

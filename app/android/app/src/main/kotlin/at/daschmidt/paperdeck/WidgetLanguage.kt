package at.daschmidt.paperdeck

import android.content.Context
import android.content.SharedPreferences
import android.content.res.Configuration
import java.util.Locale

/** The language chosen in the app (`pd_lang`, lib/features/widget/widget_snapshot.dart); null = follow the system. */
internal fun widgetLocale(prefs: SharedPreferences): Locale? =
    prefs.getString("pd_lang", null)?.takeIf { it.isNotEmpty() }?.let { Locale.forLanguageTag(it) }

/**
 * A context whose strings are in the app language. Widget providers must set every text from it: strings referenced by
 * a layout are resolved by the launcher in the system language.
 */
internal fun Context.forWidgetLocale(locale: Locale?): Context {
    if (locale == null) return this
    val configuration = Configuration(resources.configuration)
    configuration.setLocale(locale)
    return createConfigurationContext(configuration)
}

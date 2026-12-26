package at.daschmidt.paperdeck

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.net.Uri
import android.os.Bundle
import android.text.format.DateFormat
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONArray
import java.text.NumberFormat
import java.util.Date
import java.util.Locale

/**
 * Home-screen widget. The Flutter app stores a snapshot (lib/features/widget/widget_snapshot.dart) in the
 * home_widget SharedPreferences and sends APPWIDGET_UPDATE; this class only renders it. No network access, no
 * secrets: the snapshot holds counts, an account label and (optionally) up to three inbox titles.
 *
 * Taps start MainActivity with a paperdeck-widget:// URI (lib/features/widget/widget_actions.dart).
 */
class PaperdeckWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(context: Context, manager: AppWidgetManager, appWidgetIds: IntArray) {
        for (id in appWidgetIds) manager.updateAppWidget(id, render(context, manager.getAppWidgetOptions(id)))
    }

    // Resizing: pick the layout that fits the new size.
    override fun onAppWidgetOptionsChanged(
        context: Context,
        manager: AppWidgetManager,
        appWidgetId: Int,
        newOptions: Bundle
    ) {
        manager.updateAppWidget(appWidgetId, render(context, newOptions))
    }

    private enum class Size { SMALL, MEDIUM, LARGE }

    private fun render(context: Context, options: Bundle): RemoteViews {
        val prefs = HomeWidgetPlugin.getData(context)
        val signedIn = prefs.getString(KEY_STATE, null) == "signed_in"
        val inbox = number(prefs.all[KEY_INBOX])
        val total = number(prefs.all[KEY_TOTAL])
        val updated = number(prefs.all[KEY_UPDATED])
        val newAt = number(prefs.all[KEY_NEW_AT])
        val showTitles = prefs.getBoolean(KEY_TITLES, false)
        val accountId = prefs.getString(KEY_ACCOUNT_ID, "") ?: ""
        val documents = parseDocuments(prefs.getString(KEY_DOCS, "[]"))
        val locale = widgetLocale(prefs)
        val texts = context.forWidgetLocale(locale)

        val width = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250)
        val height = options.getInt(AppWidgetManager.OPTION_APPWIDGET_MAX_HEIGHT, 110)
        val size = when {
            width < 180 || height < 90 -> Size.SMALL
            // The title list only appears when it has something to show.
            height >= 150 && signedIn && showTitles && (documents.isNotEmpty() || inbox == 0L) -> Size.LARGE
            else -> Size.MEDIUM
        }
        val views = RemoteViews(
            context.packageName,
            when (size) {
                Size.SMALL -> R.layout.widget_small
                Size.MEDIUM -> R.layout.widget_medium
                Size.LARGE -> R.layout.widget_large
            }
        )

        views.setTextViewText(R.id.widget_label_signed_out, texts.getString(R.string.widget_signed_out))
        views.setTextViewText(R.id.widget_label_signed_out_hint, texts.getString(R.string.widget_signed_out_hint))
        views.setOnClickPendingIntent(R.id.widget_root, launch(context, "open"))
        if (!signedIn) {
            views.setViewVisibility(R.id.widget_content, View.GONE)
            views.setViewVisibility(R.id.widget_signed_out, View.VISIBLE)
            return views
        }
        views.setViewVisibility(R.id.widget_content, View.VISIBLE)
        views.setViewVisibility(R.id.widget_signed_out, View.GONE)

        views.setTextViewText(R.id.widget_new, texts.getString(R.string.widget_new))
        views.setTextViewText(R.id.widget_label_inbox, texts.getString(R.string.widget_inbox))
        views.setTextViewText(R.id.widget_label_documents, texts.getString(R.string.widget_documents))

        val numbers = NumberFormat.getIntegerInstance(locale ?: Locale.getDefault())
        views.setTextViewText(R.id.widget_inbox_count, numbers.format(inbox))
        views.setTextViewText(R.id.widget_docs_count, numbers.format(total))
        views.setViewVisibility(R.id.widget_new, if (newAt > updated) View.VISIBLE else View.GONE)
        views.setOnClickPendingIntent(R.id.widget_tile_inbox, launch(context, "inbox"))
        views.setOnClickPendingIntent(R.id.widget_tile_docs, launch(context, "open"))
        if (size == Size.SMALL) return views

        views.setTextViewText(R.id.widget_btn_scan, texts.getString(R.string.widget_scan))
        views.setTextViewText(R.id.widget_btn_upload, texts.getString(R.string.widget_upload))

        views.setTextViewText(R.id.widget_account, prefs.getString(KEY_ACCOUNT, "") ?: "")
        if (updated > 0) {
            val time = DateFormat.getTimeFormat(context).format(Date(updated))
            views.setTextViewText(R.id.widget_updated, texts.getString(R.string.widget_updated, time))
        } else {
            views.setTextViewText(R.id.widget_updated, "")
        }
        views.setOnClickPendingIntent(R.id.widget_header, launch(context, "open"))
        views.setOnClickPendingIntent(R.id.widget_btn_scan, launch(context, "scan"))
        views.setOnClickPendingIntent(R.id.widget_btn_upload, launch(context, "upload"))

        if (size == Size.LARGE) {
            val rows = intArrayOf(R.id.widget_row_1, R.id.widget_row_2, R.id.widget_row_3)
            for ((i, row) in rows.withIndex()) {
                val doc = documents.getOrNull(i)
                if (doc != null) {
                    views.setViewVisibility(row, View.VISIBLE)
                    views.setTextViewText(row, doc.second)
                    val account = if (accountId.isEmpty()) "" else "?account=" + Uri.encode(accountId)
                    views.setOnClickPendingIntent(row, launch(context, "document/${doc.first}$account"))
                } else if (i == 0 && inbox == 0L) {
                    views.setViewVisibility(row, View.VISIBLE)
                    views.setTextViewText(row, texts.getString(R.string.widget_inbox_empty))
                    views.setOnClickPendingIntent(row, launch(context, "inbox"))
                } else {
                    views.setViewVisibility(row, View.GONE)
                }
            }
        }
        return views
    }

    /** Explicit, immutable PendingIntent to MainActivity; [target] is the part after paperdeck-widget://. */
    private fun launch(context: Context, target: String): PendingIntent =
        HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, Uri.parse("$SCHEME://$target"))

    private fun parseDocuments(json: String?): List<Pair<Long, String>> = try {
        val array = JSONArray(json ?: "[]")
        (0 until minOf(array.length(), 3)).map {
            val item = array.getJSONObject(it)
            item.getLong("id") to item.getString("title")
        }
    } catch (e: Exception) {
        emptyList()
    }

    // Dart ints arrive as Integer or Long depending on size.
    private fun number(value: Any?): Long = (value as? Number)?.toLong() ?: 0L

    private companion object {
        const val SCHEME = "paperdeck-widget"
        const val KEY_STATE = "pd_state"
        const val KEY_ACCOUNT_ID = "pd_account_id"
        const val KEY_ACCOUNT = "pd_account"
        const val KEY_INBOX = "pd_inbox"
        const val KEY_TOTAL = "pd_total"
        const val KEY_UPDATED = "pd_updated"
        const val KEY_NEW_AT = "pd_new_at"
        const val KEY_TITLES = "pd_titles"
        const val KEY_DOCS = "pd_docs"
    }
}

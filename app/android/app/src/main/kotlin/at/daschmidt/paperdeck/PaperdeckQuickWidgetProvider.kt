package at.daschmidt.paperdeck

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.net.Uri
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin
import java.text.NumberFormat
import java.util.Locale

/**
 * Quick-access bar: Scan and Search buttons plus the inbox count. Reads the same snapshot as
 * [PaperdeckWidgetProvider]; taps start MainActivity with paperdeck-widget:// URIs (lib/features/widget/widget_actions.dart).
 */
class PaperdeckQuickWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(context: Context, manager: AppWidgetManager, appWidgetIds: IntArray) {
        val prefs = HomeWidgetPlugin.getData(context)
        val signedIn = prefs.getString("pd_state", null) == "signed_in"
        val inbox = (prefs.all["pd_inbox"] as? Number)?.toLong() ?: 0L
        val locale = widgetLocale(prefs)
        val texts = context.forWidgetLocale(locale)
        for (id in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.widget_quick)
            views.setOnClickPendingIntent(R.id.quick_scan, launch(context, if (signedIn) "scan" else "open"))
            views.setOnClickPendingIntent(R.id.quick_search, launch(context, if (signedIn) "search" else "open"))
            views.setOnClickPendingIntent(R.id.quick_inbox, launch(context, if (signedIn) "inbox" else "open"))
            views.setContentDescription(R.id.quick_scan, texts.getString(R.string.widget_scan))
            views.setContentDescription(R.id.quick_search, texts.getString(R.string.widget_search))
            views.setTextViewText(R.id.widget_label_inbox, texts.getString(R.string.widget_inbox))
            // "–" until the app has published a snapshot (or when signed out).
            views.setTextViewText(
                R.id.quick_inbox_count,
                if (signedIn) NumberFormat.getIntegerInstance(locale ?: Locale.getDefault()).format(inbox) else texts.getString(R.string.widget_count_unknown)
            )
            manager.updateAppWidget(id, views)
        }
    }

    private fun launch(context: Context, target: String): PendingIntent =
        HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, Uri.parse("paperdeck-widget://$target"))
}

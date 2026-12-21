package at.daschmidt.paperdeck

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin

/**
 * Quick-access bar (Scannen · Suchen · Posteingang). Reads the same snapshot as [PaperdeckWidgetProvider] for the
 * inbox badge; taps start MainActivity with paperdeck-widget:// URIs (lib/features/widget/widget_actions.dart).
 */
class PaperdeckQuickWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(context: Context, manager: AppWidgetManager, appWidgetIds: IntArray) {
        val prefs = HomeWidgetPlugin.getData(context)
        val signedIn = prefs.getString("pd_state", null) == "signed_in"
        val inbox = (prefs.all["pd_inbox"] as? Number)?.toLong() ?: 0L
        for (id in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.widget_quick)
            views.setOnClickPendingIntent(R.id.quick_scan, launch(context, if (signedIn) "scan" else "open"))
            views.setOnClickPendingIntent(R.id.quick_search, launch(context, if (signedIn) "search" else "open"))
            views.setOnClickPendingIntent(R.id.quick_inbox, launch(context, if (signedIn) "inbox" else "open"))
            if (signedIn && inbox > 0) {
                views.setViewVisibility(R.id.quick_inbox_badge, View.VISIBLE)
                views.setTextViewText(R.id.quick_inbox_badge, if (inbox > 99) "99+" else inbox.toString())
            } else {
                views.setViewVisibility(R.id.quick_inbox_badge, View.GONE)
            }
            manager.updateAppWidget(id, views)
        }
    }

    private fun launch(context: Context, target: String): PendingIntent =
        HomeWidgetLaunchIntent.getActivity(context, MainActivity::class.java, Uri.parse("paperdeck-widget://$target"))
}

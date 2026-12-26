package at.daschmidt.paperdeck

import android.app.Activity
import io.flutter.embedding.engine.FlutterEngine

/** Google Play updates the app: this distribution has no self-updater (see src/github). */
object Updater {
    fun register(activity: Activity, flutterEngine: FlutterEngine) = Unit
}

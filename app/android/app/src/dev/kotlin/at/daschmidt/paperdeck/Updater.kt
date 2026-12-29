package at.daschmidt.paperdeck

import android.app.Activity
import io.flutter.embedding.engine.FlutterEngine

/** Test build: no self-updater, because every GitHub release is the regular app (see src/github). */
object Updater {
    fun register(activity: Activity, flutterEngine: FlutterEngine) = Unit
}

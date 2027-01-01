package at.daschmidt.paperdeck

import android.content.Context
import android.os.Handler
import android.os.Looper
import com.it_nomads.fluttersecurestorage.FlutterSecureStoragePlugin
import com.tekartik.sqflite.SqflitePlugin
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.sharedpreferences.SharedPreferencesPlugin
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

/**
 * The headless Flutter engine behind PaperdeckDocumentsProvider (Dart side: lib/features/documents_provider).
 *
 * The Paperless client, the accounts and the TLS handling (pinned certificates, own CA, client certificates) exist
 * only in Dart, so the provider asks Dart instead of repeating them here. One engine is started on the first call and
 * kept for as long as the process lives.
 *
 * Threads: everything about the engine happens on the main thread, which is also the one Dart runs on. Callers are
 * binder threads; they wait on a [Reply]. Waiting on the main thread would block the very code that answers, so
 * [Reply.await] refuses to.
 */
internal object DartBridge {
    private const val CHANNEL = "paperdeck/documents_provider"

    /** Has to be declared in lib/main.dart. */
    private const val ENTRY_POINT = "documentsProviderMain"
    private const val START_TIMEOUT_MS = 30_000L

    /** Errors raised here, next to the names of ProviderError in Dart. */
    const val ERROR_TIMEOUT = "timeout"
    private const val ERROR_UNAVAILABLE = "unavailable"

    private val main = Handler(Looper.getMainLooper())

    // Main thread only.
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var starting = false
    private var ready = false
    private val waiting = mutableListOf<(MethodChannel?) -> Unit>()

    /** The answer to one call: either a value or an error code. Completes exactly once. */
    class Reply internal constructor(private val onDone: (Reply) -> Unit) {
        private val completed = AtomicBoolean()
        private val latch = CountDownLatch(1)

        @Volatile
        var value: Any? = null
            private set

        @Volatile
        var error: String? = null
            private set

        /** [onDone] runs before waiting threads continue, so they see its effects. */
        internal fun complete(value: Any?, error: String?) {
            if (!completed.compareAndSet(false, true)) return
            this.value = value
            this.error = error
            try {
                onDone(this)
            } finally {
                latch.countDown()
            }
        }

        /** Stops waiting (the caller cancelled); a later answer is ignored. */
        fun abandon() = complete(null, ERROR_TIMEOUT)

        /** False if there is no answer after [timeoutMs], and right away on the main thread. */
        fun await(timeoutMs: Long): Boolean =
            Looper.myLooper() != Looper.getMainLooper() && latch.await(timeoutMs, TimeUnit.MILLISECONDS)
    }

    /**
     * Calls [method] in Dart from any thread. The reply completes with [ERROR_TIMEOUT] after [timeoutMs], which
     * includes the time the engine needs to start. [onDone] runs on completion, usually on the main thread.
     */
    fun call(
        context: Context,
        method: String,
        arguments: Map<String, Any?>,
        timeoutMs: Long,
        onDone: (Reply) -> Unit = {},
    ): Reply {
        val reply = Reply(onDone)
        val app = context.applicationContext
        main.postDelayed({ reply.complete(null, ERROR_TIMEOUT) }, timeoutMs)
        main.post {
            whenReady(app) { channel ->
                if (channel == null) {
                    reply.complete(null, ERROR_UNAVAILABLE)
                    return@whenReady
                }
                channel.invokeMethod(method, arguments, object : MethodChannel.Result {
                    override fun success(result: Any?) = reply.complete(result, null)

                    override fun error(errorCode: String, errorMessage: String?, errorDetails: Any?) =
                        reply.complete(null, errorCode)

                    override fun notImplemented() = reply.complete(null, ERROR_UNAVAILABLE)
                })
            }
        }
        return reply
    }

    /** Runs [action] with the channel once Dart listens, or with null if the engine does not start. Keeps the order. */
    private fun whenReady(app: Context, action: (MethodChannel?) -> Unit) {
        if (ready) {
            action(channel)
            return
        }
        waiting.add(action)
        if (starting) return
        starting = true
        main.postDelayed(startTimeout, START_TIMEOUT_MS)
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(app)
            // Loads the engine in the background instead of blocking the main thread.
            loader.ensureInitializationCompleteAsync(app, null, main) {
                // The start may have timed out in the meantime, and another one may already have got here.
                if (starting && engine == null) start(app, loader.findAppBundlePath())
            }
        } catch (_: Throwable) { // Also an UnsatisfiedLinkError: a broken engine must not take the picker down.
            fail()
        }
    }

    private fun start(app: Context, bundlePath: String) {
        try {
            // Only the plugins the Dart side uses, not all of them: the UnifiedPush plugin counts its instances to find
            // out whether the app is running. Registered here, it would leave background pushes without a receiver for
            // as long as this process lives.
            val engine = FlutterEngine(app, null, false)
            this.engine = engine
            engine.plugins.add(SharedPreferencesPlugin())
            engine.plugins.add(FlutterSecureStoragePlugin())
            engine.plugins.add(SqflitePlugin())
            val channel = MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            this.channel = channel
            channel.setMethodCallHandler { call, result ->
                if (call.method == "ready") {
                    result.success(app.cacheDir.absolutePath)
                    started()
                } else {
                    result.notImplemented()
                }
            }
            engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(bundlePath, ENTRY_POINT))
        } catch (_: Throwable) {
            fail()
        }
    }

    private fun started() {
        main.removeCallbacks(startTimeout)
        starting = false
        ready = true
        drain(channel)
    }

    private val startTimeout = Runnable { fail() }

    /** Gives up on this engine; the next call tries again with a new one. */
    private fun fail() {
        main.removeCallbacks(startTimeout)
        starting = false
        ready = false
        channel = null
        engine?.destroy()
        engine = null
        drain(null)
    }

    private fun drain(channel: MethodChannel?) {
        val actions = waiting.toList()
        waiting.clear()
        actions.forEach { it(channel) }
    }
}

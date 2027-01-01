package at.daschmidt.paperdeck

import android.content.Context
import android.content.res.AssetFileDescriptor
import android.database.Cursor
import android.database.MatrixCursor
import android.graphics.Point
import android.net.Uri
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.provider.DocumentsContract.Root
import android.provider.DocumentsProvider
import es.antonborri.home_widget.HomeWidgetPlugin
import java.io.File
import java.io.FileNotFoundException
import java.util.concurrent.atomic.AtomicInteger

/**
 * Paperdeck in Android's file picker (Storage Access Framework): browse, search and open documents, read-only.
 *
 * This class only translates between Android and Dart (DartBridge, lib/features/documents_provider): ids, folders,
 * access rules and downloads are decided there. That includes the app lock: Dart refuses every call while it is on.
 *
 * Listings use the picker's loading pattern: a call waits a moment for Dart and otherwise returns what it has, marked
 * with EXTRA_LOADING, and notifies the picker when the answer arrives. Most folders therefore appear at once, while a
 * slow server shows a progress bar instead of a frozen picker. Everything else simply waits for its answer.
 *
 * Android only: the iOS counterpart would be a File Provider extension, which the app does not have.
 */
class PaperdeckDocumentsProvider : DocumentsProvider() {
    override fun onCreate(): Boolean = true

    // ------------------------------------------------------------------ roots and single rows

    override fun queryRoots(projection: Array<out String>?): Cursor {
        val context = requireAppContext()
        val cursor = MatrixCursor(projection ?: ROOT_COLUMNS)
        cursor.setNotificationUri(context.contentResolver, rootsUri(context))
        // The picker asks all providers when it opens. If the engine is too slow for it, it is told to ask again.
        val gaveUp = AtomicInteger()
        val reply = DartBridge.call(context, "roots", emptyMap(), LISTING_TIMEOUT_MS) {
            if (gaveUp.get() != 0 && it.error == null) notify(context, rootsUri(context), 0)
        }
        if (!reply.await(ANSWER_TIMEOUT_MS)) {
            gaveUp.set(1)
            return cursor
        }
        for (root in rows(reply.value)) {
            val local = root["local"] == true
            cursor.newRow()
                .add(Root.COLUMN_ROOT_ID, root["id"])
                .add(Root.COLUMN_DOCUMENT_ID, root["documentId"])
                .add(Root.COLUMN_TITLE, context.getString(R.string.app_name))
                .add(Root.COLUMN_SUMMARY, if (local) texts().getString(R.string.provider_scans) else root["summary"])
                .add(Root.COLUMN_ICON, R.mipmap.ic_launcher)
                .add(
                    Root.COLUMN_FLAGS,
                    Root.FLAG_SUPPORTS_RECENTS or Root.FLAG_SUPPORTS_IS_CHILD or
                        // The picker's "Recent" screen shows the files of local roots only.
                        if (local) Root.FLAG_LOCAL_ONLY else Root.FLAG_SUPPORTS_SEARCH,
                )
        }
        return cursor
    }

    override fun queryDocument(documentId: String, projection: Array<out String>?): Cursor {
        val row = ask("document", mapOf("id" to documentId)) as? Map<*, *> ?: throw FileNotFoundException()
        return MatrixCursor(projection ?: DOCUMENT_COLUMNS).also { addDocument(it, row, texts()) }
    }

    override fun isChildDocument(parentDocumentId: String, documentId: String): Boolean = try {
        ask("isChild", mapOf("parent" to parentDocumentId, "child" to documentId)) == true
    } catch (_: FileNotFoundException) {
        false
    }

    // ------------------------------------------------------------------ listings

    override fun queryChildDocuments(
        parentDocumentId: String,
        projection: Array<out String>?,
        sortOrder: String?,
    ): Cursor = if (parentDocumentId == SCANS) scans(scansFolderUri(requireAppContext()), projection) else listing(
        DocumentsContract.buildChildDocumentsUri(authority(requireAppContext()), parentDocumentId),
        "children",
        mapOf("id" to parentDocumentId),
        projection,
    )

    override fun queryRecentDocuments(
        rootId: String,
        projection: Array<out String>?,
    ): Cursor = if (rootId == SCANS) scans(recentScansUri(requireAppContext()), projection) else listing(
        DocumentsContract.buildRecentDocumentsUri(authority(requireAppContext()), rootId),
        "recent",
        mapOf("root" to rootId),
        projection,
    )

    override fun querySearchDocuments(rootId: String, query: String, projection: Array<out String>?): Cursor = listing(
        DocumentsContract.buildSearchDocumentsUri(authority(requireAppContext()), rootId, query),
        "search",
        mapOf("root" to rootId, "query" to query),
        projection,
    )

    /**
     * The scans kept on this device. Neither remembered (a new scan has to show up at once) nor answered with
     * EXTRA_LOADING: the picker calls this in the background. [uri] is the one [scansChanged] notifies.
     */
    private fun scans(uri: Uri, projection: Array<out String>?): Cursor {
        val cursor = MatrixCursor(projection ?: DOCUMENT_COLUMNS)
        cursor.setNotificationUri(requireAppContext().contentResolver, uri)
        val answer = ask("children", mapOf("id" to SCANS)) as? Map<*, *>
        val texts = texts()
        for (row in rows(answer?.get("rows"))) addDocument(cursor, row, texts)
        return cursor
    }

    /** One folder, search or recent list in memory. Guarded by [listings]. */
    private class Listing {
        var rows: List<Map<*, *>> = emptyList()

        /** The server could not be asked: shown as a message above the (empty) list. */
        var problem: String? = null

        /** No such folder, or no access to it. */
        var failed = false
        var loadedAt = 0L
        var pending: DartBridge.Reply? = null

        /** When a cursor with EXTRA_LOADING was handed out last, 0 if nobody waits for a notification. */
        var loadingSince = 0L

        fun isFresh(now: Long): Boolean =
            loadedAt != 0L && now - loadedAt < if (failed || problem != null) RETRY_MS else FRESH_MS
    }

    private fun listing(
        uri: Uri,
        method: String,
        arguments: Map<String, Any?>,
        projection: Array<out String>?,
    ): Cursor {
        val context = requireAppContext()
        val cursor = MatrixCursor(projection ?: DOCUMENT_COLUMNS)
        // Before the call, so that no notification is missed.
        cursor.setNotificationUri(context.contentResolver, uri)
        val (listing, pending) = synchronized(listings) {
            val entry = listings.getOrPut(uri.toString()) { Listing() }
            if (entry.pending == null && !entry.isFresh(SystemClock.elapsedRealtime())) {
                entry.pending = DartBridge.call(context, method, arguments, LISTING_TIMEOUT_MS) {
                    loaded(context, uri, entry, it)
                }
            }
            Pair(entry, entry.pending)
        }
        pending?.await(QUICK_ANSWER_MS)
        val texts = texts()
        synchronized(listings) {
            val extras = Bundle()
            if (listing.pending != null) {
                listing.loadingSince = SystemClock.elapsedRealtime()
                extras.putBoolean(DocumentsContract.EXTRA_LOADING, true)
            } else if (listing.failed) {
                throw FileNotFoundException("Folder not available")
            } else {
                listing.problem?.let { extras.putString(DocumentsContract.EXTRA_ERROR, problemText(texts, it)) }
            }
            for (row in listing.rows) addDocument(cursor, row, texts)
            cursor.extras = extras
        }
        return cursor
    }

    private fun loaded(context: Context, uri: Uri, listing: Listing, reply: DartBridge.Reply) {
        synchronized(listings) {
            val now = SystemClock.elapsedRealtime()
            val answer = reply.value as? Map<*, *>
            listing.pending = null
            listing.loadedAt = now
            listing.rows = rows(answer?.get("rows"))
            listing.problem = if (reply.error == DartBridge.ERROR_TIMEOUT) "offline" else answer?.get("error") as? String
            listing.failed = answer == null && listing.problem == null
            if (listing.loadingSince == 0L) return
            // The picker starts listening only after it has received the cursor. Give it that moment, or it would miss
            // the notification and show the progress bar forever.
            val delay = (listing.loadingSince + LISTENER_DELAY_MS - now).coerceAtLeast(0)
            listing.loadingSince = 0L
            notify(context, uri, delay)
        }
    }

    // ------------------------------------------------------------------ files

    override fun openDocument(documentId: String, mode: String, signal: CancellationSignal?): ParcelFileDescriptor {
        if (mode != "r") throw UnsupportedOperationException("Paperdeck documents are read-only")
        return readOnly(file("open", documentId, signal, DOWNLOAD_TIMEOUT_MS))
    }

    override fun openDocumentThumbnail(
        documentId: String,
        sizeHint: Point?,
        signal: CancellationSignal?,
    ): AssetFileDescriptor = AssetFileDescriptor(
        readOnly(file("thumbnail", documentId, signal, ANSWER_TIMEOUT_MS)),
        0,
        AssetFileDescriptor.UNKNOWN_LENGTH,
    )

    private fun readOnly(file: File) = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)

    /** Has Dart provide the file; cancels its download when the caller gives up or it takes too long. */
    private fun file(method: String, documentId: String, signal: CancellationSignal?, timeoutMs: Long): File {
        signal?.throwIfCanceled()
        val context = requireAppContext()
        val request = requests.incrementAndGet()
        val reply = DartBridge.call(context, method, mapOf("id" to documentId, "request" to request), timeoutMs) {
            if (it.error == DartBridge.ERROR_TIMEOUT) {
                DartBridge.call(context, "cancel", mapOf("request" to request), ANSWER_TIMEOUT_MS)
            }
        }
        signal?.setOnCancelListener { reply.abandon() }
        val answered = reply.await(timeoutMs)
        signal?.setOnCancelListener(null)
        signal?.throwIfCanceled()
        val path = if (answered) reply.value as? String else null
        return File(path ?: throw FileNotFoundException("Document not available"))
    }

    // ------------------------------------------------------------------ helpers

    /** Waits for an answer; every error is a FileNotFoundException, which Android passes on to the calling app. */
    private fun ask(method: String, arguments: Map<String, Any?>): Any? {
        val reply = DartBridge.call(requireAppContext(), method, arguments, ANSWER_TIMEOUT_MS)
        if (!reply.await(ANSWER_TIMEOUT_MS) || reply.error != null) throw FileNotFoundException("Document not available")
        return reply.value
    }

    private fun requireAppContext(): Context =
        context?.applicationContext ?: throw FileNotFoundException("Provider not ready")

    /** Strings in the language chosen in the app, like the widgets. */
    private fun texts(): Context = requireAppContext().let {
        it.forWidgetLocale(widgetLocale(HomeWidgetPlugin.getData(it)))
    }

    private fun rows(value: Any?): List<Map<*, *>> = (value as? List<*>)?.filterIsInstance<Map<*, *>>() ?: emptyList()

    /** A row of DocumentsProviderService: a document, or a folder named by Dart or by its fixed `node`. */
    private fun addDocument(cursor: MatrixCursor, row: Map<*, *>, texts: Context) {
        val isDocument = row["node"] == "doc"
        cursor.newRow()
            .add(Document.COLUMN_DOCUMENT_ID, row["id"])
            .add(Document.COLUMN_DISPLAY_NAME, row["name"] ?: folderName(row["node"], texts))
            .add(Document.COLUMN_MIME_TYPE, if (isDocument) row["mimeType"] else Document.MIME_TYPE_DIR)
            .add(Document.COLUMN_SIZE, row["size"])
            .add(Document.COLUMN_LAST_MODIFIED, row["modified"])
            .add(
                Document.COLUMN_FLAGS,
                when {
                    isDocument -> if (row["thumbnail"] == false) 0 else Document.FLAG_SUPPORTS_THUMBNAIL
                    row["byDate"] == true -> Document.FLAG_DIR_PREFERS_LAST_MODIFIED
                    else -> 0
                },
            )
    }

    /** Names of ProviderNode in Dart. */
    private fun folderName(node: Any?, texts: Context): String = texts.getString(
        when (node) {
            "recent" -> R.string.provider_recent
            "inbox" -> R.string.provider_inbox
            "offline" -> R.string.provider_offline
            "tags" -> R.string.provider_tags
            "correspondents" -> R.string.provider_correspondents
            "types" -> R.string.provider_types
            "views" -> R.string.provider_views
            SCANS -> R.string.provider_scans
            else -> R.string.app_name
        }
    )

    /** Names of ProviderError in Dart. */
    private fun problemText(texts: Context, problem: String): String = texts.getString(
        when (problem) {
            "offline" -> R.string.provider_error_offline
            "auth" -> R.string.provider_error_auth
            else -> R.string.provider_error
        }
    )

    companion object {
        /** DocumentsProviderService.scansId: root and folder of the scans kept on this device. */
        private const val SCANS = "scans"

        // Android reports a provider as not responding when the picker waits for it for 20 seconds, so everything the
        // picker waits for stays below that.
        private const val ANSWER_TIMEOUT_MS = 15_000L
        private const val QUICK_ANSWER_MS = 3_000L

        // Nobody is blocked by these two: the picker shows its progress bar, and an app that opens a document expects
        // a download. Longer than the HTTP timeouts in Dart, which normally answer first.
        private const val LISTING_TIMEOUT_MS = 90_000L
        private const val DOWNLOAD_TIMEOUT_MS = 5 * 60_000L

        private const val FRESH_MS = 30_000L
        private const val RETRY_MS = 3_000L
        private const val LISTENER_DELAY_MS = 500L
        private const val MAX_LISTINGS = 32

        private val ROOT_COLUMNS = arrayOf(
            Root.COLUMN_ROOT_ID,
            Root.COLUMN_DOCUMENT_ID,
            Root.COLUMN_TITLE,
            Root.COLUMN_SUMMARY,
            Root.COLUMN_ICON,
            Root.COLUMN_FLAGS,
        )
        private val DOCUMENT_COLUMNS = arrayOf(
            Document.COLUMN_DOCUMENT_ID,
            Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_MIME_TYPE,
            Document.COLUMN_SIZE,
            Document.COLUMN_LAST_MODIFIED,
            Document.COLUMN_FLAGS,
        )

        private val main = Handler(Looper.getMainLooper())
        private val requests = AtomicInteger()

        /** By URI, least recently used first. */
        private val listings = object : LinkedHashMap<String, Listing>(16, 0.75f, true) {
            override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Listing>?): Boolean =
                size > MAX_LISTINGS
        }

        private fun authority(context: Context) = "${context.packageName}.documents"

        private fun rootsUri(context: Context): Uri = DocumentsContract.buildRootsUri(authority(context))

        private fun scansFolderUri(context: Context): Uri =
            DocumentsContract.buildChildDocumentsUri(authority(context), SCANS)

        private fun recentScansUri(context: Context): Uri =
            DocumentsContract.buildRecentDocumentsUri(authority(context), SCANS)

        private fun notify(context: Context, uri: Uri, delayMs: Long) {
            main.postDelayed({ context.contentResolver.notifyChange(uri, null) }, delayMs)
        }

        /**
         * A new scan was kept. Leaves the roots alone: the picker would throw away its copy of them and have to wait
         * for the engine the next time it opens.
         */
        fun scansChanged(context: Context) {
            notify(context, recentScansUri(context), 0)
            notify(context, scansFolderUri(context), 0)
        }

        /** Forgets every listing (they may belong to a removed account) and has the picker ask for the roots again. */
        fun rootsChanged(context: Context) {
            synchronized(listings) { listings.clear() }
            notify(context, rootsUri(context), 0)
        }
    }
}

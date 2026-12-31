package at.daschmidt.paperdeck

import androidx.core.content.FileProvider

/** Serves cacheDir/picked/ to the app that asked for a document (see PickActivity). */
class PickedFileProvider : FileProvider()

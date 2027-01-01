package com.example.observant

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Typeface
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.os.Process
import android.os.SystemClock
import android.os.Trace
import android.os.Environment
import android.provider.MediaStore
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.URLConnection

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "observant/notification_sounds"
        private const val LEGACY_STORAGE_PERMISSION_REQUEST = 4207
    }

    private data class PendingLegacySound(
        val source: File,
        val soundId: String,
        val result: MethodChannel.Result,
    )

    private var pendingLegacySound: PendingLegacySound? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            NotesEditorWebViewPlatformViewFactory.VIEW_TYPE,
            NotesEditorWebViewPlatformViewFactory(
                flutterEngine.dartExecutor.binaryMessenger,
                applicationContext.assets,
            ),
        )

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "observant/quran_perfetto")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getTraceMetadata" -> {
                        val sdk = Build.VERSION.SDK_INT
                        val power = getSystemService(Context.POWER_SERVICE) as PowerManager
                        result.success(mapOf(
                            "trace_supported" to (sdk >= Build.VERSION_CODES.Q),
                            "api_level" to sdk, "manufacturer" to Build.MANUFACTURER,
                            "brand" to Build.BRAND, "model" to Build.MODEL,
                            "device" to Build.DEVICE, "fingerprint" to Build.FINGERPRINT,
                            "package_name" to packageName,
                            "process_name" to if (sdk >= Build.VERSION_CODES.P) android.app.Application.getProcessName() else packageName,
                            "pid" to Process.myPid(),
                            "elapsed_realtime_ns" to SystemClock.elapsedRealtimeNanos(),
                            "uptime_ms" to SystemClock.uptimeMillis(),
                            "thermal_status" to if (sdk >= Build.VERSION_CODES.Q) power.currentThermalStatus else null,
                        ))
                    }
                    "beginAsyncSection" -> {
                        val name = call.argument<String>("name")
                        val cookie = call.argument<Int>("cookie")
                        if (name.isNullOrBlank() || name.length > 127 || cookie == null) result.error("invalid_trace_marker", "Invalid async trace marker", null)
                        else if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) result.success(mapOf("supported" to false))
                        else { Trace.beginAsyncSection(name, cookie); result.success(mapOf("supported" to true, "elapsed_realtime_ns" to SystemClock.elapsedRealtimeNanos())) }
                    }
                    "endAsyncSection" -> {
                        val name = call.argument<String>("name")
                        val cookie = call.argument<Int>("cookie")
                        if (name.isNullOrBlank() || cookie == null) result.error("invalid_trace_marker", "Invalid async trace marker", null)
                        else if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) result.success(null)
                        else { Trace.endAsyncSection(name, cookie); result.success(mapOf("elapsed_realtime_ns" to SystemClock.elapsedRealtimeNanos())) }
                    }
                    "instant" -> {
                        val name = call.argument<String>("name")
                        if (name.isNullOrBlank() || name.length > 127) result.error("invalid_trace_marker", "Invalid instant trace marker", null)
                        else if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) result.success(null)
                        else { Trace.beginSection(name); Trace.endSection(); result.success(mapOf("elapsed_realtime_ns" to SystemClock.elapsedRealtimeNanos())) }
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method != "getNotificationSoundUri") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }

                val path = call.argument<String>("path")
                val soundId = call.argument<String>("soundId")
                if (path.isNullOrBlank() || soundId.isNullOrBlank()) {
                    result.error("invalid_arguments", "Missing audio path or sound ID", null)
                    return@setMethodCallHandler
                }

                val source = File(path)
                if (!source.isFile || !source.canRead()) {
                    result.error("missing_audio", "The selected audio file is unavailable", null)
                    return@setMethodCallHandler
                }

                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q &&
                    checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) != PackageManager.PERMISSION_GRANTED
                ) {
                    pendingLegacySound = PendingLegacySound(source, soundId, result)
                    requestPermissions(
                        arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE),
                        LEGACY_STORAGE_PERMISSION_REQUEST,
                    )
                    return@setMethodCallHandler
                }
                prepareSoundAsync(source, soundId, result)
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "observant/notes_clipboard")
            .setMethodCallHandler { call, result ->
                if (call.method != "readClipboard") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                try {
                    val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                    val item = clipboard.primaryClip
                        ?.takeIf { it.itemCount > 0 }
                        ?.getItemAt(0)
                    // Do not coerce URI-only clipboard items into text. Returning
                    // hasUri lets Flutter Quill retain its normal image/file paste
                    // path instead of inserting a content:// string in the note.
                    val plainText = item?.text?.toString()
                    val htmlText = item?.htmlText
                    val hasUri = item?.uri != null
                    result.success(mapOf(
                        "text" to plainText,
                        "html" to htmlText,
                        "hasUri" to hasUri,
                    ))
                } catch (error: Exception) {
                    result.error(
                        "clipboard_read_error",
                        "Unable to read clipboard content",
                        error.message,
                    )
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "observant/system_fonts")
            .setMethodCallHandler { call, result ->
                if (call.method == "getAvailableFontFamilies") {
                    result.success(getAvailableSystemFontFamilies())
                } else {
                    result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "observant/notes_files")
            .setMethodCallHandler { call, result ->
                if (call.method != "openFile") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }

                val path = call.argument<String>("path")
                if (path.isNullOrBlank()) {
                    result.error("invalid_arguments", "Missing note attachment path", null)
                    return@setMethodCallHandler
                }
                openNoteAttachment(
                    path = path,
                    mimeType = call.argument<String>("mimeType"),
                    displayName = call.argument<String>("displayName"),
                    result = result,
                )
            }
    }

    private fun openNoteAttachment(
        path: String,
        mimeType: String?,
        displayName: String?,
        result: MethodChannel.Result,
    ) {
        try {
            val source = File(path).canonicalFile
            if (!source.isFile || !source.canRead()) {
                result.error("missing_attachment", "The selected note attachment is unavailable", null)
                return
            }

            // NoteFileStore saves media with path_provider's
            // getApplicationDocumentsDirectory(), which on Android is
            // <dataDir>/app_flutter (NOT filesDir, which is <dataDir>/files).
            // Only files inside the notes media folders may be opened.
            val dataDir = File(applicationInfo.dataDir).canonicalFile
            val allowedRoots = listOf(
                File(dataDir, "app_flutter/notes/pages"),
                File(filesDir, "notes/pages"),
                File(filesDir, "app_flutter/notes/pages"),
            ).map { it.canonicalFile }
            val isManagedNoteFile = allowedRoots.any { root ->
                source.path.startsWith(root.path + File.separator)
            }
            if (!isManagedNoteFile) {
                result.error("invalid_attachment_path", "The file is outside the managed notes directory", null)
                return
            }

            // Hand other apps a copy that carries the original, readable file
            // name. The FileProvider only exposes cache/note_open, so the
            // private notes directory itself is never shared.
            val extension = source.extension.lowercase()
            val title = displayName?.takeIf { it.isNotBlank() } ?: source.name
            var safeName = title.replace(Regex("[\\\\/:*?\"<>|\\u0000-\\u001f]"), "_").trim()
            if (safeName.isEmpty()) safeName = source.name
            if (extension.isNotEmpty() && !safeName.lowercase().endsWith(".$extension")) {
                safeName = "$safeName.$extension"
            }
            val exportRoot = File(cacheDir, "note_open")
            exportRoot.mkdirs()
            val cutoff = System.currentTimeMillis() - 24L * 60 * 60 * 1000
            exportRoot.listFiles()?.forEach { old ->
                if (old.lastModified() < cutoff) old.deleteRecursively()
            }
            val exportDir = File(exportRoot, System.currentTimeMillis().toString())
            exportDir.mkdirs()
            val target = File(exportDir, safeName)
            source.copyTo(target, overwrite = true)

            val authority = "$packageName.observant.notes.fileprovider"
            val contentUri = FileProvider.getUriForFile(this, authority, target)
            val suppliedMimeType = mimeType?.takeIf {
                it.isNotBlank() && !it.equals("application/octet-stream", ignoreCase = true)
            }
            val inferredMimeType = android.webkit.MimeTypeMap.getSingleton()
                .getMimeTypeFromExtension(extension)
                ?: URLConnection.guessContentTypeFromName(safeName)
            val resolvedMimeType = suppliedMimeType ?: inferredMimeType ?: "*/*"
            val viewIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(contentUri, resolvedMimeType)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                clipData = ClipData.newUri(contentResolver, title, contentUri)
            }
            val chooser = Intent.createChooser(viewIntent, title).apply {
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                clipData = ClipData.newUri(contentResolver, title, contentUri)
            }
            startActivity(chooser)
            result.success(true)
        } catch (_: ActivityNotFoundException) {
            result.success(false)
        } catch (error: Exception) {
            result.error("open_attachment_error", "Unable to open the selected note attachment", error.message)
        }
    }

    private fun getAvailableSystemFontFamilies(): List<String> {
        val families = linkedSetOf(
            "sans-serif",
            "sans-serif-light",
            "sans-serif-medium",
            "sans-serif-condensed",
            "sans-serif-condensed-light",
            "sans-serif-condensed-medium",
            "sans-serif-black",
            "sans-serif-thin",
            "sans-serif-smallcaps",
            "sans-serif-rounded",
            "serif",
            "serif-monospace",
            "monospace",
            "casual",
            "cursive",
            "fantasy",
        )

        // Android stores installed system families in Typeface's map. Access is
        // reflective because this enumeration is not part of the public API;
        // generic families above remain the safe fallback on restricted builds.
        try {
            val field = Typeface::class.java.getDeclaredField("sSystemFontMap")
            field.isAccessible = true
            val map = field.get(null) as? Map<*, *>
            map?.keys?.forEach { key ->
                val name = key?.toString()?.trim().orEmpty()
                if (name.isNotEmpty()) families.add(name)
            }
        } catch (_: Throwable) {
            // Hidden API access can be blocked by some Android versions.
        }

        return families.toList().sorted()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != LEGACY_STORAGE_PERMISSION_REQUEST) return

        val pending = pendingLegacySound ?: return
        pendingLegacySound = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) {
            prepareSoundAsync(pending.source, pending.soundId, pending.result)
        } else {
            pending.result.error("storage_permission_denied", "Storage permission is required for adhan sound", null)
        }
    }

    private fun prepareSoundAsync(
        source: File,
        soundId: String,
        result: MethodChannel.Result,
    ) {
        Thread {
            try {
                val uri = createNotificationSoundUri(source, soundId)
                runOnUiThread { result.success(uri.toString()) }
            } catch (error: Exception) {
                runOnUiThread {
                    result.error("notification_sound_error", "Unable to prepare adhan sound", error.message)
                }
            }
        }.start()
    }

    private fun createNotificationSoundUri(source: File, soundId: String): Uri {
        val safeId = soundId.replace(Regex("[^A-Za-z0-9_-]"), "_")
        val extension = source.extension.lowercase()
            .takeIf { it in setOf("mp3", "m4a", "wav", "aac", "ogg") } ?: "mp3"
        val displayName = "observant_$safeId.$extension"
        val mimeType = when (extension) {
            "wav" -> "audio/wav"
            "m4a" -> "audio/mp4"
            "aac" -> "audio/aac"
            "ogg" -> "audio/ogg"
            else -> "audio/mpeg"
        }
        val resolver = contentResolver
        val collection = MediaStore.Audio.Media.EXTERNAL_CONTENT_URI

        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            val directory = File(
                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_NOTIFICATIONS),
                "Observant",
            )
            if (!directory.exists() && !directory.mkdirs()) {
                throw IllegalStateException("Could not create the notification sound directory")
            }
            val destination = File(directory, displayName)
            source.copyTo(destination, overwrite = true)

            // Return a MediaStore content URI rather than file:// so Android's
            // notification process can read the sound reliably on older APIs.
            val selection = "${MediaStore.MediaColumns.DATA} = ?"
            val existingUri = resolver.query(
                collection,
                arrayOf(MediaStore.MediaColumns._ID),
                selection,
                arrayOf(destination.absolutePath),
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    ContentUris.withAppendedId(collection, cursor.getLong(0))
                } else {
                    null
                }
            }
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DATA, destination.absolutePath)
                put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
                put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                put(MediaStore.Audio.Media.IS_NOTIFICATION, 1)
                put(MediaStore.Audio.Media.IS_MUSIC, 0)
            }
            return existingUri?.also { resolver.update(it, values, null, null) }
                ?: resolver.insert(collection, values)
                ?: throw IllegalStateException("Could not register the sound with Android")
        }

        val relativePath = "${Environment.DIRECTORY_NOTIFICATIONS}/Observant/"
        val selection = "${MediaStore.MediaColumns.DISPLAY_NAME} = ? AND ${MediaStore.MediaColumns.RELATIVE_PATH} = ?"
        val selectionArgs = arrayOf(displayName, relativePath)
        val existingUri = resolver.query(
            collection,
            arrayOf(MediaStore.MediaColumns._ID),
            selection,
            selectionArgs,
            null,
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                ContentUris.withAppendedId(collection, cursor.getLong(0))
            } else {
                null
            }
        }

        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, displayName)
            put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
            put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
            put(MediaStore.Audio.Media.IS_NOTIFICATION, 1)
            put(MediaStore.Audio.Media.IS_MUSIC, 0)
        }
        val uri = existingUri ?: resolver.insert(
            collection,
            ContentValues(values).apply { put(MediaStore.MediaColumns.IS_PENDING, 1) },
        ) ?: throw IllegalStateException("Could not register the sound with Android")

        resolver.openOutputStream(uri, "wt")?.use { output ->
            source.inputStream().use { input -> input.copyTo(output) }
        } ?: throw IllegalStateException("Could not write the notification sound")

        if (existingUri == null) {
            resolver.update(
                uri,
                ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) },
                null,
                null,
            )
        } else {
            resolver.update(uri, values, null, null)
        }
        return uri
    }
}

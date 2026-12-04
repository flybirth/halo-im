package buzz.linkx.linkx_flutter

import android.content.ContentValues
import android.content.Context
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import java.io.File
import java.io.FileInputStream

internal object LinkxMediaSave {
    fun save(context: Context, path: String, rawName: String, kind: String): String {
        val source = File(path).canonicalFile
        val root = File(context.applicationInfo.dataDir).canonicalFile
        require(source.path.startsWith(root.path + File.separator)) { "outside" }
        require(source.isFile && source.length() > 0L) { "empty" }
        val name = safeName(rawName, source, kind)
        val mime = mime(name, kind)
        return when (kind) {
            "image" -> insert(
                context,
                MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                mime,
                Environment.DIRECTORY_PICTURES + "/Halo",
                name,
                source,
                "gallery",
            )
            "video" -> insert(
                context,
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
                mime,
                Environment.DIRECTORY_MOVIES + "/Halo",
                name,
                source,
                "gallery",
            )
            else -> saveFile(context, mime, name, source)
        }
    }

    private fun saveFile(context: Context, mime: String, name: String, source: File): String {
        if (Build.VERSION.SDK_INT >= 29) {
            return insert(
                context,
                MediaStore.Downloads.EXTERNAL_CONTENT_URI,
                mime,
                Environment.DIRECTORY_DOWNLOADS + "/Halo",
                name,
                source,
                "downloads",
            )
        }
        val directory = File(
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
            "Halo",
        )
        if (!directory.exists() && !directory.mkdirs()) error("mkdir")
        val destination = unique(directory, name)
        FileInputStream(source).use { input ->
            destination.outputStream().use { output -> input.copyTo(output) }
        }
        return "downloads"
    }

    private fun insert(
        context: Context,
        collection: android.net.Uri,
        mime: String,
        relative: String,
        name: String,
        source: File,
        where: String,
    ): String {
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            if (Build.VERSION.SDK_INT >= 29) {
                put(MediaStore.MediaColumns.RELATIVE_PATH, relative)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
        }
        val resolver = context.contentResolver
        val uri = resolver.insert(collection, values) ?: error("insert")
        try {
            resolver.openOutputStream(uri)?.use { output ->
                FileInputStream(source).use { input -> input.copyTo(output) }
            } ?: error("stream")
            if (Build.VERSION.SDK_INT >= 29) {
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                resolver.update(uri, values, null, null)
            }
        } catch (error: Exception) {
            resolver.delete(uri, null, null)
            throw error
        }
        return where
    }

    private fun unique(directory: File, name: String): File {
        val dot = name.lastIndexOf('.')
        val stem = if (dot > 0) name.substring(0, dot) else name
        val extension = if (dot > 0) name.substring(dot) else ""
        var candidate = File(directory, name)
        var index = 1
        while (candidate.exists() && index < 100) {
            candidate = File(directory, "$stem-$index$extension")
            index++
        }
        return candidate
    }

    private fun safeName(raw: String, source: File, kind: String): String {
        val cleaned = raw.replace(Regex("""[\\/:*?"<>|\p{Cntrl}]"""), "_").trim(' ', '.').take(80)
        val fallback = when (kind) {
            "image" -> "image.jpg"
            "video" -> "video.mp4"
            else -> source.name.ifBlank { "file" }
        }
        val base = cleaned.ifBlank { fallback }
        if (base.contains('.')) return base
        val sourceExt = source.extension.lowercase()
        return if (sourceExt.matches(Regex("[a-z0-9]{1,8}"))) "$base.$sourceExt" else base
    }

    private fun mime(name: String, kind: String): String {
        val ext = name.substringAfterLast('.', "").lowercase()
        return when (ext) {
            "jpg", "jpeg" -> "image/jpeg"
            "png" -> "image/png"
            "webp" -> "image/webp"
            "gif" -> "image/gif"
            "mp4" -> "video/mp4"
            "mov" -> "video/quicktime"
            "m4a" -> "audio/mp4"
            "mp3" -> "audio/mpeg"
            "pdf" -> "application/pdf"
            "txt" -> "text/plain"
            "zip" -> "application/zip"
            else -> when (kind) {
                "image" -> "image/jpeg"
                "video" -> "video/mp4"
                else -> "application/octet-stream"
            }
        }
    }
}

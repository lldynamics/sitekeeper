package com.chengjinfang.sitekeeper.core.file

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import java.io.File
import java.util.Locale

sealed interface ExternalOpenResult {
    data object Opened : ExternalOpenResult
    data class Failed(val reason: String) : ExternalOpenResult
}

private val IMAGE_EXTENSIONS = setOf("jpg", "jpeg", "png", "webp", "bmp", "gif", "heic", "heif")

fun isImageExtension(ext: String): Boolean =
    normalizedExtension(ext) in IMAGE_EXTENSIONS

fun isPdfExtension(ext: String): Boolean =
    normalizedExtension(ext) == "pdf"

fun inferMimeType(fileTypeHint: String, fileName: String): String {
    val ext = normalizedExtension(fileTypeHint).ifEmpty {
        normalizedExtension(fileName.substringAfterLast('.', ""))
    }
    return when (ext) {
        "pdf" -> "application/pdf"
        "jpg", "jpeg" -> "image/jpeg"
        "png" -> "image/png"
        "webp" -> "image/webp"
        "gif" -> "image/gif"
        "bmp" -> "image/bmp"
        "heic", "heif" -> "image/heic"
        "dwg" -> "application/acad"
        "dxf" -> "application/dxf"
        "mp4" -> "video/mp4"
        "m4a" -> "audio/mp4"
        "mp3" -> "audio/mpeg"
        "txt" -> "text/plain"
        "doc" -> "application/msword"
        "docx" -> "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        "xls" -> "application/vnd.ms-excel"
        "xlsx" -> "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        else -> {
            val sys = if (ext.isNotEmpty()) {
                runCatching { MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) }.getOrNull()
            } else {
                null
            }
            sys ?: "*/*"
        }
    }
}

fun openWithExternalViewer(
    context: Context,
    file: File,
    fileTypeHint: String = "",
): ExternalOpenResult {
    if (!file.exists() || !file.isFile) {
        return ExternalOpenResult.Failed("Local file is missing: ${file.name}")
    }
    return try {
        val uri = FileProvider.getUriForFile(
            context,
            "${context.packageName}.fileprovider",
            file,
        )
        val mimeType = inferMimeType(fileTypeHint = fileTypeHint, fileName = file.name)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mimeType)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            if (context !is Activity) {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
        }
        context.startActivity(intent)
        ExternalOpenResult.Opened
    } catch (_: ActivityNotFoundException) {
        val mimeType = inferMimeType(fileTypeHint = fileTypeHint, fileName = file.name)
        ExternalOpenResult.Failed("No compatible viewer app installed ($mimeType)")
    } catch (e: SecurityException) {
        ExternalOpenResult.Failed(e.message ?: "Permission denied opening external viewer")
    } catch (e: IllegalArgumentException) {
        ExternalOpenResult.Failed(e.message ?: "Unable to expose file to external viewer")
    }
}

private fun normalizedExtension(raw: String): String =
    raw.trim().removePrefix(".").lowercase(Locale.US)

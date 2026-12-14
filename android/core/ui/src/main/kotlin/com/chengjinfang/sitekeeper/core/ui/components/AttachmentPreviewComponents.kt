package com.chengjinfang.sitekeeper.core.ui.components

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color as AndroidColor
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.outlined.BrokenImage
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedCard
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.chengjinfang.sitekeeper.core.file.isImageExtension
import com.chengjinfang.sitekeeper.core.file.isPdfExtension
import com.chengjinfang.sitekeeper.core.ui.R
import java.io.File
import java.util.Locale
import kotlin.math.max
import kotlin.math.min
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

@Composable
fun LocalPhotoThumbnail(
    file: File,
    contentDescription: String?,
    modifier: Modifier = Modifier,
    onClick: (() -> Unit)? = null,
) {
    var bitmap by remember(file.path) { mutableStateOf<Bitmap?>(null) }
    var failed by remember(file.path) { mutableStateOf(false) }

    LaunchedEffect(file.path) {
        bitmap = null
        failed = false
        val decoded = withContext(Dispatchers.IO) {
            if (!file.isFile) {
                null
            } else {
                decodeSampledBitmap(file = file, maxDimensionPx = 320)
            }
        }
        bitmap = decoded
        failed = decoded == null
    }

    val shape = RoundedCornerShape(12.dp)
    val baseModifier = modifier
        .clip(shape)
        .background(MaterialTheme.colorScheme.surfaceContainerHigh)
        .let { m -> if (onClick != null) m.clickable(onClick = onClick) else m }

    Box(
        modifier = baseModifier,
        contentAlignment = Alignment.Center,
    ) {
        val currentBitmap = bitmap
        if (currentBitmap != null) {
            Image(
                bitmap = currentBitmap.asImageBitmap(),
                contentDescription = contentDescription,
                contentScale = ContentScale.Crop,
                modifier = Modifier.matchParentSize(),
            )
        } else if (failed) {
            Icon(
                imageVector = Icons.Outlined.BrokenImage,
                contentDescription = contentDescription,
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.size(22.dp),
            )
        } else {
            CircularProgressIndicator(
                modifier = Modifier.size(20.dp),
                strokeWidth = 2.dp,
            )
        }
    }
}

private sealed interface PreviewLoadState {
    data object Loading : PreviewLoadState
    data object MissingFile : PreviewLoadState
    data class ImageReady(val bitmap: Bitmap) : PreviewLoadState
    data class PdfReady(
        val bitmap: Bitmap,
        val pageIndex: Int,
        val pageCount: Int,
    ) : PreviewLoadState

    data class ExternalOnly(
        val extensionLabel: String,
        val sizeText: String,
        val isPreviewError: Boolean = false,
    ) : PreviewLoadState
}

@Composable
fun AttachmentPreviewDialog(
    title: String,
    file: File,
    fileType: String,
    onOpenExternally: () -> Unit,
    onDismiss: () -> Unit,
) {
    val effectiveType = remember(fileType, file.name) {
        fileType.trim().removePrefix(".").lowercase(Locale.US).ifEmpty {
            file.name.substringAfterLast('.', "").lowercase(Locale.US)
        }
    }
    var pageIndex by remember(file.path) { mutableIntStateOf(0) }
    var fileExists by remember(file.path) { mutableStateOf(false) }
    var state by remember(file.path, effectiveType) {
        mutableStateOf<PreviewLoadState>(PreviewLoadState.Loading)
    }

    LaunchedEffect(file.path, effectiveType, pageIndex) {
        state = PreviewLoadState.Loading
        val exists = withContext(Dispatchers.IO) { file.isFile }
        fileExists = exists
        if (!exists) {
            state = PreviewLoadState.MissingFile
            return@LaunchedEffect
        }
        state = withContext(Dispatchers.IO) {
            val sizeText = formatReadableFileSize(file.length())
            val typeLabel = effectiveType.uppercase(Locale.US).ifEmpty { "FILE" }
            when {
                isImageExtension(effectiveType) -> {
                    val bmp = decodeSampledBitmap(file = file, maxDimensionPx = 1600)
                    if (bmp != null) {
                        PreviewLoadState.ImageReady(bmp)
                    } else {
                        PreviewLoadState.ExternalOnly(
                            extensionLabel = typeLabel,
                            sizeText = sizeText,
                            isPreviewError = true,
                        )
                    }
                }

                isPdfExtension(effectiveType) -> {
                    val pdfPage = renderPdfPage(file = file, requestedPage = pageIndex, maxWidthPx = 1400)
                    if (pdfPage != null) {
                        PreviewLoadState.PdfReady(
                            bitmap = pdfPage.bitmap,
                            pageIndex = pdfPage.pageIndex,
                            pageCount = pdfPage.pageCount,
                        )
                    } else {
                        PreviewLoadState.ExternalOnly(
                            extensionLabel = typeLabel,
                            sizeText = sizeText,
                            isPreviewError = true,
                        )
                    }
                }

                else -> PreviewLoadState.ExternalOnly(
                    extensionLabel = typeLabel,
                    sizeText = sizeText,
                    isPreviewError = false,
                )
            }
        }
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        title = {
            Text(
                text = title,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        },
        text = {
            Column(
                modifier = Modifier.fillMaxWidth(),
                verticalArrangement = Arrangement.spacedBy(12.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                when (val current = state) {
                    PreviewLoadState.Loading -> {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(180.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            CircularProgressIndicator()
                        }
                    }

                    PreviewLoadState.MissingFile -> {
                        OutlinedCard(
                            modifier = Modifier.fillMaxWidth(),
                            shape = RoundedCornerShape(16.dp),
                        ) {
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(20.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Icon(
                                    imageVector = Icons.Outlined.BrokenImage,
                                    contentDescription = null,
                                    tint = MaterialTheme.colorScheme.error,
                                    modifier = Modifier.size(32.dp),
                                )
                                Text(
                                    text = stringResource(R.string.core_ui_preview_missing_file),
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    textAlign = TextAlign.Center,
                                )
                            }
                        }
                    }

                    is PreviewLoadState.ImageReady -> {
                        Surface(
                            shape = RoundedCornerShape(14.dp),
                            color = MaterialTheme.colorScheme.surfaceContainerLow,
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Image(
                                bitmap = current.bitmap.asImageBitmap(),
                                contentDescription = title,
                                contentScale = ContentScale.Fit,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .heightIn(min = 160.dp, max = 380.dp),
                            )
                        }
                    }

                    is PreviewLoadState.PdfReady -> {
                        Surface(
                            shape = RoundedCornerShape(14.dp),
                            color = MaterialTheme.colorScheme.surfaceContainerLow,
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                            Image(
                                bitmap = current.bitmap.asImageBitmap(),
                                contentDescription = title,
                                contentScale = ContentScale.Fit,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .heightIn(min = 200.dp, max = 380.dp),
                            )
                        }
                        if (current.pageCount > 1) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                IconButton(
                                    onClick = { pageIndex = (current.pageIndex - 1).coerceAtLeast(0) },
                                    enabled = current.pageIndex > 0,
                                ) {
                                    Icon(
                                        imageVector = Icons.AutoMirrored.Outlined.KeyboardArrowLeft,
                                        contentDescription = stringResource(R.string.core_ui_preview_prev_page),
                                    )
                                }
                                Text(
                                    text = stringResource(
                                        R.string.core_ui_preview_page_indicator,
                                        current.pageIndex + 1,
                                        current.pageCount,
                                    ),
                                    style = MaterialTheme.typography.labelLarge,
                                )
                                IconButton(
                                    onClick = {
                                        pageIndex = (current.pageIndex + 1).coerceAtMost(current.pageCount - 1)
                                    },
                                    enabled = current.pageIndex < current.pageCount - 1,
                                ) {
                                    Icon(
                                        imageVector = Icons.AutoMirrored.Outlined.KeyboardArrowRight,
                                        contentDescription = stringResource(R.string.core_ui_preview_next_page),
                                    )
                                }
                            }
                        }
                    }

                    is PreviewLoadState.ExternalOnly -> {
                        OutlinedCard(
                            modifier = Modifier.fillMaxWidth(),
                            shape = RoundedCornerShape(16.dp),
                        ) {
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(18.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Icon(
                                    imageVector = Icons.Outlined.Description,
                                    contentDescription = null,
                                    tint = MaterialTheme.colorScheme.primary,
                                    modifier = Modifier.size(34.dp),
                                )
                                StatusChip(
                                    label = "${current.extensionLabel} · ${current.sizeText}",
                                    tone = StatusTone.INFO,
                                )
                                Spacer(modifier = Modifier.height(2.dp))
                                Text(
                                    text = if (current.isPreviewError) {
                                        stringResource(R.string.core_ui_preview_render_failed)
                                    } else {
                                        stringResource(R.string.core_ui_preview_external_hint)
                                    },
                                    style = MaterialTheme.typography.bodyMedium,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    textAlign = TextAlign.Center,
                                )
                            }
                        }
                    }
                }
            }
        },
        confirmButton = {
            if (fileExists) {
                Button(onClick = onOpenExternally) {
                    Icon(
                        imageVector = Icons.AutoMirrored.Outlined.OpenInNew,
                        contentDescription = null,
                        modifier = Modifier.size(16.dp),
                    )
                    Text(
                        text = stringResource(R.string.core_ui_preview_open_external),
                        modifier = Modifier.padding(start = 6.dp),
                    )
                }
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text(text = stringResource(R.string.core_ui_preview_close))
            }
        },
    )
}

private data class RenderedPdfPage(
    val bitmap: Bitmap,
    val pageIndex: Int,
    val pageCount: Int,
)

private fun renderPdfPage(
    file: File,
    requestedPage: Int,
    maxWidthPx: Int,
): RenderedPdfPage? = runCatching {
    val descriptor = ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    try {
        val renderer = PdfRenderer(descriptor)
        try {
            val count = renderer.pageCount
            if (count <= 0) return null
            val safeIndex = requestedPage.coerceIn(0, count - 1)
            val page = renderer.openPage(safeIndex)
            try {
                val baseWidth = page.width.coerceAtLeast(1)
                val baseHeight = page.height.coerceAtLeast(1)
                val preferredWidth = min(maxWidthPx.toLong(), max(baseWidth * 2L, 800L))
                val scale = min(preferredWidth.toDouble() / baseWidth, maxWidthPx.toDouble() / baseHeight)
                val targetWidth = (baseWidth * scale).toInt().coerceIn(1, maxWidthPx)
                val targetHeight = (baseHeight * scale).toInt().coerceIn(1, maxWidthPx)
                val bitmap = Bitmap.createBitmap(targetWidth, targetHeight, Bitmap.Config.ARGB_8888)
                Canvas(bitmap).drawColor(AndroidColor.WHITE)
                page.render(bitmap, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                RenderedPdfPage(
                    bitmap = bitmap,
                    pageIndex = safeIndex,
                    pageCount = count,
                )
            } finally {
                page.close()
            }
        } finally {
            renderer.close()
        }
    } finally {
        descriptor.close()
    }
}.getOrNull()

private fun decodeSampledBitmap(
    file: File,
    maxDimensionPx: Int,
): Bitmap? = runCatching {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeFile(file.absolutePath, bounds)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null

    var sampleSize = 1
    while (bounds.outWidth / sampleSize > maxDimensionPx || bounds.outHeight / sampleSize > maxDimensionPx) {
        sampleSize *= 2
    }
    val decodeOpts = BitmapFactory.Options().apply { inSampleSize = sampleSize }
    BitmapFactory.decodeFile(file.absolutePath, decodeOpts)
}.getOrNull()

private fun formatReadableFileSize(bytes: Long): String {
    if (bytes < 1024L) return "$bytes B"
    val kb = bytes / 1024.0
    if (kb < 1024.0) return String.format(Locale.US, "%.1f KB", kb)
    val mb = kb / 1024.0
    return String.format(Locale.US, "%.1f MB", mb)
}

package com.chengjinfang.sitekeeper.core.backup

import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Bound the central directory before Commons Compress allocates its eager index.
 * The ZIP reader still validates paths, entry types, sizes and payloads.
 */
internal object BackupZipIndexBudget {
    private const val END_SIGNATURE = 0x06054b50
    private const val ZIP64_END_SIGNATURE = 0x06064b50
    private const val ZIP64_LOCATOR_SIGNATURE = 0x07064b50
    private const val CENTRAL_SIGNATURE = 0x02014b50
    private const val MAX_DIRECTORY_BYTES = 32L * 1024 * 1024
    private const val MAX_NAME_BYTES = 16L * 1024 * 1024

    fun check(file: File, maxEntries: Int) {
        RandomAccessFile(file, "r").use { input ->
            val endLength = 22
            val tail = input.read(input.length() - minOf(input.length(), 65_535L + endLength),
                minOf(input.length(), 65_535L + endLength).toInt())
            // Commons Compress uses the last end signature in this range.
            val end = (tail.limit() - endLength downTo 0).firstOrNull { tail.getInt(it) == END_SIGNATURE }
                ?: invalid()
            if (end + endLength + tail.u16(end + 20) != tail.limit()) invalid()
            val endOffset = input.length() - tail.limit() + end
            if (tail.u16(end + 4) != 0 || tail.u16(end + 6) != 0 ||
                tail.u16(end + 8) != tail.u16(end + 10)) invalid()

            var count = tail.u16(end + 10).toLong()
            var size = tail.u32(end + 12)
            var offset = tail.u32(end + 16)
            var directoryEnd = endOffset
            val locator = if (endOffset >= 20) input.read(endOffset - 20, 20) else null
            if (locator?.getInt(0) == ZIP64_LOCATOR_SIGNATURE) {
                if (locator.getInt(4) != 0 || locator.getInt(16) != 1) invalid()
                directoryEnd = locator.getLong(8)
                if (directoryEnd < 0 || directoryEnd > endOffset - 76) invalid()
                val record = input.read(directoryEnd, 56)
                if (record.getInt(0) != ZIP64_END_SIGNATURE ||
                    record.getLong(4) != endOffset - 32 - directoryEnd ||
                    record.getInt(16) != 0 || record.getInt(20) != 0 ||
                    record.getLong(24) != record.getLong(32)) invalid()
                count = record.getLong(32)
                size = record.getLong(40)
                offset = record.getLong(48)
            }
            if (offset < 0 || offset > directoryEnd || size != directoryEnd - offset || count < 0) invalid()
            if (count > maxEntries || size > MAX_DIRECTORY_BYTES) limit()
            val header = ByteBuffer.allocate(46).order(ByteOrder.LITTLE_ENDIAN)
            var position = offset
            var entries = 0L
            var nameBytes = 0L
            while (position < directoryEnd) {
                if (directoryEnd - position < header.capacity()) invalid()
                input.seek(position)
                input.readFully(header.array())
                if (header.getInt(0) != CENTRAL_SIGNATURE) invalid()
                entries++
                nameBytes += header.u16(28)
                if (entries > count || nameBytes > MAX_NAME_BYTES) limit()
                position += header.capacity() + header.u16(28) + header.u16(30) + header.u16(32)
            }
            if (position != directoryEnd || entries != count) invalid()
        }
    }

    private fun RandomAccessFile.read(offset: Long, length: Int): ByteBuffer {
        val data = ByteBuffer.allocate(length).order(ByteOrder.LITTLE_ENDIAN)
        seek(offset)
        readFully(data.array())
        return data
    }

    private fun ByteBuffer.u16(offset: Int): Int = getShort(offset).toInt() and 0xffff
    private fun ByteBuffer.u32(offset: Int): Long = Integer.toUnsignedLong(getInt(offset))
    private fun invalid(): Nothing = throw BackupArchiveException.InvalidBackup("Invalid ZIP central directory")
    private fun limit(): Nothing = throw BackupArchiveException.LimitExceeded("ZIP central directory exceeds import limits")
}

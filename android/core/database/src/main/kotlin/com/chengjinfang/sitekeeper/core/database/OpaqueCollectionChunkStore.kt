package com.chengjinfang.sitekeeper.core.database

internal object OpaqueCollectionChunkStore {
    const val MAX_CHUNK_CHARS = 256_000
    private const val CHUNK_SEPARATOR = "#chunk:"

    fun chunkPrefix(key: String): String = "${escapeLike(key)}$CHUNK_SEPARATOR%"

    fun primaryKeyFor(collectionKey: String): String =
        collectionKey.substringBefore(CHUNK_SEPARATOR)

    suspend fun writePayload(
        dao: BackupOpaqueCollectionDao,
        key: String,
        payloadJson: String,
    ) {
        dao.deleteKeyAndChunks(key, chunkPrefix(key))
        if (payloadJson.length <= MAX_CHUNK_CHARS) {
            dao.upsert(BackupOpaqueCollectionEntity(collectionKey = key, payloadJson = payloadJson))
            return
        }
        val chunks = mutableListOf<BackupOpaqueCollectionEntity>()
        var offset = 0
        var chunkIndex = 0
        while (offset < payloadJson.length) {
            var end = offset + minOf(MAX_CHUNK_CHARS, payloadJson.length - offset)
            if (end < payloadJson.length &&
                Character.isHighSurrogate(payloadJson[end - 1]) && Character.isLowSurrogate(payloadJson[end])
            ) {
                end -= 1
            }
            chunks += BackupOpaqueCollectionEntity(
                collectionKey = "$key$CHUNK_SEPARATOR${chunkIndex.toString().padStart(6, '0')}",
                payloadJson = payloadJson.substring(offset, end),
            )
            offset = end
            chunkIndex++
        }
        dao.upsertAll(chunks)
    }

    suspend fun readPayload(
        dao: BackupOpaqueCollectionDao,
        key: String,
    ): String? {
        val keys = dao.getKeysForCollection(key, chunkPrefix(key))
        return readPayloadByKeys(dao, key, keys)
    }

    private suspend fun readPayloadByKeys(
        dao: BackupOpaqueCollectionDao,
        key: String,
        matchingKeys: List<String>,
    ): String? {
        if (matchingKeys.isEmpty()) return null
        val chunkKeys = matchingKeys
            .filter { it.startsWith("$key$CHUNK_SEPARATOR") }
            .sortedBy { it.substringAfter("$key$CHUNK_SEPARATOR").toIntOrNull() ?: Int.MAX_VALUE }
        if (chunkKeys.isEmpty()) {
            return if (key in matchingKeys) dao.getByKey(key)?.payloadJson else null
        }
        check(key !in matchingKeys) { "Conflicting payloads for $key" }
        val builder = StringBuilder()
        for ((index, chunkKey) in chunkKeys.withIndex()) {
            check(chunkKey.substringAfter(CHUNK_SEPARATOR).toIntOrNull() == index) {
                "Missing or out-of-order chunk for $key at $index"
            }
            val chunk = checkNotNull(dao.getByKey(chunkKey)?.payloadJson) { "Missing chunk for $key at $index" }
            builder.append(chunk)
        }
        return builder.toString()
    }

    suspend fun readAllPayloads(dao: BackupOpaqueCollectionDao): Map<String, String> {
        val allKeys = dao.getAllKeys()
        if (allKeys.isEmpty()) return emptyMap()
        val grouped = allKeys.groupBy { primaryKeyFor(it) }
        val result = LinkedHashMap<String, String>(grouped.size)
        for ((primaryKey, keysForGroup) in grouped) {
            val payload = readPayloadByKeys(dao, primaryKey, keysForGroup)
            if (payload != null) {
                result[primaryKey] = payload
            }
        }
        return result
    }

    private fun escapeLike(raw: String): String = buildString(raw.length) {
        for (ch in raw) {
            when (ch) {
                '!', '%', '_' -> append('!').append(ch)
                else -> append(ch)
            }
        }
    }
}

package com.chengjinfang.sitekeeper.core.database

import androidx.room.withTransaction
import com.chengjinfang.sitekeeper.core.model.BackupJsonCodec
import com.chengjinfang.sitekeeper.core.model.HistoryRecord
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.map
import kotlinx.serialization.builtins.ListSerializer

class HistoryRecordRepository(private val database: SitekeeperDatabase) {

    private val opaqueDao: BackupOpaqueCollectionDao
        get() = database.backupOpaqueCollectionDao()

    private val listSerializer = ListSerializer(HistoryRecord.serializer())

    fun observeAll(): Flow<List<HistoryRecord>> =
        opaqueDao.observeKeysForCollection(
            KEY_HISTORY_RECORDS,
            OpaqueCollectionChunkStore.chunkPrefix(KEY_HISTORY_RECORDS),
        ).map { getAll() }.catch {
            emit(emptyList())
        }

    suspend fun getAll(): List<HistoryRecord> = database.withTransaction { readList() }

    suspend fun append(record: HistoryRecord) {
        database.withTransaction {
            val current = readList()
            val updated = listOf(record) + current.filterNot { it.id == record.id }
            saveList(updated)
        }
    }

    suspend fun deleteById(id: String) {
        database.withTransaction {
            val current = readList()
            val updated = current.filterNot { it.id == id }
            saveList(updated)
        }
    }

    suspend fun clearAll() {
        database.withTransaction {
            saveList(emptyList())
        }
    }

    private suspend fun saveList(records: List<HistoryRecord>) {
        OpaqueCollectionChunkStore.writePayload(
            dao = opaqueDao,
            key = KEY_HISTORY_RECORDS,
            payloadJson = BackupJsonCodec.compactJson.encodeToString(listSerializer, records),
        )
    }

    private suspend fun readList(): List<HistoryRecord> {
        val raw = OpaqueCollectionChunkStore.readPayload(opaqueDao, KEY_HISTORY_RECORDS) ?: return emptyList()
        return BackupJsonCodec.compactJson.decodeFromString(listSerializer, raw)
    }

    companion object {
        const val KEY_HISTORY_RECORDS = "historyRecords"
    }
}

package com.chengjinfang.sitekeeper.core.database

import android.content.Context
import androidx.room.withTransaction
import androidx.test.core.app.ApplicationProvider
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import com.chengjinfang.sitekeeper.core.model.HistoryRecord
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class HistoryRecordRepositoryTest {

    private lateinit var database: SitekeeperDatabase
    private lateinit var repository: HistoryRecordRepository
    private lateinit var store: BackupSnapshotRoomStore

    @Before
    fun setUp() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        database = SitekeeperDatabase.createInMemory(context)
        repository = HistoryRecordRepository(database)
        store = BackupSnapshotRoomStore(database)
    }

    @After
    fun tearDown() {
        database.close()
    }

    @Test
    fun appendDeleteClearRoundTripThroughBackupSnapshot() = runTest {
        assertTrue(repository.observeAll().first().isEmpty())

        val first = HistoryRecord(
            id = "h-1",
            tool = "Current & Breaker",
            input = "10 kW, 380 V",
            result = "17.9 A -> 20 A",
            date = BusinessDateText("2026-11-22T10:00:00Z"),
        )
        val second = HistoryRecord(
            id = "h-2",
            tool = "Concrete",
            input = "10 x 4 m x 15 cm (C25)",
            result = "6.30 m³",
            date = BusinessDateText("2026-11-22T10:05:00Z"),
        )

        repository.append(first)
        repository.append(second)

        val current = repository.observeAll().first()
        assertEquals(listOf("h-2", "h-1"), current.map { it.id })

        val exported = store.exportSnapshot()
        assertEquals(current, exported.historyRecords)

        repository.deleteById("h-1")
        assertEquals(listOf("h-2"), repository.observeAll().first().map { it.id })

        repository.clearAll()
        assertTrue(repository.observeAll().first().isEmpty())
    }

    @Test
    fun chunkedPayloadKeepsSupplementaryCharactersIntact() = runTest {
        val dao = database.backupOpaqueCollectionDao()
        val key = "unicode"
        val text = "x".repeat(OpaqueCollectionChunkStore.MAX_CHUNK_CHARS - 2)
        val payload = "\"$text📋\""
        database.withTransaction { OpaqueCollectionChunkStore.writePayload(dao, key, payload) }

        val keys = dao.getKeysForCollection(key, OpaqueCollectionChunkStore.chunkPrefix(key))
        assertEquals(2, keys.size)
        assertEquals(OpaqueCollectionChunkStore.MAX_CHUNK_CHARS - 1, dao.getByKey(keys[0])?.payloadJson?.length)
        assertEquals(payload, database.withTransaction { OpaqueCollectionChunkStore.readPayload(dao, key) })
    }

    @Test
    fun appendPreservesIncompleteOrMalformedHistory() = runTest {
        val dao = database.backupOpaqueCollectionDao()
        val key = HistoryRecordRepository.KEY_HISTORY_RECORDS
        val newRecord = HistoryRecord(id = "new", tool = "Concrete", input = "Saved", result = "1 m³")
        val corruptedRows = listOf(
            BackupOpaqueCollectionEntity(collectionKey = "$key#chunk:000001", payloadJson = "[]"),
            BackupOpaqueCollectionEntity(collectionKey = key, payloadJson = "["),
        )
        for (row in corruptedRows) {
            dao.deleteAll()
            dao.upsert(row)
            assertTrue(runCatching { repository.append(newRecord) }.isFailure)
            assertEquals(listOf(row), dao.getAll())
        }
    }
}

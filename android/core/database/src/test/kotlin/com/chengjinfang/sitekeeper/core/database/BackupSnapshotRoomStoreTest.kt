package com.chengjinfang.sitekeeper.core.database

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import com.chengjinfang.sitekeeper.core.backup.BackupZipReader
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import com.chengjinfang.sitekeeper.core.model.Project
import com.chengjinfang.sitekeeper.core.model.ProjectStatus
import java.io.File
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class BackupSnapshotRoomStoreTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    private lateinit var database: SitekeeperDatabase
    private lateinit var store: BackupSnapshotRoomStore

    @Before
    fun setUp() {
        val context = ApplicationProvider.getApplicationContext<Context>()
        database = SitekeeperDatabase.createInMemory(context)
        store = BackupSnapshotRoomStore(database)
    }

    @After
    fun tearDown() {
        database.close()
    }

    @Test
    fun fullGoldenSnapshotRoundTripsLosslesslyThroughRoom() = runTest {
        val goldenZip = resolveGoldenZip()
        val staging = tempFolder.newFolder("db-roundtrip-stage")
        val extracted = BackupZipReader.extract(goldenZip, staging)
        val imported = extracted.snapshot

        store.importSnapshot(imported, replaceExisting = true)
        val exported = store.exportSnapshot(
            appVersion = imported.appVersion,
            appBuild = imported.appBuild,
            backupCreatedAt = imported.backupCreatedAt,
        )

        assertEquals(imported, exported)
        assertEquals(imported.projects.size, database.projectDao().count())

        // Verify contact links relational query for both primary and related projects
        val secondaryProjectContacts = database.projectContactDao()
            .observeByProject("10000000-0000-4000-8000-000000000002")
            .first()
        assertEquals(1, secondaryProjectContacts.size)
        assertEquals("陈经理", secondaryProjectContacts.single().name)
    }

    @Test
    fun projectDaoCursorPaginationReturnsStablePages() = runTest {
        val dao = database.projectDao()
        val projects = listOf(
            Project(id = "P1", name = "One", startDate = BusinessDateText("2026-01-01")),
            Project(id = "P2", name = "Two", startDate = BusinessDateText("2026-01-01")),
            Project(id = "P3", name = "Three", startDate = BusinessDateText("2026-02-01")),
            Project(id = "P4", name = "Four", startDate = BusinessDateText("2026-03-01"), status = ProjectStatus.PAUSED),
        )
        dao.upsertAll(projects.mapIndexed { idx, p -> p.toEntity(idx) })

        val page1 = dao.pageAfter(cursorSortKey = "", cursorId = "", limit = 2)
        assertEquals(listOf("P1", "P2"), page1.map { it.id })

        val last1 = page1.last()
        val page2 = dao.pageAfter(cursorSortKey = last1.startDateSortKey, cursorId = last1.id, limit = 2)
        assertEquals(listOf("P3", "P4"), page2.map { it.id })

        val last2 = page2.last()
        val page3 = dao.pageAfter(cursorSortKey = last2.startDateSortKey, cursorId = last2.id, limit = 2)
        assertTrue(page3.isEmpty())
    }

    private fun resolveGoldenZip(): File {
        val contractsProp = System.getProperty("contractsDir")
        val contractsDir = if (!contractsProp.isNullOrBlank()) {
            File(contractsProp)
        } else {
            File("contracts").takeIf { it.exists() }
                ?: File("../../contracts").takeIf { it.exists() }
                ?: File("../../../contracts")
        }
        val file = File(contractsDir, "backup/fixtures/v3-full-golden.zip")
        assertTrue("Expected fixture at ${file.absolutePath}", file.exists())
        return file
    }
}

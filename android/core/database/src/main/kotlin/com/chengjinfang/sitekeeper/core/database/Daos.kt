package com.chengjinfang.sitekeeper.core.database

import androidx.room.Dao
import androidx.room.Query
import androidx.room.Transaction
import androidx.room.Upsert
import kotlinx.coroutines.flow.Flow

@Dao
interface ProjectDao {
    @Query("SELECT * FROM projects ORDER BY position ASC, startDateSortKey DESC, id ASC")
    fun observeAll(): Flow<List<ProjectEntity>>

    @Query("SELECT * FROM projects ORDER BY position ASC, id ASC")
    suspend fun getAllOrdered(): List<ProjectEntity>

    @Query("SELECT * FROM projects WHERE id = :id")
    fun observeById(id: String): Flow<ProjectEntity?>

    @Query("SELECT * FROM projects WHERE id = :id")
    suspend fun getById(id: String): ProjectEntity?

    @Upsert
    suspend fun upsert(entity: ProjectEntity)

    @Upsert
    suspend fun upsertAll(entities: List<ProjectEntity>)

    @Query("DELETE FROM projects WHERE id = :id")
    suspend fun deleteById(id: String)

    @Query("DELETE FROM projects")
    suspend fun deleteAll()

    @Query("SELECT COUNT(*) FROM projects")
    suspend fun count(): Int

    @Query("SELECT COUNT(*) FROM projects")
    fun observeCount(): Flow<Int>

    @Query(
        """
        SELECT * FROM projects
        WHERE (:cursorSortKey = '' AND :cursorId = '')
           OR startDateSortKey > :cursorSortKey
           OR (startDateSortKey = :cursorSortKey AND id > :cursorId)
        ORDER BY startDateSortKey ASC, id ASC
        LIMIT :limit
        """,
    )
    suspend fun pageAfter(cursorSortKey: String, cursorId: String, limit: Int): List<ProjectEntity>
}

@Dao
interface DailyLogDao {
    @Query("SELECT * FROM daily_logs WHERE projectId = :projectId ORDER BY dateSortKey DESC, id ASC")
    fun observeByProject(projectId: String): Flow<List<DailyLogEntity>>

    @Query("SELECT * FROM daily_logs ORDER BY position ASC, id ASC")
    suspend fun getAllOrdered(): List<DailyLogEntity>

    @Query("SELECT * FROM daily_logs WHERE projectId = :projectId ORDER BY position ASC, id ASC")
    suspend fun getByProject(projectId: String): List<DailyLogEntity>

    @Query("SELECT * FROM daily_logs WHERE id = :id")
    suspend fun getById(id: String): DailyLogEntity?

    @Upsert
    suspend fun upsert(entity: DailyLogEntity)

    @Upsert
    suspend fun upsertAll(entities: List<DailyLogEntity>)

    @Query("DELETE FROM daily_logs WHERE id = :id")
    suspend fun deleteById(id: String)

    @Query("DELETE FROM daily_logs WHERE projectId = :projectId")
    suspend fun deleteByProject(projectId: String)

    @Query("DELETE FROM daily_logs")
    suspend fun deleteAll()

    @Query("SELECT COUNT(*) FROM daily_logs")
    fun observeCount(): Flow<Int>
}

@Dao
interface SiteTodoDao {
    @Query("SELECT * FROM site_todos WHERE isDone = 0 ORDER BY dueDateSortKey ASC, position ASC")
    fun observeOpen(): Flow<List<SiteTodoEntity>>

    @Query("SELECT * FROM site_todos WHERE projectId = :projectId ORDER BY isDone ASC, dueDateSortKey ASC, position ASC")
    fun observeByProject(projectId: String): Flow<List<SiteTodoEntity>>

    @Query("SELECT * FROM site_todos ORDER BY position ASC, id ASC")
    suspend fun getAllOrdered(): List<SiteTodoEntity>

    @Query("SELECT * FROM site_todos WHERE projectId = :projectId ORDER BY position ASC, id ASC")
    suspend fun getByProject(projectId: String): List<SiteTodoEntity>

    @Query("SELECT * FROM site_todos WHERE id = :id")
    suspend fun getById(id: String): SiteTodoEntity?

    @Upsert
    suspend fun upsert(entity: SiteTodoEntity)

    @Upsert
    suspend fun upsertAll(entities: List<SiteTodoEntity>)

    @Query("DELETE FROM site_todos WHERE id = :id")
    suspend fun deleteById(id: String)

    @Query("DELETE FROM site_todos WHERE projectId = :projectId")
    suspend fun deleteByProject(projectId: String)

    @Query("DELETE FROM site_todos")
    suspend fun deleteAll()

    @Query("SELECT COUNT(*) FROM site_todos")
    fun observeCount(): Flow<Int>
}

@Dao
interface ProgressTaskDao {
    @Query("SELECT * FROM progress_tasks WHERE projectId = :projectId ORDER BY dueDateSortKey ASC, position ASC")
    fun observeByProject(projectId: String): Flow<List<ProgressTaskEntity>>

    @Query("SELECT * FROM progress_tasks ORDER BY position ASC, id ASC")
    suspend fun getAllOrdered(): List<ProgressTaskEntity>

    @Query("SELECT * FROM progress_tasks WHERE projectId = :projectId ORDER BY position ASC, id ASC")
    suspend fun getByProject(projectId: String): List<ProgressTaskEntity>

    @Query("SELECT * FROM progress_tasks WHERE id = :id")
    suspend fun getById(id: String): ProgressTaskEntity?

    @Upsert
    suspend fun upsert(entity: ProgressTaskEntity)

    @Upsert
    suspend fun upsertAll(entities: List<ProgressTaskEntity>)

    @Query("DELETE FROM progress_tasks WHERE id = :id")
    suspend fun deleteById(id: String)

    @Query("DELETE FROM progress_tasks WHERE projectId = :projectId")
    suspend fun deleteByProject(projectId: String)

    @Query("DELETE FROM progress_tasks")
    suspend fun deleteAll()

    @Query("SELECT COUNT(*) FROM progress_tasks")
    fun observeCount(): Flow<Int>
}

@Dao
interface ProjectContactDao {
    @Query(
        """
        SELECT c.* FROM project_contacts c
        INNER JOIN project_contact_links l ON c.id = l.contactId
        WHERE l.projectId = :projectId
        ORDER BY l.isPrimary DESC, c.position ASC
        """,
    )
    fun observeByProject(projectId: String): Flow<List<ProjectContactEntity>>

    @Query("SELECT * FROM project_contacts ORDER BY position ASC, id ASC")
    fun observeAll(): Flow<List<ProjectContactEntity>>

    @Query("SELECT * FROM project_contacts ORDER BY position ASC, id ASC")
    suspend fun getAllOrdered(): List<ProjectContactEntity>

    @Query("SELECT * FROM project_contacts WHERE id = :id")
    suspend fun getById(id: String): ProjectContactEntity?

    @Upsert
    suspend fun upsert(entity: ProjectContactEntity)

    @Upsert
    suspend fun upsertAll(entities: List<ProjectContactEntity>)

    @Upsert
    suspend fun upsertLinks(links: List<ProjectContactLinkEntity>)

    @Query("DELETE FROM project_contact_links WHERE contactId IN (:contactIds)")
    suspend fun deleteLinksByContactIds(contactIds: List<String>)

    @Transaction
    suspend fun upsertWithLinks(entity: ProjectContactEntity, links: List<ProjectContactLinkEntity>) {
        upsert(entity)
        deleteLinksByContactIds(listOf(entity.id))
        if (links.isNotEmpty()) {
            upsertLinks(links)
        }
    }

    @Query("DELETE FROM project_contacts WHERE id = :id")
    suspend fun deleteById(id: String)

    @Transaction
    suspend fun deleteWithLinks(id: String) {
        deleteLinksByContactIds(listOf(id))
        deleteById(id)
    }

    @Query("DELETE FROM project_contact_links WHERE projectId = :projectId")
    suspend fun deleteLinksByProject(projectId: String)

    @Query("DELETE FROM project_contact_links")
    suspend fun deleteAllLinks()

    @Query("DELETE FROM project_contacts")
    suspend fun deleteAll()

    @Query("SELECT COUNT(*) FROM project_contacts")
    fun observeCount(): Flow<Int>
}

@Dao
interface ProjectDrawingDao {
    @Query("SELECT * FROM project_drawings WHERE projectId = :projectId ORDER BY importedAtSortKey DESC, position ASC")
    fun observeByProject(projectId: String): Flow<List<ProjectDrawingEntity>>

    @Query("SELECT * FROM project_drawings ORDER BY position ASC, id ASC")
    suspend fun getAllOrdered(): List<ProjectDrawingEntity>

    @Query("SELECT * FROM project_drawings WHERE projectId = :projectId ORDER BY position ASC, id ASC")
    suspend fun getByProject(projectId: String): List<ProjectDrawingEntity>

    @Query("SELECT * FROM project_drawings WHERE id = :id")
    suspend fun getById(id: String): ProjectDrawingEntity?

    @Upsert
    suspend fun upsert(entity: ProjectDrawingEntity)

    @Upsert
    suspend fun upsertAll(entities: List<ProjectDrawingEntity>)

    @Query("DELETE FROM project_drawings WHERE id = :id")
    suspend fun deleteById(id: String)

    @Query("DELETE FROM project_drawings WHERE projectId = :projectId")
    suspend fun deleteByProject(projectId: String)

    @Query("DELETE FROM project_drawings")
    suspend fun deleteAll()

    @Query("SELECT COUNT(*) FROM project_drawings")
    fun observeCount(): Flow<Int>
}

@Dao
interface ProjectDocumentDao {
    @Query("SELECT * FROM project_documents WHERE projectId = :projectId ORDER BY createdAtSortKey DESC, position ASC")
    fun observeByProject(projectId: String): Flow<List<ProjectDocumentEntity>>

    @Query("SELECT * FROM project_documents ORDER BY position ASC, id ASC")
    suspend fun getAllOrdered(): List<ProjectDocumentEntity>

    @Query("SELECT * FROM project_documents WHERE projectId = :projectId ORDER BY position ASC, id ASC")
    suspend fun getByProject(projectId: String): List<ProjectDocumentEntity>

    @Query("SELECT * FROM project_documents WHERE id = :id")
    suspend fun getById(id: String): ProjectDocumentEntity?

    @Upsert
    suspend fun upsert(entity: ProjectDocumentEntity)

    @Upsert
    suspend fun upsertAll(entities: List<ProjectDocumentEntity>)

    @Query("DELETE FROM project_documents WHERE id = :id")
    suspend fun deleteById(id: String)

    @Query("DELETE FROM project_documents WHERE projectId = :projectId")
    suspend fun deleteByProject(projectId: String)

    @Query("DELETE FROM project_documents")
    suspend fun deleteAll()

    @Query("SELECT COUNT(*) FROM project_documents")
    fun observeCount(): Flow<Int>
}

@Dao
interface ProjectFinancialRecordDao {
    @Query("SELECT * FROM project_financial_records WHERE statusRaw = :status ORDER BY dateSortKey DESC, position ASC")
    fun observeByStatus(status: String): Flow<List<ProjectFinancialRecordEntity>>

    @Query("SELECT * FROM project_financial_records WHERE projectId = :projectId ORDER BY dateSortKey DESC, position ASC")
    fun observeByProject(projectId: String): Flow<List<ProjectFinancialRecordEntity>>

    @Query("SELECT * FROM project_financial_records ORDER BY position ASC, id ASC")
    suspend fun getAllOrdered(): List<ProjectFinancialRecordEntity>

    @Query("SELECT * FROM project_financial_records WHERE projectId = :projectId ORDER BY position ASC, id ASC")
    suspend fun getByProject(projectId: String): List<ProjectFinancialRecordEntity>

    @Query("SELECT * FROM project_financial_records WHERE id = :id")
    suspend fun getById(id: String): ProjectFinancialRecordEntity?

    @Upsert
    suspend fun upsert(entity: ProjectFinancialRecordEntity)

    @Upsert
    suspend fun upsertAll(entities: List<ProjectFinancialRecordEntity>)

    @Query("DELETE FROM project_financial_records WHERE id = :id")
    suspend fun deleteById(id: String)

    @Query("DELETE FROM project_financial_records WHERE projectId = :projectId")
    suspend fun deleteByProject(projectId: String)

    @Query("DELETE FROM project_financial_records")
    suspend fun deleteAll()

    @Query("SELECT COUNT(*) FROM project_financial_records")
    fun observeCount(): Flow<Int>
}

@Dao
interface MaterialItemDao {
    @Query("SELECT * FROM material_items ORDER BY position ASC, id ASC")
    fun observeAll(): Flow<List<MaterialItemEntity>>

    @Query("SELECT * FROM material_items WHERE projectId = :projectId ORDER BY position ASC, id ASC")
    fun observeByProject(projectId: String): Flow<List<MaterialItemEntity>>

    @Query("SELECT * FROM material_items ORDER BY position ASC, id ASC")
    suspend fun getAllOrdered(): List<MaterialItemEntity>

    @Query("SELECT * FROM material_items WHERE projectId = :projectId ORDER BY position ASC, id ASC")
    suspend fun getByProject(projectId: String): List<MaterialItemEntity>

    @Query("SELECT * FROM material_items WHERE id = :id")
    suspend fun getById(id: String): MaterialItemEntity?

    @Upsert
    suspend fun upsert(entity: MaterialItemEntity)

    @Upsert
    suspend fun upsertAll(entities: List<MaterialItemEntity>)

    @Query("DELETE FROM material_items WHERE id = :id")
    suspend fun deleteById(id: String)

    @Query("DELETE FROM material_items WHERE projectId = :projectId")
    suspend fun deleteByProject(projectId: String)

    @Query("DELETE FROM material_items")
    suspend fun deleteAll()

    @Query("SELECT COUNT(*) FROM material_items")
    fun observeCount(): Flow<Int>
}

@Dao
interface QuoteItemDao {
    @Query("SELECT * FROM quote_items ORDER BY position ASC, id ASC")
    fun observeAll(): Flow<List<QuoteItemEntity>>

    @Query("SELECT * FROM quote_items WHERE projectId = :projectId ORDER BY position ASC, id ASC")
    fun observeByProject(projectId: String): Flow<List<QuoteItemEntity>>

    @Query("SELECT * FROM quote_items ORDER BY position ASC, id ASC")
    suspend fun getAllOrdered(): List<QuoteItemEntity>

    @Query("SELECT * FROM quote_items WHERE projectId = :projectId ORDER BY position ASC, id ASC")
    suspend fun getByProject(projectId: String): List<QuoteItemEntity>

    @Query("SELECT * FROM quote_items WHERE id = :id")
    suspend fun getById(id: String): QuoteItemEntity?

    @Upsert
    suspend fun upsert(entity: QuoteItemEntity)

    @Upsert
    suspend fun upsertAll(entities: List<QuoteItemEntity>)

    @Query("DELETE FROM quote_items WHERE id = :id")
    suspend fun deleteById(id: String)

    @Query("DELETE FROM quote_items WHERE projectId = :projectId")
    suspend fun deleteByProject(projectId: String)

    @Query("DELETE FROM quote_items")
    suspend fun deleteAll()

    @Query("SELECT COUNT(*) FROM quote_items")
    fun observeCount(): Flow<Int>
}

@Dao
interface LaborRecordDao {
    @Query("SELECT * FROM labor_records ORDER BY dateSortKey DESC, position ASC")
    fun observeAll(): Flow<List<LaborRecordEntity>>

    @Query("SELECT * FROM labor_records WHERE projectId = :projectId ORDER BY dateSortKey DESC, position ASC")
    fun observeByProject(projectId: String): Flow<List<LaborRecordEntity>>

    @Query("SELECT * FROM labor_records ORDER BY position ASC, id ASC")
    suspend fun getAllOrdered(): List<LaborRecordEntity>

    @Query("SELECT * FROM labor_records WHERE projectId = :projectId ORDER BY position ASC, id ASC")
    suspend fun getByProject(projectId: String): List<LaborRecordEntity>

    @Query("SELECT * FROM labor_records WHERE id = :id")
    suspend fun getById(id: String): LaborRecordEntity?

    @Upsert
    suspend fun upsert(entity: LaborRecordEntity)

    @Upsert
    suspend fun upsertAll(entities: List<LaborRecordEntity>)

    @Query("DELETE FROM labor_records WHERE id = :id")
    suspend fun deleteById(id: String)

    @Query("DELETE FROM labor_records WHERE projectId = :projectId")
    suspend fun deleteByProject(projectId: String)

    @Query("DELETE FROM labor_records")
    suspend fun deleteAll()

    @Query("SELECT COUNT(*) FROM labor_records")
    fun observeCount(): Flow<Int>
}

@Dao
interface QuickNoteDao {
    @Query("SELECT * FROM quick_notes ORDER BY updatedAtSortKey DESC, position ASC")
    fun observeAll(): Flow<List<QuickNoteEntity>>

    @Query("SELECT * FROM quick_notes ORDER BY position ASC, id ASC")
    suspend fun getAllOrdered(): List<QuickNoteEntity>

    @Query("SELECT * FROM quick_notes WHERE projectId = :projectId ORDER BY position ASC, id ASC")
    suspend fun getByProject(projectId: String): List<QuickNoteEntity>

    @Query("SELECT * FROM quick_notes WHERE id = :id")
    suspend fun getById(id: String): QuickNoteEntity?

    @Upsert
    suspend fun upsert(entity: QuickNoteEntity)

    @Upsert
    suspend fun upsertAll(entities: List<QuickNoteEntity>)

    @Query("DELETE FROM quick_notes WHERE id = :id")
    suspend fun deleteById(id: String)

    @Query("DELETE FROM quick_notes WHERE projectId = :projectId")
    suspend fun deleteByProject(projectId: String)

    @Query("DELETE FROM quick_notes")
    suspend fun deleteAll()

    @Query("SELECT COUNT(*) FROM quick_notes")
    fun observeCount(): Flow<Int>
}

@Dao
interface BackupOpaqueCollectionDao {
    @Query("SELECT * FROM backup_opaque_collections")
    suspend fun getAll(): List<BackupOpaqueCollectionEntity>

    @Query("SELECT collectionKey FROM backup_opaque_collections ORDER BY collectionKey")
    suspend fun getAllKeys(): List<String>

    @Query("SELECT collectionKey FROM backup_opaque_collections ORDER BY collectionKey")
    fun observeAllKeys(): Flow<List<String>>

    @Query(
        """
        SELECT collectionKey FROM backup_opaque_collections
        WHERE collectionKey = :key OR collectionKey LIKE :chunkPrefix ESCAPE '!'
        ORDER BY collectionKey
        """,
    )
    suspend fun getKeysForCollection(key: String, chunkPrefix: String): List<String>

    @Query(
        """
        SELECT collectionKey FROM backup_opaque_collections
        WHERE collectionKey = :key OR collectionKey LIKE :chunkPrefix ESCAPE '!'
        ORDER BY collectionKey
        """,
    )
    fun observeKeysForCollection(key: String, chunkPrefix: String): Flow<List<String>>

    @Query("SELECT * FROM backup_opaque_collections WHERE collectionKey = :key")
    fun observeByKey(key: String): Flow<BackupOpaqueCollectionEntity?>

    @Query("SELECT * FROM backup_opaque_collections WHERE collectionKey = :key")
    suspend fun getByKey(key: String): BackupOpaqueCollectionEntity?

    @Upsert
    suspend fun upsert(entity: BackupOpaqueCollectionEntity)

    @Upsert
    suspend fun upsertAll(entities: List<BackupOpaqueCollectionEntity>)

    @Query("DELETE FROM backup_opaque_collections WHERE collectionKey = :key OR collectionKey LIKE :chunkPrefix ESCAPE '!'")
    suspend fun deleteKeyAndChunks(key: String, chunkPrefix: String)

    @Query("DELETE FROM backup_opaque_collections")
    suspend fun deleteAll()
}

package com.chengjinfang.sitekeeper.core.database

import android.content.Context
import androidx.room.Database
import androidx.room.Room
import androidx.room.RoomDatabase
import androidx.sqlite.db.SupportSQLiteDatabase

@Database(
    entities = [
        ProjectEntity::class,
        DailyLogEntity::class,
        SiteTodoEntity::class,
        ProgressTaskEntity::class,
        ProjectContactEntity::class,
        ProjectContactLinkEntity::class,
        ProjectDrawingEntity::class,
        ProjectDocumentEntity::class,
        ProjectFinancialRecordEntity::class,
        MaterialItemEntity::class,
        QuoteItemEntity::class,
        LaborRecordEntity::class,
        QuickNoteEntity::class,
        BackupOpaqueCollectionEntity::class,
    ],
    version = 1,
    exportSchema = true,
)
abstract class SitekeeperDatabase : RoomDatabase() {
    abstract fun projectDao(): ProjectDao
    abstract fun dailyLogDao(): DailyLogDao
    abstract fun siteTodoDao(): SiteTodoDao
    abstract fun progressTaskDao(): ProgressTaskDao
    abstract fun projectContactDao(): ProjectContactDao
    abstract fun projectDrawingDao(): ProjectDrawingDao
    abstract fun projectDocumentDao(): ProjectDocumentDao
    abstract fun projectFinancialRecordDao(): ProjectFinancialRecordDao
    abstract fun materialItemDao(): MaterialItemDao
    abstract fun quoteItemDao(): QuoteItemDao
    abstract fun laborRecordDao(): LaborRecordDao
    abstract fun quickNoteDao(): QuickNoteDao
    abstract fun backupOpaqueCollectionDao(): BackupOpaqueCollectionDao

    companion object {
        private val foreignKeysCallback = object : Callback() {
            override fun onOpen(db: SupportSQLiteDatabase) {
                super.onOpen(db)
                db.execSQL("PRAGMA foreign_keys=ON")
            }
        }

        fun create(context: Context, dbName: String = "sitekeeper.db"): SitekeeperDatabase =
            Room.databaseBuilder(
                context.applicationContext,
                SitekeeperDatabase::class.java,
                dbName,
            )
                .setJournalMode(JournalMode.WRITE_AHEAD_LOGGING)
                .addCallback(foreignKeysCallback)
                .build()

        fun createInMemory(context: Context): SitekeeperDatabase =
            Room.inMemoryDatabaseBuilder(
                context.applicationContext,
                SitekeeperDatabase::class.java,
            )
                .addCallback(foreignKeysCallback)
                .build()
    }
}

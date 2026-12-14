package com.chengjinfang.sitekeeper.core.backup

import com.chengjinfang.sitekeeper.core.model.BackupJsonCodec
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import com.chengjinfang.sitekeeper.core.model.randomSitekeeperUuid
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.nio.file.LinkOption
import java.nio.file.StandardCopyOption
import java.util.UUID
import kotlinx.serialization.Serializable

/**
 * Persistent JSON state machine for crash-safe backup restore transactions.
 */
class BackupRestoreJournal private constructor(
    val journalFile: File,
    private var currentRecord: Record,
) {
    @Serializable
    enum class State {
        PREPARED,
        APPLYING_FILES,
        COMMITTING_DB,
        COMPLETED,
        FAILED,
    }

    @Serializable
    data class Record(
        val transactionId: String,
        val state: State,
        val stagingDirName: String,
        val overwriteExistingFiles: Boolean,
        val createdAt: String,
        val updatedAt: String,
        val failureReason: String? = null,
    )

    val record: Record
        get() = currentRecord

    val state: State
        get() = currentRecord.state

    fun transitionTo(nextState: State, failureReason: String? = null): Record {
        requireValidTransition(currentRecord.state, nextState)
        val updated = currentRecord.copy(
            state = nextState,
            updatedAt = BusinessDateText.nowUtcIso().rawText,
            failureReason = failureReason ?: if (nextState == State.FAILED) currentRecord.failureReason else null,
        )
        writeAtomic(journalFile, updated)
        currentRecord = updated
        return updated
    }

    fun markApplyingFiles(): Record = transitionTo(State.APPLYING_FILES)

    fun markCommittingDb(): Record = transitionTo(State.COMMITTING_DB)

    fun markCompleted(): Record = transitionTo(State.COMPLETED)

    fun markFailed(reason: String): Record = transitionTo(State.FAILED, failureReason = reason)

    fun delete() {
        journalFile.delete()
    }

    companion object {
        private const val CLEANUP_PREFIX = ".sitekeeper_restore_cleanup_"

        /** Remove the recovery pointer before best-effort disposal of its contents. */
        fun retireTransaction(directory: File) {
            val parent = directory.absoluteFile.parentFile ?: throw IOException("Invalid restore directory")
            val cleanup = File(parent, "$CLEANUP_PREFIX${UUID.randomUUID()}")
            Files.move(directory.toPath(), cleanup.toPath(), StandardCopyOption.ATOMIC_MOVE)
            cleanup.deleteRecursively()
        }

        fun cleanRetiredTransactions(parent: File) {
            parent.listFiles { _, name -> name.startsWith(CLEANUP_PREFIX) }?.forEach { directory ->
                val suffix = directory.name.removePrefix(CLEANUP_PREFIX)
                val id = runCatching { UUID.fromString(suffix) }.getOrNull()
                if (id?.toString() == suffix && Files.isDirectory(directory.toPath(), LinkOption.NOFOLLOW_LINKS)) {
                    directory.deleteRecursively()
                }
            }
        }

        private val VALID_TRANSITIONS: Map<State, Set<State>> = mapOf(
            State.PREPARED to setOf(State.APPLYING_FILES, State.COMMITTING_DB, State.FAILED),
            State.APPLYING_FILES to setOf(State.COMMITTING_DB, State.FAILED),
            State.COMMITTING_DB to setOf(State.COMPLETED, State.FAILED),
            State.COMPLETED to emptySet(),
            State.FAILED to emptySet(),
        )

        fun begin(
            journalFile: File,
            stagingDirName: String,
            overwriteExistingFiles: Boolean,
            transactionId: String = randomSitekeeperUuid(),
        ): BackupRestoreJournal {
            require(BackupPathSecurity.isSafeLeaf(stagingDirName)) {
                "Staging directory name must be a safe leaf: $stagingDirName"
            }
            val now = BusinessDateText.nowUtcIso().rawText
            val record = Record(
                transactionId = transactionId,
                state = State.PREPARED,
                stagingDirName = stagingDirName,
                overwriteExistingFiles = overwriteExistingFiles,
                createdAt = now,
                updatedAt = now,
            )
            writeAtomic(journalFile, record)
            return BackupRestoreJournal(journalFile, record)
        }

        fun load(journalFile: File): BackupRestoreJournal? {
            if (!journalFile.exists() || !journalFile.isFile) return null
            val raw = journalFile.readText(Charsets.UTF_8)
            val record = BackupJsonCodec.json.decodeFromString(Record.serializer(), raw)
            return BackupRestoreJournal(journalFile, record)
        }

        private fun requireValidTransition(from: State, to: State) {
            val allowed = VALID_TRANSITIONS[from].orEmpty()
            check(to in allowed) {
                "Invalid restore journal state transition: $from -> $to"
            }
        }

        private fun writeAtomic(target: File, record: Record) {
            val parent = target.absoluteFile.parentFile
                ?: throw IOException("Invalid journal path: ${target.path}")
            if (!parent.exists() && !parent.mkdirs()) {
                throw IOException("Failed to create journal parent directory: ${parent.path}")
            }
            val temp = File(parent, ".${target.name}.${UUID.randomUUID()}.tmp")
            try {
                temp.writeText(
                    BackupJsonCodec.json.encodeToString(Record.serializer(), record),
                    Charsets.UTF_8,
                )
                try {
                    Files.move(
                        temp.toPath(),
                        target.toPath(),
                        StandardCopyOption.REPLACE_EXISTING,
                        StandardCopyOption.ATOMIC_MOVE,
                    )
                } catch (_: IOException) {
                    Files.move(temp.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING)
                }
            } finally {
                temp.delete()
            }
        }
    }
}

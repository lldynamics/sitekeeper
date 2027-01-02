import Foundation
import GRDB

struct RepositoryFTSSearchHit: Equatable, Sendable {
    let collection: RepositoryCollection
    let id: UUID
    let projectID: UUID?
    let title: String
    let rank: Double
}

struct RepositoryLaborRollup: Equatable, Sendable {
    let recordCount: Int
    let settledCount: Int
    let unsettledCount: Int
    let unspecifiedUnitCount: Int
    let unpricedCount: Int
    let invalidCount: Int
    let hasPrecisionError: Bool
    let totalCost: Decimal?
    let unsettledCost: Decimal?
}

/// Manages the SQLite `candidate-v11-fts5-rollups` FTS5 full-text index (with CJK bigram tokens)
/// and transaction-maintained exact Decimal rollup tables.
enum SQLiteRepositorySearchIndex {
    static let indexedCollections: [RepositoryCollection] = [
        .projects, .dailyLogs, .siteTodos, .progressTasks,
        .projectFinancialRecords, .projectWarehouseMovements,
        .materialItems, .quoteItems, .laborRecords,
        .projectContacts, .projectDrawings, .projectDocuments,
        .quickNotes, .supplierProfiles, .materialPriceEntries,
        .constructionMethods
    ]
    private static let indexedSet = Set(indexedCollections)
    private static let unassignedProjectKey = "__UNASSIGNED__"

    static func upgrade(_ db: Database) throws {
        try db.execute(sql: """
            CREATE VIRTUAL TABLE search_index_fts USING fts5(
                collection UNINDEXED,
                record_id UNINDEXED,
                project_id UNINDEXED,
                title,
                body,
                bigrams,
                tokenize='unicode61 remove_diacritics 2'
            );
            CREATE TABLE project_finance_rollups (
                project_key TEXT NOT NULL,
                financial_status TEXT NOT NULL,
                direction TEXT NOT NULL,
                record_count INTEGER NOT NULL DEFAULT 0,
                active_count INTEGER NOT NULL DEFAULT 0,
                invalid_amount_count INTEGER NOT NULL DEFAULT 0,
                has_precision_error INTEGER NOT NULL DEFAULT 0,
                income_decimal TEXT NOT NULL DEFAULT '0',
                expense_decimal TEXT NOT NULL DEFAULT '0',
                PRIMARY KEY (project_key, financial_status, direction)
            );
            CREATE TABLE project_labor_rollups (
                project_key TEXT PRIMARY KEY NOT NULL,
                record_count INTEGER NOT NULL DEFAULT 0,
                settled_count INTEGER NOT NULL DEFAULT 0,
                unsettled_count INTEGER NOT NULL DEFAULT 0,
                unspecified_unit_count INTEGER NOT NULL DEFAULT 0,
                unpriced_count INTEGER NOT NULL DEFAULT 0,
                invalid_count INTEGER NOT NULL DEFAULT 0,
                has_precision_error INTEGER NOT NULL DEFAULT 0,
                total_cost_decimal TEXT NOT NULL DEFAULT '0',
                unsettled_cost_decimal TEXT NOT NULL DEFAULT '0'
            );
            """)
        try rebuildAllFTS(in: db)
        try rebuildAllRollups(in: db)
    }

    static func upgradeRowIDMap(_ db: Database) throws {
        try db.execute(sql: """
            CREATE TABLE IF NOT EXISTS search_index_fts_map (
                collection TEXT NOT NULL,
                record_id TEXT NOT NULL,
                fts_rowid INTEGER NOT NULL,
                PRIMARY KEY (collection, record_id)
            );
            DELETE FROM search_index_fts_map;
            INSERT OR REPLACE INTO search_index_fts_map(collection, record_id, fts_rowid)
            SELECT collection, record_id, rowid FROM search_index_fts;
            """)
    }

    static func syncFTS(for record: RepositoryRecord, in db: Database) throws {
        guard indexedSet.contains(record.collection) else { return }
        try deleteFTS(collection: record.collection, id: record.id, in: db)
        try insertFTS(
            collection: record.collection,
            id: record.id,
            projectID: record.projectID,
            title: record.title,
            body: record.searchText,
            in: db
        )
    }

    static func deleteFTS(collection: RepositoryCollection, id: String, in db: Database) throws {
        guard indexedSet.contains(collection) else { return }
        if try db.tableExists("search_index_fts_map") {
            if let rowID = try Int64.fetchOne(
                db,
                sql: "SELECT fts_rowid FROM search_index_fts_map WHERE collection = ? AND record_id = ?",
                arguments: [collection.rawValue, id]
            ) {
                try db.execute(sql: "DELETE FROM search_index_fts WHERE rowid = ?", arguments: [rowID])
                try db.execute(
                    sql: "DELETE FROM search_index_fts_map WHERE collection = ? AND record_id = ?",
                    arguments: [collection.rawValue, id]
                )
            }
            return
        }
        try db.execute(
            sql: "DELETE FROM search_index_fts WHERE collection = ? AND record_id = ?",
            arguments: [collection.rawValue, id]
        )
    }

    static func rebuildAllFTS(in db: Database) throws {
        try db.execute(sql: "DELETE FROM search_index_fts")
        if try db.tableExists("search_index_fts_map") {
            try db.execute(sql: "DELETE FROM search_index_fts_map")
        }
        for collection in indexedCollections {
            var lastID = ""
            while true {
                let rows = try Row.fetchAll(
                    db,
                    sql: "SELECT id, project_id, title, search_text FROM \(collection.rawValue) WHERE id > ? ORDER BY id LIMIT 200",
                    arguments: [lastID]
                )
                guard !rows.isEmpty else { break }
                for row in rows {
                    let id: String = row["id"]
                    try insertFTS(
                        collection: collection,
                        id: id,
                        projectID: row["project_id"],
                        title: row["title"],
                        body: row["search_text"],
                        in: db
                    )
                    lastID = id
                }
            }
        }
    }

    static func rebuildAllRollups(in db: Database) throws {
        try db.execute(sql: "DELETE FROM project_finance_rollups")
        try db.execute(sql: "DELETE FROM project_labor_rollups")
        let financeProjects = try Row.fetchAll(db, sql: "SELECT DISTINCT project_id FROM projectFinancialRecords")
        for row in financeProjects {
            let projectID: String? = row["project_id"]
            try refreshFinanceRollup(projectID: projectID, in: db)
        }
        let laborProjects = try Row.fetchAll(db, sql: "SELECT DISTINCT project_id FROM laborRecords")
        for row in laborProjects {
            let projectID: String? = row["project_id"]
            try refreshLaborRollup(projectID: projectID, in: db)
        }
    }

    static func refreshFinanceRollup(projectID: String?, in db: Database) throws {
        let projectKey = projectID ?? unassignedProjectKey
        try db.execute(sql: "DELETE FROM project_finance_rollups WHERE project_key = ?", arguments: [projectKey])
        let predicate = projectID == nil ? "project_id IS NULL" : "project_id = ?"
        let args: StatementArguments = projectID.map { [$0] } ?? []
        let cursor = try Row.fetchCursor(
            db,
            sql: "SELECT amount, direction, financial_status FROM projectFinancialRecords WHERE \(predicate)",
            arguments: args
        )
        struct BucketKey: Hashable {
            let status: String
            let direction: String
        }
        var buckets: [BucketKey: RepositoryFinancialAccumulator] = [:]
        while let row = try cursor.next() {
            let status: String = row["financial_status"]
            let direction: String = row["direction"]
            let key = BucketKey(status: status, direction: direction)
            var acc = buckets[key] ?? RepositoryFinancialAccumulator()
            try acc.add(amount: row["amount"], direction: direction, status: status)
            buckets[key] = acc
        }
        for (key, acc) in buckets {
            let summary = acc.result()
            try db.execute(
                sql: """
                    INSERT INTO project_finance_rollups(
                        project_key, financial_status, direction, record_count, active_count,
                        invalid_amount_count, has_precision_error, income_decimal, expense_decimal
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                    """,
                arguments: [
                    projectKey, key.status, key.direction, summary.count, summary.activeCount,
                    summary.invalidAmountCount, summary.hasPrecisionError ? 1 : 0,
                    decimalString(summary.income ?? .zero),
                    decimalString(summary.expense ?? .zero)
                ]
            )
        }
    }
}

extension SQLiteRepositorySearchIndex {

    static func refreshLaborRollup(projectID: String?, in db: Database) throws {
        let projectKey = projectID ?? unassignedProjectKey
        try db.execute(sql: "DELETE FROM project_labor_rollups WHERE project_key = ?", arguments: [projectKey])
        let predicate = projectID == nil ? "project_id IS NULL" : "project_id = ?"
        let args: StatementArguments = projectID.map { [$0] } ?? []
        let cursor = try Row.fetchCursor(
            db,
            sql: "SELECT workers, hours, unit_rate, workload_unit, is_settled FROM laborRecords WHERE \(predicate)",
            arguments: args
        )
        var acc = RepositoryLaborAccumulator()
        var recordCount = 0
        var settledCount = 0
        var unsettledCount = 0
        while let row = try cursor.next() {
            let rawUnit: String = row["workload_unit"]
            guard let unit = LaborWorkloadUnit(rawValue: rawUnit) else { throw RepositoryError.integrityFailure }
            let settled: Bool = row["is_settled"]
            recordCount += 1
            if settled { settledCount += 1 } else { unsettledCount += 1 }
            acc.add(RepositoryLaborFields(
                workers: row["workers"], hours: row["hours"], unitRate: row["unit_rate"],
                workloadUnit: unit, teamName: "", workType: "", isSettled: settled
            ))
        }
        guard recordCount > 0 else { return }
        let summary = acc.result()
        try db.execute(
            sql: """
                INSERT INTO project_labor_rollups(
                    project_key, record_count, settled_count, unsettled_count,
                    unspecified_unit_count, unpriced_count, invalid_count, has_precision_error,
                    total_cost_decimal, unsettled_cost_decimal
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                """,
            arguments: [
                projectKey, recordCount, settledCount, unsettledCount,
                summary.unconfirmedUnitCount, summary.unpricedCount, summary.invalidValueCount,
                summary.hasPrecisionError ? 1 : 0,
                decimalString(summary.knownSubtotal ?? .zero),
                decimalString(summary.knownUnsettledSubtotal ?? .zero)
            ]
        )
    }

    private static func financeRollupRows(
        project: RepositoryProjectFilter, status: ProjectFinancialStatus?,
        direction: ProjectFinancialDirection?, in db: Database
    ) throws -> [Row] {
        var clauses = ["1=1"]
        var args: StatementArguments = []
        switch project {
        case .all: break
        case .unassigned:
            clauses.append("project_key = ?")
            args += [unassignedProjectKey]
        case .project(let id):
            clauses.append("project_key = ?")
            args += [id.uuidString]
        }
        if let status {
            clauses.append("financial_status = ?")
            args += [status.rawValue]
        }
        if let direction {
            clauses.append("direction = ?")
            args += [direction.rawValue]
        }
        return try Row.fetchAll(
            db,
            sql: """
                SELECT record_count, active_count, invalid_amount_count, has_precision_error,
                       income_decimal, expense_decimal
                FROM project_finance_rollups WHERE \(clauses.joined(separator: " AND "))
                """,
            arguments: args
        )
    }

    /// An invalid or overflowing component marks the whole result as incomplete.
    /// Continue accumulating other columns so their diagnostics are preserved.
    private static func addRollupValue(_ text: String, to sum: inout Decimal, precisionError: inout Bool) {
        guard let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")),
              decimalString(value) == text else {
            precisionError = true
            return
        }
        let next = DecimalMath.add(sum, value)
        if next.isNaN { precisionError = true } else { sum = next }
    }

    static func readFinanceRollup(
        project: RepositoryProjectFilter,
        status: ProjectFinancialStatus?,
        direction: ProjectFinancialDirection?,
        in db: Database
    ) throws -> RepositoryFinancialSummary {
        let rows = try financeRollupRows(project: project, status: status, direction: direction, in: db)
        var count = 0
        var activeCount = 0
        var invalidCount = 0
        var precisionError = false
        var income = Decimal.zero
        var expense = Decimal.zero
        for row in rows {
            count += row["record_count"] as Int
            activeCount += row["active_count"] as Int
            invalidCount += row["invalid_amount_count"] as Int
            if (row["has_precision_error"] as Int) != 0 { precisionError = true }
            addRollupValue(row["income_decimal"], to: &income, precisionError: &precisionError)
            addRollupValue(row["expense_decimal"], to: &expense, precisionError: &precisionError)
        }
        let balance = DecimalMath.subtract(income, expense)
        if balance.isNaN { precisionError = true }
        let valid = invalidCount == 0 && !precisionError
        return RepositoryFinancialSummary(
            count: count,
            activeCount: activeCount,
            invalidAmountCount: invalidCount,
            hasPrecisionError: precisionError,
            income: valid ? income : nil,
            expense: valid ? expense : nil,
            balance: valid ? balance : nil
        )
    }

    static func readLaborRollup(project: RepositoryProjectFilter, in db: Database) throws -> RepositoryLaborRollup {
        var predicate = "1=1"
        var args: StatementArguments = []
        switch project {
        case .all: break
        case .unassigned:
            predicate = "project_key = ?"
            args = [unassignedProjectKey]
        case .project(let id):
            predicate = "project_key = ?"
            args = [id.uuidString]
        }
        let rows = try Row.fetchAll(
            db,
            sql: """
                SELECT record_count, settled_count, unsettled_count, unspecified_unit_count,
                       unpriced_count, invalid_count, has_precision_error,
                       total_cost_decimal, unsettled_cost_decimal
                FROM project_labor_rollups WHERE \(predicate)
                """,
            arguments: args
        )
        var recordCount = 0, settledCount = 0, unsettledCount = 0
        var unspecifiedCount = 0, unpricedCount = 0, invalidCount = 0
        var precisionError = false
        var totalCost = Decimal.zero, unsettledCost = Decimal.zero
        for row in rows {
            recordCount += row["record_count"] as Int
            settledCount += row["settled_count"] as Int
            unsettledCount += row["unsettled_count"] as Int
            unspecifiedCount += row["unspecified_unit_count"] as Int
            unpricedCount += row["unpriced_count"] as Int
            invalidCount += row["invalid_count"] as Int
            if (row["has_precision_error"] as Int) != 0 { precisionError = true }
            addRollupValue(row["total_cost_decimal"], to: &totalCost, precisionError: &precisionError)
            addRollupValue(row["unsettled_cost_decimal"], to: &unsettledCost, precisionError: &precisionError)
        }
        let valid = invalidCount == 0 && unpricedCount == 0 && !precisionError
        return RepositoryLaborRollup(
            recordCount: recordCount,
            settledCount: settledCount,
            unsettledCount: unsettledCount,
            unspecifiedUnitCount: unspecifiedCount,
            unpricedCount: unpricedCount,
            invalidCount: invalidCount,
            hasPrecisionError: precisionError,
            totalCost: valid ? totalCost : nil,
            unsettledCost: valid ? unsettledCost : nil
        )
    }

    private static func insertFTS(
        collection: RepositoryCollection,
        id: String,
        projectID: String?,
        title: String,
        body: String,
        in db: Database
    ) throws {
        let normalizedTitle = RepositorySearch.normalize(title)
        let combined = normalizedTitle.isEmpty ? body : "\(normalizedTitle) \(body)"
        let tokens = indexTokens(for: combined)
        try db.execute(
            sql: "INSERT INTO search_index_fts(collection, record_id, project_id, title, body, bigrams) VALUES (?, ?, ?, ?, ?, ?)",
            arguments: [collection.rawValue, id, projectID, title, body, tokens]
        )
        if try db.tableExists("search_index_fts_map") {
            try db.execute(
                sql: "INSERT OR REPLACE INTO search_index_fts_map(collection, record_id, fts_rowid) VALUES (?, ?, ?)",
                arguments: [collection.rawValue, id, db.lastInsertedRowID]
            )
        }
    }

    private static func decimalString(_ value: Decimal) -> String {
        NSDecimalNumber(decimal: value).stringValue
    }
}

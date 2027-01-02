import SwiftUI

extension ProjectContactDatabaseView {
    func handleContactExportCompletion(_ result: Result<URL, Error>) {
        let outcome = ExportCompletionHandler.evaluate(result, source: "ProjectContactDatabaseView")
        operationNotice = ExportCompletionHandler.notice(for: outcome) {
            guard exportPayload != nil else { return }
            showExporter = true
        }
    }

    func openFocusedContactIfNeeded() {
        guard let focusedContactId, !didOpenFocusedContact,
              let contact = projectContacts.first(where: { $0.id == focusedContactId }) else { return }
        didOpenFocusedContact = true
        searchText = ""
        selectedProjectId = contact.projectId
        Task { @MainActor in
            editingContact = contact
        }
    }

    func deleteContact(_ contact: ProjectContact) {
        deleteContacts(Set([contact.id]), source: "ProjectContactDatabaseView")
    }

    func deleteContacts(_ ids: Set<UUID>, source: String = "ProjectContactDatabaseView") {
        guard store.canEditBusinessData else { return }
        guard !ids.isEmpty else { return }
        let targets = projectContacts.filter { ids.contains($0.id) }
        guard !targets.isEmpty else { return }

        let deletion = store.removeProjectContacts(
            ids: ids,
            audit: DataStoreDeletionAuditContext(
                summary: String(format: AppLocalization.string("删除联系人 %lld 位"), Int64(targets.count)),
                detail: contactAuditDetail(targets),
                source: source
            )
        )
        queueContactDeletion(
            deletion,
            message: String(format: AppLocalization.string("已删除 %lld 位联系人"), Int64(deletion.deletedCount))
        )
    }

    func deleteContacts(_ items: [ProjectContact]) {
        deleteContacts(Set(items.map(\.id)))
    }

    func queueContactDeletion(
        _ deletion: DataStoreRemovalResult<ProjectContact>,
        message: String
    ) {
        guard !deletion.isEmpty else { return }
        undoableDeletion.queue(
            notice: $operationNotice,
            message: message,
            commit: {
                store.scheduleSave()
            },
            undo: {
                store.restoreProjectContacts(from: deletion)
                store.scheduleSave()
            },
            audit: deletion.audit.map(UndoableDeletionAuditContext.init)
        )
    }

    func contactAuditDetail(_ contacts: [ProjectContact]) -> String {
        ListFormatter.localizedString(
            byJoining: contacts.map { contact in
                [contact.name, contact.phone, projectName(contact.projectId)]
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")
            }
        )
    }

    func preferredContact(_ contacts: [ProjectContact]) -> ProjectContact? {
        let valid = Set(projects.map(\.id))
        func score(_ contact: ProjectContact) -> Int {
            [contact.name, contact.company, contact.phone, contact.note].filter { !$0.isEmpty }.count +
                Set(contact.relatedProjectIds).intersection(valid).count
        }
        return contacts.filter { valid.contains($0.projectId) }.max {
            score($0) == score($1) ? $0.id.uuidString > $1.id.uuidString : score($0) < score($1)
        }
    }

    static func mergedNotes(_ contacts: [ProjectContact], primary: ProjectContact) -> String {
        var seen = Set<String>()
        return ([primary] + contacts.sorted { $0.id.uuidString < $1.id.uuidString })
            .map { $0.note.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }.joined(separator: "\n")
    }

    func mergeDuplicateContacts(phone: String) {
        guard store.canEditBusinessData else { return }
        let phoneKey = normalizedPhone(phone)
        let all = projectContacts.filter { normalizedPhone($0.phone) == phoneKey }
        guard all.count > 1 else { return }

        let valid = Set(projects.map(\.id))
        guard let originalBest = preferredContact(all) else { return }

        var mergedBest = originalBest
        var mergedRelated = Set(mergedBest.relatedProjectIds)
        for other in all where other.id != mergedBest.id {
            mergedRelated.insert(other.projectId)
            mergedRelated.formUnion(other.relatedProjectIds)
            if mergedBest.company.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !other.company.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                mergedBest.company = other.company
            }
        }
        mergedBest.note = Self.mergedNotes(all, primary: originalBest)
        mergedRelated.formIntersection(valid)
        mergedRelated.remove(mergedBest.projectId)
        mergedBest.relatedProjectIds = Array(mergedRelated)

        let idsToDelete = Set(all.map(\.id)).subtracting([mergedBest.id])
        let targets = projectContacts.filter { idsToDelete.contains($0.id) }
        guard !targets.isEmpty else { return }

        store.upsertProjectContact(mergedBest)
        let deletion = store.removeProjectContacts(
            ids: idsToDelete,
            audit: DataStoreDeletionAuditContext(
                summary: String(format: AppLocalization.string("合并重复联系人，删除 %lld 位"), Int64(targets.count)),
                detail: "\(phoneKey) · \(contactAuditDetail(targets))",
                source: "ProjectContactDatabaseView"
            )
        )
        guard !deletion.isEmpty else { return }
        undoableDeletion.queue(
            notice: $operationNotice,
            message: String(format: AppLocalization.string("已合并联系人，删除 %lld 个重复项"), Int64(deletion.deletedCount)),
            commit: {
                store.scheduleSave()
            },
            undo: {
                store.upsertProjectContact(originalBest)
                store.restoreProjectContacts(from: deletion)
                store.scheduleSave()
            },
            audit: deletion.audit.map(UndoableDeletionAuditContext.init)
        )
    }

    func exportContactsVCard() {
        guard !filteredContacts.isEmpty else {
            operationNotice = .info(AppLocalization.string("暂无联系人"))
            return
        }
        exportPayload = ExportPayload(
            data: Self.contactsVCardData(contacts: filteredContacts, projects: projects),
            contentType: .vCard,
            defaultFilename: AppLocalization.string("项目联系人.vcf")
        )
        showExporter = true
    }

    static func contactsVCardData(contacts: [ProjectContact], projects: [Project]) -> Data {
        let names = Dictionary(projects.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        var lines: [String] = []
        for contact in contacts {
            lines.append("BEGIN:VCARD")
            lines.append("VERSION:3.0")
            lines.append("FN:\(vCardText(contact.name))")
            // The app stores one free-form name. Keep it intact in the given-name
            // component instead of asking vCard consumers to infer name parts from FN.
            lines.append("N:;\(vCardText(contact.name));;;")
            let cleaned = ContactPhone.dialString(contact.phone)
            if !cleaned.isEmpty {
                lines.append("TEL;TYPE=CELL:\(cleaned)")
            }
            if !contact.company.isEmpty {
                lines.append("ORG:\(vCardText(contact.company))")
            }
            var notes: [String] = []
            if !contact.note.isEmpty { notes.append(contact.note) }
            let projectRef = names[contact.projectId]
                ?? AppLocalization.string("未知项目")
            if !projectRef.isEmpty {
                notes.append("项目:" + projectRef)
            }
            let relatedNames = contact.relatedProjectIds.compactMap { id in
                names[id]
            }
            if !relatedNames.isEmpty {
                notes.append("历史项目:" + relatedNames.joined(separator: "、"))
            }
            if !notes.isEmpty { lines.append("NOTE:\(vCardText(notes.joined(separator: "\n")))") }
            lines.append("END:VCARD")
        }
        return Data(lines.map(foldVCardLine).joined(separator: "\r\n").utf8)
    }

    private static func foldVCardLine(_ line: String) -> String {
        var result = ""
        var octets = 0
        for scalar in line.unicodeScalars {
            let length = scalar.utf8.count
            if octets + length > 75 {
                result += "\r\n "
                octets = 1
            }
            result.unicodeScalars.append(scalar)
            octets += length
        }
        return result
    }

    /// Escape vCard 3.0 TEXT values before assembling physical property lines.
    /// Foundation replacement preserves Unicode, including CRLF grapheme clusters.
    static func vCardText(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\r\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\n")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,")
    }

    func projectName(_ id: UUID) -> String {
        projectStore.projectsByID[id]?.name ?? AppLocalization.string("未知项目")
    }

    func projectNames(for ids: [UUID]) -> [String] {
        ids.compactMap { id in
            projectStore.projectsByID[id]?.name
        }
    }

    func normalizedPhone(_ raw: String) -> String {
        raw.filter { $0.isASCII && $0.isNumber }
    }

    func contactSummaries() -> [UUID: (summary: String, linked: [String])] {
        let byID = projectStore.projectsByID
        let groups = Dictionary(grouping: projectContacts) { contact in
            let phone = normalizedPhone(contact.phone)
            if !phone.isEmpty { return "phone:" + phone }
            let name = contact.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            return name.isEmpty ? contact.id.uuidString : "name:" + name
        }
        var result: [UUID: (String, [String])] = [:]
        var totals: [UUID: MoneyValue] = [:]
        var dates: [UUID: Date] = [:]
        for contacts in groups.values {
            let ids = Set(contacts.flatMap(\.allProjectIDs))
            for id in ids where totals[id] == nil {
                guard let project = byID[id] else { continue }
                totals[id] = ProjectFinancialMetrics.unpaidAmount(
                    project: project, records: projectStore.projectFinancialRecords(for: id)
                )
                let start = Formatters.parseDateOrDateTime(project.startDate) ?? .distantPast
                dates[id] = max(projectStore.projectActivitySummary(for: id).latestActivityDate ?? .distantPast, start)
            }
            let ordered = ids.sorted {
                let lhs = dates[$0] ?? .distantPast
                let rhs = dates[$1] ?? .distantPast
                return lhs == rhs ? $0.uuidString < $1.uuidString : lhs > rhs
            }
            let names = ordered.compactMap { byID[$0]?.name }.filter { !$0.isEmpty }
            let preview = names.isEmpty ? AppLocalization.string("暂无项目") : names.prefix(2).joined(separator: "、")
            let unpaid = Self.contactReceivable(contacts, totals: totals, existing: Set(byID.keys))
            var summary = String(format: AppLocalization.string("最近合作：%@"), preview)
            if !unpaid.isValid || unpaid > 0 {
                let amount = unpaid.isValid ? AppPrivacyMask.displayMoney(unpaid) : AppLocalization.string("待核对")
                summary = String(format: AppLocalization.string("最近合作：%@ · 待收 %@"), preview, amount)
            }
            for contact in contacts {
                let linked = ordered.compactMap { $0 == contact.projectId ? nil : byID[$0]?.name }
                result[contact.id] = (summary, linked)
            }
        }
        return result
    }

    static func contactReceivable(_ contacts: [ProjectContact], totals: [UUID: MoneyValue], existing: Set<UUID>? = nil) -> MoneyValue {
        var total = MoneyValue.zero
        for id in Set(contacts.flatMap(\.allProjectIDs)) {
            if let existing, !existing.contains(id) { continue }
            guard let value = totals[id], value.isValid else { return MoneyValue(.nan) }
            total += value
        }
        return total
    }

    func beginSystemContactImport() {
        guard store.canEditBusinessData else { return }
        guard !projects.isEmpty else {
            showImportFeedback(AppLocalization.string("请先创建项目，再导入联系人。"))
            return
        }
        guard targetProjectIdForImport() != nil else {
            showImportFeedback(AppLocalization.string("请先在顶部筛选中选择一个项目，再导入联系人。"))
            return
        }
        showSystemContactPicker = true
    }

    func targetProjectIdForImport() -> UUID? {
        if let selectedProjectId {
            return selectedProjectId
        }
        if projects.count == 1 {
            return projects[0].id
        }
        return nil
    }

    func importSystemContact(_ imported: ImportedSystemContact) {
        showSystemContactPicker = false
        guard store.canEditBusinessData else {
            showImportFeedback(AppLocalization.string("保存失败"))
            return
        }
        guard let projectId = targetProjectIdForImport(), projects.contains(where: { $0.id == projectId }) else {
            showImportFeedback(AppLocalization.string("请先选择项目，再导入联系人。"))
            return
        }

        let resolvedName = imported.fullName.isEmpty
            ? (imported.organizationName.isEmpty ? AppLocalization.string("未命名联系人") : imported.organizationName)
            : imported.fullName

        let normalizedPrimary = normalizedPhone(imported.primaryPhone)
        if !normalizedPrimary.isEmpty,
           let existing = projectContacts.first(where: {
               normalizedPhone($0.phone) == normalizedPrimary && $0.isLinked(to: projectId)
           }) {
            selectedProjectId = projectId
            editingContact = existing
            showImportFeedback(AppLocalization.string("该号码已存在，已定位到现有联系人。"))
            return
        }

        var noteLines: [String] = []
        if imported.phoneNumbers.count > 1 {
            noteLines.append(
                String(
                    format: AppLocalization.string("备用号码：%@"),
                    imported.phoneNumbers.dropFirst().joined(separator: "、")
                )
            )
        }

        let contact = ProjectContact(
            projectId: projectId,
            relatedProjectIds: [],
            name: resolvedName,
            role: .other,
            company: imported.organizationName,
            phone: imported.primaryPhone,
            note: noteLines.joined(separator: "\n")
        )
        store.upsertProjectContact(contact, insertAtTopWhenNew: true)
        store.scheduleSave()
        selectedProjectId = projectId
        AppHaptics.success()
        showImportFeedback(String(format: AppLocalization.string("已导入联系人：%@"), resolvedName))
    }

    func showImportFeedback(_ message: String) {
        importFeedbackMessage = message
        showImportFeedbackAlert = true
    }
}

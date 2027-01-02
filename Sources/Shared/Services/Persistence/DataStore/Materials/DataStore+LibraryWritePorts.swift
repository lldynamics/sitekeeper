import Foundation

@MainActor
extension DataStore {
    func replaceMaterialPriceEntries(_ entries: [MaterialPriceEntry]) {
        materialLibraryStore.setMaterialPriceEntries(entries)
    }

    // Snapshot installation and rollback preserve original attachment bytes.
    func replaceMaterialSheetDrafts(_ drafts: [MaterialSheetDraft]) {
        materialLibraryStore.setMaterialSheetDrafts(drafts)
    }

    func applyMaterialSheetEdit(_ drafts: [MaterialSheetDraft]) -> Bool {
        guard canEditBusinessData, MaterialSheetPhotoBudget.permitsEdit(drafts, replacing: materialSheetDrafts) else {
            return false
        }
        replaceMaterialSheetDrafts(drafts)
        return true
    }

    func replaceSupplierProfiles(_ profiles: [SupplierProfile]) {
        materialLibraryStore.setSupplierProfiles(profiles)
    }

    func replaceUserMaterials(_ materials: [UserMaterial]) {
        materialLibraryStore.setUserMaterials(materials)
    }

    func replaceDeletedUserMaterials(_ materials: [UserMaterial]) {
        materialLibraryStore.setDeletedUserMaterials(materials)
    }

    func replaceTemplates(_ templates: [ProjectTemplate]) {
        materialLibraryStore.setTemplates(templates)
    }

    func replaceConstructionMethods(_ methods: [ConstructionMethod]) {
        materialLibraryStore.setConstructionMethods(methods)
    }
}

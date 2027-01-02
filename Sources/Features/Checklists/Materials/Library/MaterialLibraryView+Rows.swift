import SwiftUI

extension MaterialLibraryView {
    func priceEntry(for item: CommonMaterial) -> MaterialPriceEntry? {
        priceEntryByKey[materialKey(item)]
    }

    func priceEntry(forUser item: UserMaterial) -> MaterialPriceEntry? {
        priceEntryByKey[materialKey(name: item.name, specification: item.specification, unit: item.unit)]
    }

    func presetMaterialRow(_ item: CommonMaterial) -> some View {
        let entry = priceEntry(for: item)
        let hasPrice = entry?.referencePrice.isEmpty == false
        let context = PendingMaterialAppendContext(item, price: entry)
        return materialRowContent(
            name: item.name,
            spec: item.specification,
            unit: item.unit,
            hasPrice: hasPrice,
            price: entry?.referencePrice,
            appendContext: context,
            onEdit: {
                openPriceEditSheet(
                    name: item.name,
                    spec: item.specification,
                    unit: item.unit,
                    category: item.category.rawValue,
                    entry: entry
                )
            },
            onAdd: {
                prepareAppendMaterial(context)
            }
        )
    }

    func userMaterialRow(_ item: UserMaterial) -> some View {
        let entry = priceEntry(forUser: item)
        let hasPrice = entry?.referencePrice.isEmpty == false
        let context = PendingMaterialAppendContext(item, price: entry)
        return materialRowContent(
            name: item.name,
            spec: item.specification,
            unit: item.unit,
            hasPrice: hasPrice,
            price: entry?.referencePrice,
            appendContext: context,
            onEdit: {
                openPriceEditSheet(
                    name: item.name,
                    spec: item.specification,
                    unit: item.unit,
                    category: item.category,
                    entry: entry
                )
            },
            onAdd: {
                prepareAppendMaterial(context)
            }
        )
    }

    func materialRowContent(
        name: String,
        spec: String,
        unit: String,
        hasPrice: Bool,
        price: MoneyValue?,
        appendContext: PendingMaterialAppendContext,
        onEdit: @escaping () -> Void,
        onAdd: @escaping () -> Void
    ) -> some View {
        let isSelected = batchState.selectedMaterialContextsByKey[appendContext.key] != nil
        return MaterialLibraryMaterialRowContent(
            name: name,
            spec: spec,
            unit: unit,
            hasPrice: hasPrice,
            price: price,
            isBatchSelectionMode: batchState.isBatchSelectionMode,
            isSelected: isSelected,
            onEdit: onEdit,
            onAdd: onAdd,
            onToggleSelection: {
                toggleBatchMaterialSelection(appendContext)
            }
        )
    }
}

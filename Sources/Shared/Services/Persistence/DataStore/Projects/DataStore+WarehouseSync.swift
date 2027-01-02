import Foundation

extension DataStore {
    func addWarehouseMaterialIfMissing(_ movement: ProjectWarehouseMovement) {
        let name = movement.materialName.trimmingCharacters(in: .whitespacesAndNewlines)
        let specification = movement.specification.trimmingCharacters(in: .whitespacesAndNewlines)
        let unit = movement.unit.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let key = MaterialIdentity.key(name: name, specification: specification, unit: unit)
        guard !materialPriceEntries.contains(where: {
            MaterialIdentity.key(name: $0.name, specification: $0.specification, unit: $0.unit) == key
        }) else { return }
        appendMaterialPriceEntry(MaterialPriceEntry(name: name, specification: specification, unit: unit))
    }

    /// 根据仓库流水自动更新 MaterialItem.quantity。
    /// 匹配规则：同一项目下（name + specification + unit）一致的材料。
    /// 入库为正，出库为负；对已有材料更新 quantity，不存在则自动创建。
    func syncWarehouseToMaterialQuantity(for projectIDs: Set<UUID>? = nil) {
        var updatedMaterialItems = materialItems
        let targetProjectIDs = projectIDs ?? Set(projectWarehouseMovements.map(\.projectId))
        for pid in targetProjectIDs {
            var materialIndexByIdentity: [String: Int] = [:]
            for index in updatedMaterialItems.indices where updatedMaterialItems[index].projectId == pid {
                materialIndexByIdentity[MaterialIdentity.key(
                    name: updatedMaterialItems[index].name,
                    specification: updatedMaterialItems[index].specification,
                    unit: updatedMaterialItems[index].unit
                )] = index
            }

            let lines = WarehouseStockCalculator.stockLines(for: pid, movements: projectWarehouseMovements)
            for line in lines {
                let identity = MaterialIdentity.key(
                    name: line.materialName,
                    specification: line.specification,
                    unit: line.unit
                )
                if line.quantity == 0 && materialIndexByIdentity[identity] == nil {
                    continue
                }
                if let idx = materialIndexByIdentity[identity] {
                    // 欠库仍在仓库流水中展示，材料清单只记录非负可用量。
                    guard let balance = line.quantity.optionalDecimal else { continue }
                    updatedMaterialItems[idx].quantity = QuantityValue(max(.zero, balance))
                } else if line.quantity.isPositive {
                    let newItem = MaterialItem(
                        name: line.materialName,
                        quantity: line.quantity,
                        unit: line.unit,
                        specification: line.specification,
                        projectId: pid
                    )
                    updatedMaterialItems.append(newItem)
                    materialIndexByIdentity[identity] = updatedMaterialItems.count - 1
                }
            }
        }
        replaceMaterialItems(updatedMaterialItems)
    }
}

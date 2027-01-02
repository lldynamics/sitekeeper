import Foundation

/// Historical provenance survives deletion of the originating business record.
struct BusinessRecordOrigin: Codable, Equatable, Sendable {
    var materialItemID: UUID?
    var warehouseMovementID: UUID?
    var unitPrice: MoneyValue?
    var laborRecordIDs: [UUID]?

    init(
        materialItemID: UUID? = nil,
        warehouseMovementID: UUID? = nil,
        unitPrice: MoneyValue? = nil,
        laborRecordIDs: [UUID]? = nil
    ) {
        self.materialItemID = materialItemID
        self.warehouseMovementID = warehouseMovementID
        self.unitPrice = unitPrice
        self.laborRecordIDs = laborRecordIDs
    }
}

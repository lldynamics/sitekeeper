import Foundation

struct PDFNormalizedPoint: Codable, Equatable, Hashable, Sendable {
    var x: Double
    var y: Double

    init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }

    var clamped: PDFNormalizedPoint {
        PDFNormalizedPoint(
            x: min(max(x, 0), 1),
            y: min(max(y, 0), 1)
        )
    }
}

struct PDFBlueprintPageScale: Codable, Equatable, Sendable {
    var pageIndex: Int
    var pointA: PDFNormalizedPoint
    var pointB: PDFNormalizedPoint
    var realWorldMeters: Double
    var pageWidthPoints: Double
    var pageHeightPoints: Double

    var referencePointsDistance: Double {
        let dx = (pointB.x - pointA.x) * pageWidthPoints
        let dy = (pointB.y - pointA.y) * pageHeightPoints
        return hypot(dx, dy)
    }

    var metersPerPoint: Double? {
        guard realWorldMeters.isFinite, realWorldMeters > 0,
              pageWidthPoints.isFinite, pageWidthPoints > 0,
              pageHeightPoints.isFinite, pageHeightPoints > 0 else { return nil }
        let dist = referencePointsDistance
        guard dist.isFinite, dist > 0.0001 else { return nil }
        let ratio = realWorldMeters / dist
        return ratio.isFinite && ratio > 0 ? ratio : nil
    }

    func polylineLengthMeters(_ points: [PDFNormalizedPoint]) -> Double? {
        guard points.count >= 2, let mpp = metersPerPoint else { return nil }
        var totalPoints = 0.0
        for index in 1..<points.count {
            let dx = (points[index].x - points[index - 1].x) * pageWidthPoints
            let dy = (points[index].y - points[index - 1].y) * pageHeightPoints
            totalPoints += hypot(dx, dy)
        }
        return totalPoints * mpp
    }

    func polygonAreaSquareMeters(_ points: [PDFNormalizedPoint]) -> Double? {
        guard points.count >= 3, let mpp = metersPerPoint else { return nil }
        var sum = 0.0
        for index in points.indices {
            let current = points[index]
            let next = points[(index + 1) % points.count]
            let x1 = current.x * pageWidthPoints
            let y1 = current.y * pageHeightPoints
            let x2 = next.x * pageWidthPoints
            let y2 = next.y * pageHeightPoints
            sum += (x1 * y2) - (x2 * y1)
        }
        let areaPoints = abs(sum) * 0.5
        return areaPoints * mpp * mpp
    }

    static func formattedMeters(_ meters: Double) -> String {
        String(format: "%.2f m", meters)
    }

    static func formattedSquareMeters(_ squareMeters: Double) -> String {
        String(format: "%.2f m²", squareMeters)
    }
}

struct PDFBlueprintMeasurement: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, CaseIterable, Codable, Sendable {
        case distance
        case area
    }

    var id: UUID
    var pageIndex: Int
    var kind: Kind
    var points: [PDFNormalizedPoint]
    var label: String
    var createdAt: BusinessDateValue

    init(
        id: UUID = UUID(),
        pageIndex: Int,
        kind: Kind,
        points: [PDFNormalizedPoint],
        label: String = "",
        createdAt: BusinessDateValue = .now()
    ) {
        self.id = id
        self.pageIndex = pageIndex
        self.kind = kind
        self.points = points
        self.label = label
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, pageIndex, kind, points, label, createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        pageIndex = try container.decodeIfPresent(Int.self, forKey: .pageIndex) ?? 0
        kind = try container.decodeStringEnum(Kind.self, forKey: .kind, default: .distance)
        points = try container.decodeIfPresent([PDFNormalizedPoint].self, forKey: .points) ?? []
        label = try container.decodeIfPresent(String.self, forKey: .label) ?? ""
        createdAt = try container.decodeIfPresent(BusinessDateValue.self, forKey: .createdAt) ?? .empty
    }

    func formattedValue(using scale: PDFBlueprintPageScale?) -> String? {
        guard let scale else { return nil }
        switch kind {
        case .distance:
            return scale.polylineLengthMeters(points).map(PDFBlueprintPageScale.formattedMeters)
        case .area:
            return scale.polygonAreaSquareMeters(points).map(PDFBlueprintPageScale.formattedSquareMeters)
        }
    }
}

struct PDFBlueprintStroke: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var pageIndex: Int
    var colorHex: String
    var lineWidthRatio: Double
    var points: [PDFNormalizedPoint]
    var note: String
    var createdAt: BusinessDateValue

    init(
        id: UUID = UUID(),
        pageIndex: Int,
        colorHex: String = "#E53935",
        lineWidthRatio: Double = 0.004,
        points: [PDFNormalizedPoint],
        note: String = "",
        createdAt: BusinessDateValue = .now()
    ) {
        self.id = id
        self.pageIndex = pageIndex
        self.colorHex = colorHex
        self.lineWidthRatio = lineWidthRatio
        self.points = points
        self.note = note
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, pageIndex, colorHex, lineWidthRatio, points, note, createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        pageIndex = try container.decodeIfPresent(Int.self, forKey: .pageIndex) ?? 0
        colorHex = try container.decodeIfPresent(String.self, forKey: .colorHex) ?? "#E53935"
        lineWidthRatio = try container.decodeIfPresent(Double.self, forKey: .lineWidthRatio) ?? 0.004
        points = try container.decodeIfPresent([PDFNormalizedPoint].self, forKey: .points) ?? []
        note = try container.decodeIfPresent(String.self, forKey: .note) ?? ""
        createdAt = try container.decodeIfPresent(BusinessDateValue.self, forKey: .createdAt) ?? .empty
    }
}

struct PDFBlueprintIssuePin: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var pageIndex: Int
    var point: PDFNormalizedPoint
    var todoID: UUID
    var title: String
    var createdAt: BusinessDateValue

    init(
        id: UUID = UUID(),
        pageIndex: Int,
        point: PDFNormalizedPoint,
        todoID: UUID,
        title: String = "",
        createdAt: BusinessDateValue = .now()
    ) {
        self.id = id
        self.pageIndex = pageIndex
        self.point = point
        self.todoID = todoID
        self.title = title
        self.createdAt = createdAt
    }

    enum CodingKeys: String, CodingKey {
        case id, pageIndex, point, todoID, title, createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        pageIndex = try container.decodeIfPresent(Int.self, forKey: .pageIndex) ?? 0
        point = try container.decode(PDFNormalizedPoint.self, forKey: .point)
        todoID = try container.decode(UUID.self, forKey: .todoID)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
        createdAt = try container.decodeIfPresent(BusinessDateValue.self, forKey: .createdAt) ?? .empty
    }
}

struct PDFBlueprintWorkspace: Codable, Equatable, Sendable {
    var pageScales: [PDFBlueprintPageScale]
    var measurements: [PDFBlueprintMeasurement]
    var strokes: [PDFBlueprintStroke]
    var issuePins: [PDFBlueprintIssuePin]

    init(
        pageScales: [PDFBlueprintPageScale] = [],
        measurements: [PDFBlueprintMeasurement] = [],
        strokes: [PDFBlueprintStroke] = [],
        issuePins: [PDFBlueprintIssuePin] = []
    ) {
        self.pageScales = pageScales
        self.measurements = measurements
        self.strokes = strokes
        self.issuePins = issuePins
    }

    enum CodingKeys: String, CodingKey {
        case pageScales, measurements, strokes, issuePins
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        pageScales = try container.decodeIfPresent([PDFBlueprintPageScale].self, forKey: .pageScales) ?? []
        measurements = try container.decodeIfPresent([PDFBlueprintMeasurement].self, forKey: .measurements) ?? []
        strokes = try container.decodeIfPresent([PDFBlueprintStroke].self, forKey: .strokes) ?? []
        issuePins = try container.decodeIfPresent([PDFBlueprintIssuePin].self, forKey: .issuePins) ?? []
    }

    var isEmpty: Bool {
        pageScales.isEmpty && measurements.isEmpty && strokes.isEmpty && issuePins.isEmpty
    }

    func scale(forPage pageIndex: Int) -> PDFBlueprintPageScale? {
        pageScales.first { $0.pageIndex == pageIndex }
    }

    mutating func setScale(_ scale: PDFBlueprintPageScale) {
        pageScales.removeAll { $0.pageIndex == scale.pageIndex }
        pageScales.append(scale)
    }

    func normalizedForStorage() -> PDFBlueprintWorkspace? {
        isEmpty ? nil : self
    }

    func pruned(validTodoIDs: Set<UUID>) -> PDFBlueprintWorkspace? {
        var copy = self
        copy.issuePins = copy.issuePins.filter { validTodoIDs.contains($0.todoID) }
        return copy.normalizedForStorage()
    }
}

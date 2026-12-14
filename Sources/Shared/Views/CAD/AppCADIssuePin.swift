import Foundation
import simd

struct CADIssuePin: Identifiable, Equatable, Sendable {
    let id: UUID
    let title: String
    let layoutName: String
    let worldX: Double
    let worldY: Double
    let layerName: String
    let isDone: Bool

    var worldPoint: SIMD2<Double> {
        SIMD2<Double>(worldX, worldY)
    }
}

struct CADPickedLocation: Equatable, Sendable {
    let layoutName: String
    let worldX: Double
    let worldY: Double
    let layerName: String?

    var formattedLocationText: String {
        CADIssuePinCodec.formatLocation(layoutName: layoutName, worldX: worldX, worldY: worldY)
    }

    var formattedLayerOrPageText: String {
        CADIssuePinCodec.formatLayerOrPage(layoutName: layoutName, layerName: layerName)
    }
}

enum CADIssuePinCodec {
    static func formatLocation(layoutName: String, worldX: Double, worldY: Double) -> String {
        let prefix = layoutName.trimmingCharacters(in: .whitespacesAndNewlines)
        let coordText = String(format: "(%.1f, %.1f)", worldX, worldY)
        return prefix.isEmpty ? coordText : "\(prefix) \(coordText)"
    }

    static func formatLayerOrPage(layoutName: String, layerName: String?) -> String {
        let layout = layoutName.trimmingCharacters(in: .whitespacesAndNewlines)
        let layer = (layerName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !layout.isEmpty && !layer.isEmpty {
            return "\(layout) · \(layer)"
        }
        if !layer.isEmpty {
            return "图层 · \(layer)"
        }
        return layout
    }

    static func parse(
        location: String,
        layerOrPage: String
    ) -> (layoutName: String?, worldPoint: SIMD2<Double>)? {
        let trimmed = location.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"\(\s*(?:X\s*:\s*)?([+-]?(?:\d+(?:\.\d+)?|\.\d+))\s*,\s*(?:Y\s*:\s*)?([+-]?(?:\d+(?:\.\d+)?|\.\d+))\s*\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              match.numberOfRanges >= 3,
              let rx = Range(match.range(at: 1), in: trimmed),
              let ry = Range(match.range(at: 2), in: trimmed),
              let matchRange = Range(match.range, in: trimmed),
              let x = Double(trimmed[rx]),
              let y = Double(trimmed[ry]),
              x.isFinite,
              y.isFinite
        else {
            return nil
        }

        let locationPrefix = String(trimmed[..<matchRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        let layerComponents = layerOrPage
            .components(separatedBy: "·")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        let layoutFromLayerOrPage: String
        if let first = layerComponents.first, first != "图层", layerComponents.count >= 2 || first == "Model" {
            layoutFromLayerOrPage = first
        } else {
            layoutFromLayerOrPage = ""
        }
        let resolvedLayout = !locationPrefix.isEmpty
            ? locationPrefix
            : (layoutFromLayerOrPage.isEmpty ? nil : layoutFromLayerOrPage)

        return (resolvedLayout, SIMD2<Double>(x, y))
    }

    static func makePins(from todos: [SiteTodo]) -> [CADIssuePin] {
        todos.compactMap { todo in
            guard let parsed = parse(
                location: todo.drawingIssueLocation,
                layerOrPage: todo.drawingIssueLayerOrPage
            ) else {
                return nil
            }
            let layerName = todo.drawingIssueLayerOrPage
                .components(separatedBy: "·")
                .dropFirst()
                .first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return CADIssuePin(
                id: todo.id,
                title: todo.title,
                layoutName: parsed.layoutName ?? "Model",
                worldX: parsed.worldPoint.x,
                worldY: parsed.worldPoint.y,
                layerName: layerName,
                isDone: todo.isDone
            )
        }
    }
}

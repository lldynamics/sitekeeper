import Foundation
import Testing
import SitekeeperCalc

struct EngineeringCalculationsContractVectorTests {
    private static func loadVectors() throws -> [String: Any] {
        var dir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        while dir.path != "/" {
            let candidate = dir.appendingPathComponent("contracts/calculators/engineering-calculations-vectors.json")
            if FileManager.default.fileExists(atPath: candidate.path) {
                let data = try Data(contentsOf: candidate)
                return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
            }
            dir.deleteLastPathComponent()
        }
        Issue.record("Unable to locate contracts/calculators/engineering-calculations-vectors.json")
        throw CocoaError(.fileNoSuchFile)
    }

    static func contractDouble(_ raw: Any?) throws -> Double {
        if let num = raw as? NSNumber { return num.doubleValue }
        if let str = raw as? String {
            switch str {
            case "NaN": return .nan
            case "Infinity": return .infinity
            case "-Infinity": return -.infinity
            default:
                if let parsed = Double(str) { return parsed }
            }
        }
        throw CocoaError(.coderValueNotFound)
    }

    static func expectError(_ actual: CalculationError, matches expected: [String: Any], id: String) throws {
        let kind = try #require(expected["kind"] as? String)
        let field = try #require(expected["field"] as? String)
        switch (kind, actual) {
        case let ("invalidNumber", .invalidNumber(f)):
            #expect(f == field, "\(id)")
        case let ("notFinite", .notFinite(f)):
            #expect(f == field, "\(id)")
        case let ("mustBeNonNegative", .mustBeNonNegative(f)):
            #expect(f == field, "\(id)")
        case let ("mustBeGreaterThanZero", .mustBeGreaterThanZero(f)):
            #expect(f == field, "\(id)")
        case let ("outOfRange", .outOfRange(f, minVal, maxVal)):
            #expect(f == field, "\(id)")
            #expect(abs(minVal - (try contractDouble(expected["min"]))) < 1e-12, "\(id)")
            #expect(abs(maxVal - (try contractDouble(expected["max"]))) < 1e-12, "\(id)")
        case let ("countOutOfRange", .countOutOfRange(f, minVal, maxVal)):
            #expect(f == field, "\(id)")
            #expect(minVal == (expected["min"] as? Int), "\(id)")
            #expect(maxVal == (expected["max"] as? Int), "\(id)")
        default:
            Issue.record("Error mismatch for \(id): expected \(kind) (\(field)), got \(actual)")
        }
    }

    static func expectDoubleResult(
        _ actual: Result<Double, CalculationError>,
        matches expected: [String: Any],
        tol: Double,
        id: String
    ) throws {
        let ok = try #require(expected["ok"] as? Bool)
        if ok {
            let value = try actual.get()
            let target = try contractDouble(expected["value"])
            #expect(abs(value - target) <= tol, "\(id): got \(value), expected \(target)")
        } else {
            guard case .failure(let error) = actual else {
                Issue.record("Expected failure for \(id)")
                return
            }
            let errObj = try #require(expected["error"] as? [String: Any])
            try expectError(error, matches: errObj, id: id)
        }
    }

    @Test func allEngineeringCalculationSuitesMatchContract() throws {
        let root = try Self.loadVectors()
        let eng = try #require(root["engineeringCalculations"] as? [String: Any])

        try verifyConversionsAndAmpacity(eng)
        try verifyCircuitSizing(eng)
        try verifyVoltageDrop(eng)
        try verifyWireAndConduit(eng)
        try verifyConduitAndCableArea(eng)
        try verifyTraySizing(eng)
        try verifyPhaseBalancing(eng)
        try verifyTileEstimate(eng)
    }

    private func verifyConversionsAndAmpacity(_ eng: [String: Any]) throws {
        for vec in try #require(eng["ampacity"] as? [[String: Any]]) {
            let id = try #require(vec["id"] as? String)
            let input = try #require(vec["input"] as? [String: Any])
            let expected = try #require(vec["expected"] as? [String: Any])
            let tol = (try? Self.contractDouble(vec["tolerance"])) ?? 1e-12
            let actual = EngineeringCalculations.ampacity(
                for: try Self.contractDouble(input["section"]),
                isCopper: try #require(input["isCopper"] as? Bool)
            )
            #expect(abs(actual - (try Self.contractDouble(expected["ampacity"]))) <= tol, "\(id)")
        }

        for vec in try #require(eng["circleArea"] as? [[String: Any]]) {
            let id = try #require(vec["id"] as? String)
            let input = try #require(vec["input"] as? [String: Any])
            let expected = try #require(vec["expected"] as? [String: Any])
            let tol = (try? Self.contractDouble(vec["tolerance"])) ?? 1e-12
            let actual = EngineeringCalculations.circleArea(diameter: try Self.contractDouble(input["diameter"]))
            #expect(abs(actual - (try Self.contractDouble(expected["area"]))) <= tol, "\(id)")
        }

        for vec in try #require(eng["unitConvert"] as? [[String: Any]]) {
            let id = try #require(vec["id"] as? String)
            let input = try #require(vec["input"] as? [String: Any])
            let expected = try #require(vec["expected"] as? [String: Any])
            let tol = (try? Self.contractDouble(vec["tolerance"])) ?? 1e-12
            let val = try Self.contractDouble(input["value"])
            let from = try Self.contractDouble(input["fromFactor"])
            let to = try Self.contractDouble(input["toFactor"])
            #expect(abs(EngineeringCalculations.unitConvert(value: val, fromFactor: from, toFactor: to) - (try Self.contractDouble(expected["value"]))) <= tol, "\(id)")
            try Self.expectDoubleResult(
                EngineeringCalculations.unitConvertValidated(value: val, fromFactor: from, toFactor: to),
                matches: try #require(expected["validatedResult"] as? [String: Any]),
                tol: tol,
                id: id
            )
        }
    }

    private func verifyTileEstimate(_ eng: [String: Any]) throws {
        func decimalField(_ dict: [String: Any], _ key: String) throws -> Decimal {
            let text = try #require(dict[key] as? String)
            return try #require(Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")))
        }

        for vec in try #require(eng["tileEstimate"] as? [[String: Any]]) {
            let id = try #require(vec["id"] as? String)
            let input = try #require(vec["input"] as? [String: Any])
            let tol = (try? Self.contractDouble(vec["tolerance"])) ?? 1e-12
            let actual = EngineeringCalculations.tileEstimate(
                roomLengthMeters: try decimalField(input, "roomLengthMeters"),
                roomWidthMeters: try decimalField(input, "roomWidthMeters"),
                tileLengthMillimeters: try decimalField(input, "tileLengthMillimeters"),
                tileWidthMillimeters: try decimalField(input, "tileWidthMillimeters"),
                wastePercent: try decimalField(input, "wastePercent"),
                piecesPerPackage: try #require(input["piecesPerPackage"] as? Int)
            )
            if vec["expected"] is NSNull {
                #expect(actual == nil, "\(id)")
            } else {
                let exp = try #require(vec["expected"] as? [String: Any])
                let result = try #require(actual, "\(id)")
                #expect(abs(result.floorArea - (try Self.contractDouble(exp["floorArea"]))) <= tol, "\(id)")
                #expect(abs(result.adjustedArea - (try Self.contractDouble(exp["adjustedArea"]))) <= tol, "\(id)")
                #expect(abs(result.adhesiveKg - (try Self.contractDouble(exp["adhesiveKg"]))) <= tol, "\(id)")
                #expect(result.pieceCount == (exp["pieceCount"] as? Int), "\(id)")
                #expect(result.packageCount == (exp["packageCount"] as? Int), "\(id)")
            }
        }
    }

    @Test func constructionVectorsMatchContract() throws {
        let root = try Self.loadVectors()
        let eng = try #require(root["engineeringCalculations"] as? [String: Any])
        let earthwork = try #require(eng["earthwork"] as? [[String: Any]])
        let steel = try #require(eng["structuralSteel"] as? [[String: Any]])
        #expect(!earthwork.isEmpty)
        #expect(!steel.isEmpty)

        for vector in earthwork {
            let volume = try EngineeringCalculations.earthworkVolumeValidated(
                bottomLength: Self.contractDouble(vector["length"]),
                bottomWidth: Self.contractDouble(vector["width"]),
                depth: Self.contractDouble(vector["depth"]),
                slopeRatio: Self.contractDouble(vector["slope"]),
                workingMargin: Self.contractDouble(vector["margin"]),
                swellFactor: Self.contractDouble(vector["swell"])
            ).get()
            let natural = try Self.contractDouble(vector["natural"])
            let loose = try Self.contractDouble(vector["loose"])
            #expect(abs(volume.naturalVolumeM3 - natural) <= 1e-9)
            #expect(abs(volume.looseVolumeM3 - loose) <= 1e-9)
        }
        for vector in steel {
            let weight = try EngineeringCalculations.structuralSteelWeightValidated(
                unitWeightKgPerM: Self.contractDouble(vector["unitWeight"]),
                lengthMeters: Self.contractDouble(vector["length"]),
                quantity: Self.contractDouble(vector["quantity"])
            ).get()
            let total = try Self.contractDouble(vector["totalKg"])
            #expect(abs(weight.totalWeightKg - total) <= 1e-9)
            #expect(abs(weight.tonnage - total / 1000) <= 1e-12)
        }
    }

    @Test func allSlopeHeightSuitesMatchContract() throws {
        let root = try Self.loadVectors()
        let slopeRoot = try #require(root["slopeHeightCalculation"] as? [String: Any])
        func lengthUnit(_ symbol: String) throws -> SiteLengthUnit {
            try #require(SiteLengthUnit(rawValue: symbol))
        }
        func slopeUnit(_ symbol: String) throws -> SiteSlopeUnit {
            try #require(SiteSlopeUnit(rawValue: symbol))
        }
        func verify(_ actual: Result<SlopeHeightMetrics, CalculationError>, expected: [String: Any], tol: Double, id: String) throws {
            if try #require(expected["ok"] as? Bool) {
                let m = try actual.get()
                #expect(abs(m.distanceMeters - (try Self.contractDouble(expected["distanceMeters"]))) <= tol, "\(id)")
                #expect(abs(m.heightMeters - (try Self.contractDouble(expected["heightMeters"]))) <= tol, "\(id)")
                #expect(abs(m.gradient - (try Self.contractDouble(expected["gradient"]))) <= tol, "\(id)")
            } else {
                guard case .failure(let err) = actual else {
                    Issue.record("Expected failure for \(id)")
                    return
                }
                try Self.expectError(err, matches: try #require(expected["error"] as? [String: Any]), id: id)
            }
        }

        for vec in try #require(slopeRoot["fromHeight"] as? [[String: Any]]) {
            let id = try #require(vec["id"] as? String)
            let input = try #require(vec["input"] as? [String: Any])
            let expected = try #require(vec["expected"] as? [String: Any])
            let tol = (try? Self.contractDouble(vec["tolerance"])) ?? 1e-12
            let actual = SlopeHeightCalculation.fromHeight(
                horizontalDistance: try Self.contractDouble(input["horizontalDistance"]),
                distanceUnit: try lengthUnit(try #require(input["distanceUnit"] as? String)),
                height: try Self.contractDouble(input["height"]),
                heightUnit: try lengthUnit(try #require(input["heightUnit"] as? String))
            )
            try verify(actual, expected: expected, tol: tol, id: id)
        }

        for vec in try #require(slopeRoot["fromSlope"] as? [[String: Any]]) {
            let id = try #require(vec["id"] as? String)
            let input = try #require(vec["input"] as? [String: Any])
            let expected = try #require(vec["expected"] as? [String: Any])
            let tol = (try? Self.contractDouble(vec["tolerance"])) ?? 1e-12
            let actual = SlopeHeightCalculation.fromSlope(
                horizontalDistance: try Self.contractDouble(input["horizontalDistance"]),
                distanceUnit: try lengthUnit(try #require(input["distanceUnit"] as? String)),
                slope: try Self.contractDouble(input["slope"]),
                slopeUnit: try slopeUnit(try #require(input["slopeUnit"] as? String))
            )
            try verify(actual, expected: expected, tol: tol, id: id)
        }
    }
}

import Foundation
import Testing
import SitekeeperCalc

extension EngineeringCalculationsContractVectorTests {
    func verifyCircuitSizing(_ eng: [String: Any]) throws {
        for vec in try #require(eng["circuitCurrent"] as? [[String: Any]]) {
            let id = try #require(vec["id"] as? String)
            let input = try #require(vec["input"] as? [String: Any])
            let expected = try #require(vec["expected"] as? [String: Any])
            let tol = (try? Self.contractDouble(vec["tolerance"])) ?? 1e-12
            let p = try Self.contractDouble(input["powerKW"])
            let v = try Self.contractDouble(input["voltage"])
            let pf = try Self.contractDouble(input["powerFactor"])
            let three = try #require(input["isThreePhase"] as? Bool)
            #expect(abs(EngineeringCalculations.circuitCurrent(powerKW: p, voltage: v, powerFactor: pf, isThreePhase: three) - (try Self.contractDouble(expected["value"]))) <= tol, "\(id)")
            try Self.expectDoubleResult(
                EngineeringCalculations.circuitCurrentValidated(powerKW: p, voltage: v, powerFactor: pf, isThreePhase: three),
                matches: try #require(expected["validatedResult"] as? [String: Any]),
                tol: tol,
                id: id
            )
        }

        for vec in try #require(eng["recommendedBreaker"] as? [[String: Any]]) {
            let id = try #require(vec["id"] as? String)
            let input = try #require(vec["input"] as? [String: Any])
            let expected = try #require(vec["expected"] as? [String: Any])
            let actual = EngineeringCalculations.recommendedBreaker(
                current: try Self.contractDouble(input["current"]),
                safetyFactor: try Self.contractDouble(input["safetyFactor"])
            )
            #expect(actual == (expected["breakerAmps"] as? Int), "\(id)")
        }

        for vec in try #require(eng["recommendedWireSectionByAmpacity"] as? [[String: Any]]) {
            let id = try #require(vec["id"] as? String)
            let input = try #require(vec["input"] as? [String: Any])
            let expected = try #require(vec["expected"] as? [String: Any])
            let actual = EngineeringCalculations.recommendedWireSectionByAmpacity(
                current: try Self.contractDouble(input["current"]),
                isCopper: try #require(input["isCopper"] as? Bool),
                safetyFactor: try Self.contractDouble(input["safetyFactor"])
            )
            if expected["section"] is NSNull {
                #expect(actual == nil, "\(id)")
            } else {
                let target = try Self.contractDouble(expected["section"])
                #expect(abs((actual ?? .nan) - target) <= 1e-12, "\(id)")
            }
        }
    }

    func verifyVoltageDrop(_ eng: [String: Any]) throws {
        for vec in try #require(eng["voltageDrop"] as? [[String: Any]]) {
            let id = try #require(vec["id"] as? String)
            let input = try #require(vec["input"] as? [String: Any])
            let expected = try #require(vec["expected"] as? [String: Any])
            let tol = (try? Self.contractDouble(vec["tolerance"])) ?? 1e-12
            let current = try Self.contractDouble(input["current"])
            let length = try Self.contractDouble(input["length"])
            let section = try Self.contractDouble(input["section"])
            let voltage = try Self.contractDouble(input["voltage"])
            let isLoop = try #require(input["isLoopLength"] as? Bool)
            let resistivity = try Self.contractDouble(input["resistivity"])
            let three = try #require(input["isThreePhase"] as? Bool)
            let metrics = EngineeringCalculations.voltageDrop(
                current: current, length: length, section: section, voltage: voltage,
                isLoopLength: isLoop, resistivity: resistivity, isThreePhase: three
            )
            #expect(abs(metrics.resistance - (try Self.contractDouble(expected["resistance"]))) <= tol, "\(id)")
            #expect(abs(metrics.dropV - (try Self.contractDouble(expected["dropV"]))) <= tol, "\(id)")
            #expect(abs(metrics.dropPercent - (try Self.contractDouble(expected["dropPercent"]))) <= tol, "\(id)")
            let valExp = try #require(expected["validatedResult"] as? [String: Any])
            let valAct = EngineeringCalculations.voltageDropValidated(
                current: current, length: length, section: section, voltage: voltage,
                isLoopLength: isLoop, resistivity: resistivity, isThreePhase: three
            )
            if try #require(valExp["ok"] as? Bool) {
                let v = try valAct.get()
                #expect(abs(v.resistance - (try Self.contractDouble(valExp["resistance"]))) <= tol, "\(id)")
                #expect(abs(v.dropV - (try Self.contractDouble(valExp["dropV"]))) <= tol, "\(id)")
                #expect(abs(v.dropPercent - (try Self.contractDouble(valExp["dropPercent"]))) <= tol, "\(id)")
            } else {
                guard case .failure(let err) = valAct else {
                    Issue.record("Expected failure for \(id)")
                    continue
                }
                try Self.expectError(err, matches: try #require(valExp["error"] as? [String: Any]), id: id)
            }
        }
    }

    func verifyWireAndConduit(_ eng: [String: Any]) throws {
        for vec in try #require(eng["recommendedWireSection"] as? [[String: Any]]) {
            let id = try #require(vec["id"] as? String)
            let input = try #require(vec["input"] as? [String: Any])
            let expected = try #require(vec["expected"] as? [String: Any])
            let actual = EngineeringCalculations.recommendedWireSection(
                current: try Self.contractDouble(input["current"]),
                length: try Self.contractDouble(input["length"]),
                voltage: try Self.contractDouble(input["voltage"]),
                isLoopLength: try #require(input["isLoopLength"] as? Bool),
                isCopper: try #require(input["isCopper"] as? Bool),
                maxDropPercent: try Self.contractDouble(input["maxDropPercent"]),
                isThreePhase: try #require(input["isThreePhase"] as? Bool)
            )
            if expected["section"] is NSNull {
                #expect(actual == nil, "\(id)")
            } else {
                #expect(abs((actual ?? .nan) - (try Self.contractDouble(expected["section"]))) <= 1e-12, "\(id)")
            }
        }

        for vec in try #require(eng["conduitFillRate"] as? [[String: Any]]) {
            let id = try #require(vec["id"] as? String)
            let input = try #require(vec["input"] as? [String: Any])
            let expected = try #require(vec["expected"] as? [String: Any])
            let tol = (try? Self.contractDouble(vec["tolerance"])) ?? 1e-12
            let d = try Self.contractDouble(input["conduitInnerDiameter"])
            let w = try Self.contractDouble(input["wireDiameter"])
            let c = try #require(input["wireCount"] as? Int)
            #expect(abs(EngineeringCalculations.conduitFillRate(conduitInnerDiameter: d, wireDiameter: w, wireCount: c) - (try Self.contractDouble(expected["fillRate"]))) <= tol, "\(id)")
            try Self.expectDoubleResult(
                EngineeringCalculations.conduitFillRateValidated(conduitInnerDiameter: d, wireDiameter: w, wireCount: c),
                matches: try #require(expected["validatedResult"] as? [String: Any]),
                tol: tol,
                id: id
            )
        }
    }

    func verifyConduitAndCableArea(_ eng: [String: Any]) throws {
        for vec in try #require(eng["recommendedConduitDiameter"] as? [[String: Any]]) {
            let id = try #require(vec["id"] as? String)
            let input = try #require(vec["input"] as? [String: Any])
            let expected = try #require(vec["expected"] as? [String: Any])
            let actual = EngineeringCalculations.recommendedConduitDiameter(
                wireDiameter: try Self.contractDouble(input["wireDiameter"]),
                wireCount: try #require(input["wireCount"] as? Int),
                maxFill: try Self.contractDouble(input["maxFill"])
            )
            if expected["diameter"] is NSNull {
                #expect(actual == nil, "\(id)")
            } else {
                #expect(abs((actual ?? .nan) - (try Self.contractDouble(expected["diameter"]))) <= 1e-12, "\(id)")
            }
        }

        for vec in try #require(eng["cableArea"] as? [[String: Any]]) {
            let id = try #require(vec["id"] as? String)
            let input = try #require(vec["input"] as? [String: Any])
            let expected = try #require(vec["expected"] as? [String: Any])
            let tol = (try? Self.contractDouble(vec["tolerance"])) ?? 1e-12
            let d = try Self.contractDouble(input["diameter"])
            let c = try #require(input["count"] as? Int)
            #expect(abs(EngineeringCalculations.cableArea(diameter: d, count: c) - (try Self.contractDouble(expected["area"]))) <= tol, "\(id)")
            try Self.expectDoubleResult(
                EngineeringCalculations.cableAreaValidated(diameter: d, count: c),
                matches: try #require(expected["validatedResult"] as? [String: Any]),
                tol: tol,
                id: id
            )
        }
    }

    func verifyTraySizing(_ eng: [String: Any]) throws {
        for vec in try #require(eng["trayFillRate"] as? [[String: Any]]) {
            let id = try #require(vec["id"] as? String)
            let input = try #require(vec["input"] as? [String: Any])
            let expected = try #require(vec["expected"] as? [String: Any])
            let tol = (try? Self.contractDouble(vec["tolerance"])) ?? 1e-12
            try Self.expectDoubleResult(
                EngineeringCalculations.trayFillRateValidated(
                    width: try Self.contractDouble(input["width"]),
                    height: try Self.contractDouble(input["height"]),
                    cableArea: try Self.contractDouble(input["cableArea"])
                ),
                matches: try #require(expected["validatedResult"] as? [String: Any]),
                tol: tol,
                id: id
            )
        }

        for vec in try #require(eng["recommendedTraySize"] as? [[String: Any]]) {
            let id = try #require(vec["id"] as? String)
            let input = try #require(vec["input"] as? [String: Any])
            let expected = try #require(vec["expected"] as? [String: Any])
            let actual = EngineeringCalculations.recommendedTraySize(
                cableArea: try Self.contractDouble(input["cableArea"]),
                maxFill: try Self.contractDouble(input["maxFill"])
            )
            if expected["size"] is NSNull {
                #expect(actual == nil, "\(id)")
            } else {
                let sz = try #require(expected["size"] as? [String: Any])
                #expect(abs((actual?.width ?? .nan) - (try Self.contractDouble(sz["width"]))) <= 1e-12, "\(id)")
                #expect(abs((actual?.height ?? .nan) - (try Self.contractDouble(sz["height"]))) <= 1e-12, "\(id)")
            }
        }
    }

    func verifyPhaseBalancing(_ eng: [String: Any]) throws {
        for vec in try #require(eng["threePhaseBalancing"] as? [[String: Any]]) {
            let id = try #require(vec["id"] as? String)
            let input = try #require(vec["input"] as? [String: Any])
            let expected = try #require(vec["expected"] as? [String: Any])
            let tol = (try? Self.contractDouble(vec["tolerance"])) ?? 1e-12
            let rawCurrents = try #require(input["currents"] as? [Any])
            let currents = try rawCurrents.map { try Self.contractDouble($0) }
            let assignments = EngineeringCalculations.assignThreePhases(currents: currents)
            let totals = EngineeringCalculations.phaseTotals(currents: currents, assignments: assignments)
            let imbalance = EngineeringCalculations.threePhaseImbalancePercent(phaseTotals: totals)
            #expect(assignments == (expected["assignments"] as? [Int]), "\(id)")
            let expTotals = try #require(expected["phaseTotals"] as? [Any]).map { try Self.contractDouble($0) }
            #expect(totals.count == expTotals.count, "\(id)")
            for (lhs, rhs) in zip(totals, expTotals) {
                #expect(abs(lhs - rhs) <= tol, "\(id)")
            }
            #expect(abs(imbalance - (try Self.contractDouble(expected["imbalancePercent"]))) <= tol, "\(id)")
        }
    }
}

import Foundation
import Testing
import SitekeeperCalc

@MainActor
struct UnitConverterTests {
    @Test func extremeValidFactorsCannotProduceAnInfiniteSuccess() {
        let result = EngineeringCalculations.unitConvertValidated(value: 1, fromFactor: 1, toFactor: .leastNonzeroMagnitude)
        #expect(result == .failure(.notFinite(field: "换算数值")))
    }

    @Test func yardAndMetreUseTheInternationalYard() {
        let metres = EngineeringCalculations.unitConvert(value: 1, fromFactor: 0.9144, toFactor: 1)
        #expect(abs(metres - 0.9144) < 0.000001)
        #expect(abs(EngineeringCalculations.unitConvert(value: metres, fromFactor: 1, toFactor: 0.9144) - 1) < 0.000001)
    }

    // 长度：1 米 = 3.28084 英尺
    @Test func meterToFeet() {
        let result = EngineeringCalculations.unitConvert(value: 1, fromFactor: 1, toFactor: 0.3048)
        #expect(abs(result - 3.28084) < 0.001)
    }

    // 长度：1 英尺 = 0.3048 米
    @Test func feetToMeter() {
        let result = EngineeringCalculations.unitConvert(value: 1, fromFactor: 0.3048, toFactor: 1)
        #expect(abs(result - 0.3048) < 0.001)
    }

    // 面积：1 亩 ≈ 666.667 平方米
    @Test func muToSquareMeter() {
        let result = EngineeringCalculations.unitConvert(value: 1, fromFactor: 666.667, toFactor: 1)
        #expect(abs(result - 666.667) < 0.01)
    }

    // 重量：1 吨 = 1000 千克
    @Test func tonToKg() {
        let result = EngineeringCalculations.unitConvert(value: 1, fromFactor: 1000, toFactor: 1)
        #expect(abs(result - 1000) < 0.001)
    }

    // 零值边界
    @Test func zeroValue() {
        let result = EngineeringCalculations.unitConvert(value: 0, fromFactor: 1, toFactor: 0.3048)
        #expect(result == 0)
    }

    @Test func tileEstimateAvoidsBinaryFloatingPointOverRounding() throws {
        let exact1 = try #require(EngineeringCalculations.tileEstimate(
            roomLengthMeters: Decimal(string: "0.6")!,
            roomWidthMeters: Decimal(string: "1.8")!,
            tileLengthMillimeters: Decimal(600),
            tileWidthMillimeters: Decimal(600),
            wastePercent: Decimal(0),
            piecesPerPackage: 4
        ))
        #expect(exact1.pieceCount == 3)
        #expect(exact1.packageCount == 1)

        let exact2 = try #require(EngineeringCalculations.tileEstimate(
            roomLengthMeters: Decimal(string: "1.2")!,
            roomWidthMeters: Decimal(5),
            tileLengthMillimeters: Decimal(300),
            tileWidthMillimeters: Decimal(300),
            wastePercent: Decimal(5),
            piecesPerPackage: 10
        ))
        #expect(exact2.pieceCount == 70)
        #expect(exact2.packageCount == 7)

        let ceilingCase = try #require(EngineeringCalculations.tileEstimate(
            roomLengthMeters: Decimal(6),
            roomWidthMeters: Decimal(4),
            tileLengthMillimeters: Decimal(600),
            tileWidthMillimeters: Decimal(600),
            wastePercent: Decimal(8),
            piecesPerPackage: 4
        ))
        #expect(ceilingCase.pieceCount == 72)
        #expect(ceilingCase.packageCount == 18)
    }
}

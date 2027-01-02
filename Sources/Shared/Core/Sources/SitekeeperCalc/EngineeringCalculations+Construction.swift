import Foundation

// MARK: - Tile quantity estimation
extension EngineeringCalculations {
    public struct TileEstimateMetrics: Equatable, Sendable {
        public let floorArea: Double
        public let adjustedArea: Double
        public let adhesiveKg: Double
        public let pieceCount: Int
        public let packageCount: Int
    }

    public static func tileEstimate(
        roomLengthMeters: Decimal,
        roomWidthMeters: Decimal,
        tileLengthMillimeters: Decimal,
        tileWidthMillimeters: Decimal,
        wastePercent: Decimal,
        piecesPerPackage: Int,
        measuredArea: Decimal? = nil
    ) -> TileEstimateMetrics? {
        guard !roomLengthMeters.isNaN,
              !roomWidthMeters.isNaN,
              !tileLengthMillimeters.isNaN,
              !tileWidthMillimeters.isNaN,
              !wastePercent.isNaN,
              roomLengthMeters > 0,
              roomWidthMeters > 0,
              tileLengthMillimeters > 0,
              tileWidthMillimeters > 0,
              wastePercent >= 0,
              piecesPerPackage >= 1 else {
            return nil
        }
        let floorArea = measuredArea ?? (roomLengthMeters * roomWidthMeters)
        guard floorArea > 0 else { return nil }
        let adjustedArea = floorArea * (Decimal(1) + wastePercent / Decimal(100))
        let tileArea = (tileLengthMillimeters / Decimal(1000)) * (tileWidthMillimeters / Decimal(1000))
        guard !floorArea.isNaN, !adjustedArea.isNaN, !tileArea.isNaN, tileArea > 0 else { return nil }
        var rawPieces = adjustedArea / tileArea
        guard !rawPieces.isNaN else { return nil }
        var roundedPieces = Decimal()
        NSDecimalRound(&roundedPieces, &rawPieces, 0, .up)
        guard !roundedPieces.isNaN, roundedPieces >= 0, roundedPieces <= Decimal(Int.max) else { return nil }
        let pieceCount = NSDecimalNumber(decimal: roundedPieces).intValue
        guard pieceCount >= 0 else { return nil }
        let packageCount = (pieceCount / piecesPerPackage) + ((pieceCount % piecesPerPackage) == 0 ? 0 : 1)
        return TileEstimateMetrics(
            floorArea: NSDecimalNumber(decimal: floorArea).doubleValue,
            adjustedArea: NSDecimalNumber(decimal: adjustedArea).doubleValue,
            adhesiveKg: NSDecimalNumber(decimal: adjustedArea * Decimal(5)).doubleValue,
            pieceCount: pieceCount,
            packageCount: packageCount
        )
    }
}

// MARK: - Earthwork prismoid excavation volume
extension EngineeringCalculations {
    public struct EarthworkMetrics: Equatable, Sendable {
        public let effectiveBottomLength: Double
        public let effectiveBottomWidth: Double
        public let topLength: Double
        public let topWidth: Double
        public let bottomArea: Double
        public let topArea: Double
        public let naturalVolumeM3: Double
        public let looseVolumeM3: Double
    }

    /// Computes pit/trench excavation volume using the standard prismoid formula:
    /// `V = h / 6 * (A1 + A2 + 4 * Am)`, including bilateral working margin `c`,
    /// slope coefficient `k` (horizontal:vertical), and loose haulage swell factor `Ks`.
    public static func earthworkVolumeValidated(
        bottomLength: Double,
        bottomWidth: Double,
        depth: Double,
        slopeRatio: Double,
        workingMargin: Double = 0,
        swellFactor: Double = 1.25
    ) -> Result<EarthworkMetrics, CalculationError> {
        CalculationValidator.positive(bottomLength, field: "底长", max: Limits.lengthMax).flatMap { a in
            CalculationValidator.positive(bottomWidth, field: "底宽", max: Limits.lengthMax).flatMap { b in
                CalculationValidator.positive(depth, field: "开挖深度", max: 1_000).flatMap { h in
                    CalculationValidator.within(slopeRatio, field: "放坡系数", min: 0, max: 5).flatMap { k in
                        CalculationValidator.within(workingMargin, field: "工作面宽度", min: 0, max: 50).flatMap { c in
                            CalculationValidator.within(swellFactor, field: "可松性系数", min: 1.0, max: 2.5).flatMap { ks in
                                let l1 = a + 2 * c
                                let w1 = b + 2 * c
                                let l2 = l1 + 2 * k * h
                                let w2 = w1 + 2 * k * h
                                let a1 = l1 * w1
                                let a2 = l2 * w2
                                let am = ((l1 + l2) * 0.5) * ((w1 + w2) * 0.5)
                                let natural = (h / 6.0) * (a1 + a2 + 4.0 * am)
                                let loose = natural * ks
                                guard natural.isFinite, loose.isFinite, a1.isFinite, a2.isFinite else {
                                    return .failure(.notFinite(field: "计算结果"))
                                }
                                return .success(EarthworkMetrics(
                                    effectiveBottomLength: l1,
                                    effectiveBottomWidth: w1,
                                    topLength: l2,
                                    topWidth: w2,
                                    bottomArea: a1,
                                    topArea: a2,
                                    naturalVolumeM3: natural,
                                    looseVolumeM3: loose
                                ))
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Structural steel theoretical weight (GB/T 706, GB/T 11263, GB/T 6728, GB/T 3091)
extension EngineeringCalculations {
    public enum StructuralSteelCategory: String, CaseIterable, Identifiable, Sendable {
        case hBeam
        case iBeam
        case channel
        case equalAngle
        case rectangularTube
        case roundPipe

        public var id: String { rawValue }
    }

    public struct StructuralSteelSpec: Identifiable, Hashable, Sendable {
        public let id: String
        public let label: String
        public let unitWeightKgPerM: Double
    }

    public struct StructuralSteelWeightMetrics: Equatable, Sendable {
        public let unitWeightKgPerM: Double
        public let singlePieceKg: Double
        public let totalWeightKg: Double
        public let tonnage: Double
    }

    private static let hBeamPresets: [StructuralSteelSpec] = [
                    .init(id: "HN150x75", label: "HN 150×75×5×7", unitWeightKgPerM: 14.0),
                    .init(id: "HN200x100", label: "HN 200×100×5.5×8", unitWeightKgPerM: 21.3),
                    .init(id: "HN250x125", label: "HN 250×125×6×9", unitWeightKgPerM: 29.6),
                    .init(id: "HN300x150", label: "HN 300×150×6.5×9", unitWeightKgPerM: 36.7),
                    .init(id: "HN350x175", label: "HN 350×175×7×11", unitWeightKgPerM: 49.6),
                    .init(id: "HN400x200", label: "HN 400×200×8×13", unitWeightKgPerM: 66.0),
                    .init(id: "HM200x150", label: "HM 200×150×6×9", unitWeightKgPerM: 30.6),
                    .init(id: "HM250x175", label: "HM 250×175×7×11", unitWeightKgPerM: 44.1),
                    .init(id: "HM300x200", label: "HM 300×200×8×12", unitWeightKgPerM: 56.8),
                    .init(id: "HW150x150", label: "HW 150×150×7×10", unitWeightKgPerM: 31.5),
                    .init(id: "HW200x200", label: "HW 200×200×8×12", unitWeightKgPerM: 49.9),
                    .init(id: "HW250x250", label: "HW 250×250×9×14", unitWeightKgPerM: 72.4)
                ]

    private static let iBeamPresets: [StructuralSteelSpec] = [
                    .init(id: "I10", label: "10#", unitWeightKgPerM: 11.261),
                    .init(id: "I12", label: "12#", unitWeightKgPerM: 13.987),
                    .init(id: "I14", label: "14#", unitWeightKgPerM: 16.890),
                    .init(id: "I16", label: "16#", unitWeightKgPerM: 20.513),
                    .init(id: "I18", label: "18#", unitWeightKgPerM: 24.143),
                    .init(id: "I20a", label: "20a", unitWeightKgPerM: 27.929),
                    .init(id: "I22a", label: "22a", unitWeightKgPerM: 33.070),
                    .init(id: "I25a", label: "25a", unitWeightKgPerM: 38.105),
                    .init(id: "I28a", label: "28a", unitWeightKgPerM: 43.492),
                    .init(id: "I32a", label: "32a", unitWeightKgPerM: 52.717)
                ]

    private static let channelPresets: [StructuralSteelSpec] = [
                    .init(id: "C6.3", label: "6.3#", unitWeightKgPerM: 6.634),
                    .init(id: "C8", label: "8#", unitWeightKgPerM: 8.045),
                    .init(id: "C10", label: "10#", unitWeightKgPerM: 10.007),
                    .init(id: "C12", label: "12#", unitWeightKgPerM: 12.059),
                    .init(id: "C14a", label: "14a", unitWeightKgPerM: 14.535),
                    .init(id: "C16a", label: "16a", unitWeightKgPerM: 17.240),
                    .init(id: "C18a", label: "18a", unitWeightKgPerM: 20.174),
                    .init(id: "C20a", label: "20a", unitWeightKgPerM: 22.637),
                    .init(id: "C25a", label: "25a", unitWeightKgPerM: 27.410)
                ]

    private static let equalAnglePresets: [StructuralSteelSpec] = [
                    .init(id: "L30x3", label: "L30×3", unitWeightKgPerM: 1.373),
                    .init(id: "L40x4", label: "L40×4", unitWeightKgPerM: 2.422),
                    .init(id: "L50x5", label: "L50×5", unitWeightKgPerM: 3.770),
                    .init(id: "L63x6", label: "L63×6", unitWeightKgPerM: 5.721),
                    .init(id: "L75x6", label: "L75×6", unitWeightKgPerM: 6.905),
                    .init(id: "L75x8", label: "L75×8", unitWeightKgPerM: 9.030),
                    .init(id: "L80x8", label: "L80×8", unitWeightKgPerM: 9.658),
                    .init(id: "L100x8", label: "L100×8", unitWeightKgPerM: 12.276),
                    .init(id: "L100x10", label: "L100×10", unitWeightKgPerM: 15.120)
                ]

    private static let rectangularTubePresets: [StructuralSteelSpec] = [
                    .init(id: "RT40x40x2.5", label: "40×40×2.5", unitWeightKgPerM: rectangularTubeUnitWeightKgPerM(widthMM: 40, heightMM: 40, thicknessMM: 2.5) ?? 2.94),
                    .init(id: "RT50x50x3", label: "50×50×3.0", unitWeightKgPerM: rectangularTubeUnitWeightKgPerM(widthMM: 50, heightMM: 50, thicknessMM: 3.0) ?? 4.43),
                    .init(id: "RT60x60x3", label: "60×60×3.0", unitWeightKgPerM: rectangularTubeUnitWeightKgPerM(widthMM: 60, heightMM: 60, thicknessMM: 3.0) ?? 5.37),
                    .init(id: "RT80x80x4", label: "80×80×4.0", unitWeightKgPerM: rectangularTubeUnitWeightKgPerM(widthMM: 80, heightMM: 80, thicknessMM: 4.0) ?? 9.55),
                    .init(id: "RT100x100x4", label: "100×100×4.0", unitWeightKgPerM: rectangularTubeUnitWeightKgPerM(widthMM: 100, heightMM: 100, thicknessMM: 4.0) ?? 12.06),
                    .init(id: "RT100x50x3", label: "100×50×3.0", unitWeightKgPerM: rectangularTubeUnitWeightKgPerM(widthMM: 100, heightMM: 50, thicknessMM: 3.0) ?? 6.78),
                    .init(id: "RT120x60x4", label: "120×60×4.0", unitWeightKgPerM: rectangularTubeUnitWeightKgPerM(widthMM: 120, heightMM: 60, thicknessMM: 4.0) ?? 10.80)
                ]

    private static let roundPipePresets: [StructuralSteelSpec] = [
                    .init(id: "DN25", label: "DN25 (Ø33.5×3.25)", unitWeightKgPerM: roundPipeUnitWeightKgPerM(outerDiameterMM: 33.5, thicknessMM: 3.25) ?? 2.42),
                    .init(id: "DN32", label: "DN32 (Ø42.3×3.25)", unitWeightKgPerM: roundPipeUnitWeightKgPerM(outerDiameterMM: 42.3, thicknessMM: 3.25) ?? 3.13),
                    .init(id: "DN40", label: "DN40 (Ø48.0×3.5)", unitWeightKgPerM: roundPipeUnitWeightKgPerM(outerDiameterMM: 48.0, thicknessMM: 3.5) ?? 3.84),
                    .init(id: "DN50", label: "DN50 (Ø60.0×3.5)", unitWeightKgPerM: roundPipeUnitWeightKgPerM(outerDiameterMM: 60.0, thicknessMM: 3.5) ?? 4.88),
                    .init(id: "DN80", label: "DN80 (Ø88.5×4.0)", unitWeightKgPerM: roundPipeUnitWeightKgPerM(outerDiameterMM: 88.5, thicknessMM: 4.0) ?? 8.34),
                    .init(id: "DN100", label: "DN100 (Ø114.0×4.0)", unitWeightKgPerM: roundPipeUnitWeightKgPerM(outerDiameterMM: 114.0, thicknessMM: 4.0) ?? 10.85),
                    .init(id: "DN150", label: "DN150 (Ø165.0×4.5)", unitWeightKgPerM: roundPipeUnitWeightKgPerM(outerDiameterMM: 165.0, thicknessMM: 4.5) ?? 17.81),
                    .init(id: "DN200", label: "DN200 (Ø219.0×6.0)", unitWeightKgPerM: roundPipeUnitWeightKgPerM(outerDiameterMM: 219.0, thicknessMM: 6.0) ?? 31.52)
                ]

    public static func structuralSteelPresets(for category: StructuralSteelCategory) -> [StructuralSteelSpec] {
        switch category {
        case .hBeam:
            return hBeamPresets
        case .iBeam:
            return iBeamPresets
        case .channel:
            return channelPresets
        case .equalAngle:
            return equalAnglePresets
        case .rectangularTube:
            return rectangularTubePresets
        case .roundPipe:
            return roundPipePresets
        }
    }

    /// Steel density 7.85 g/cm³ => 0.00785 kg/(m·mm²); exact cross-section minus inner hollow.
    public static func rectangularTubeUnitWeightKgPerM(widthMM: Double, heightMM: Double, thicknessMM: Double) -> Double? {
        guard widthMM.isFinite, heightMM.isFinite, thicknessMM.isFinite,
              widthMM > 0, heightMM > 0, thicknessMM > 0,
              thicknessMM * 2 < min(widthMM, heightMM) else { return nil }
        let areaMM2 = 2.0 * (widthMM + heightMM) * thicknessMM - 4.0 * thicknessMM * thicknessMM
        let weight = 0.00785 * areaMM2
        return weight.isFinite && weight > 0 ? weight : nil
    }

    /// Standard pipe weight formula: `0.0246615 * (D - t) * t` (kg/m, density 7.85 g/cm³).
    public static func roundPipeUnitWeightKgPerM(outerDiameterMM: Double, thicknessMM: Double) -> Double? {
        guard outerDiameterMM.isFinite, thicknessMM.isFinite,
              outerDiameterMM > 0, thicknessMM > 0,
              thicknessMM * 2 < outerDiameterMM else { return nil }
        let weight = 0.0246615 * (outerDiameterMM - thicknessMM) * thicknessMM
        return weight.isFinite && weight > 0 ? weight : nil
    }

    public static func structuralSteelWeightValidated(
        unitWeightKgPerM: Double,
        lengthMeters: Double,
        quantity: Double
    ) -> Result<StructuralSteelWeightMetrics, CalculationError> {
        CalculationValidator.positive(unitWeightKgPerM, field: "理论米重", max: 10_000).flatMap { uw in
            CalculationValidator.positive(lengthMeters, field: "单根长度", max: Limits.lengthMax).flatMap { len in
                CalculationValidator.positive(quantity, field: "根数", max: Double(Limits.countMax)).flatMap { qty in
                    let single = uw * len
                    let total = single * qty
                    let tons = total / 1_000.0
                    guard single.isFinite, total.isFinite, tons.isFinite else {
                        return .failure(.notFinite(field: "计算结果"))
                    }
                    return .success(StructuralSteelWeightMetrics(
                        unitWeightKgPerM: uw,
                        singlePieceKg: single,
                        totalWeightKg: total,
                        tonnage: tons
                    ))
                }
            }
        }
    }
}

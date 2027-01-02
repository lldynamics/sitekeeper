import Foundation
import Testing
import SitekeeperCalc

struct SlopeHeightContractTests {
    @Test func percentPerMilleAndRatioDescribeTheSameSlope() throws {
        let inputs: [(SiteSlopeUnit, Double)] = [(.percent, 2), (.perMille, 20), (.ratio, 50)]
        for (unit, value) in inputs {
            let metrics = try SlopeHeightCalculation.fromSlope(
                horizontalDistance: 12, distanceUnit: .meters, slope: value, slopeUnit: unit
            ).get()
            #expect(metrics == SlopeHeightMetrics(distanceMeters: 12, heightMeters: 0.24, gradient: 0.02))
        }
    }

    @Test func allLengthUnitsProduceTheSamePhysicalResult() throws {
        let distances: [(SiteLengthUnit, Double)] = [(.meters, 12), (.centimeters, 1200), (.millimeters, 12000)]
        let heights: [(SiteLengthUnit, Double)] = [(.meters, 0.24), (.centimeters, 24), (.millimeters, 240)]
        for (distanceUnit, distance) in distances {
            let fromSlope = try SlopeHeightCalculation.fromSlope(
                horizontalDistance: distance, distanceUnit: distanceUnit, slope: 2, slopeUnit: .percent
            ).get()
            #expect(fromSlope == SlopeHeightMetrics(distanceMeters: 12, heightMeters: 0.24, gradient: 0.02))
            for (heightUnit, height) in heights {
                let fromHeight = try SlopeHeightCalculation.fromHeight(
                    horizontalDistance: distance, distanceUnit: distanceUnit, height: height, heightUnit: heightUnit
                ).get()
                #expect(fromHeight == fromSlope)
            }
        }
    }

    @Test func levelGeometryAcceptsZeroHeightAndNonRatioSlope() throws {
        for unit in [SiteSlopeUnit.percent, .perMille] {
            let metrics = try SlopeHeightCalculation.fromSlope(
                horizontalDistance: 1, distanceUnit: .meters, slope: 0, slopeUnit: unit
            ).get()
            #expect(metrics.heightMeters == 0)
            #expect(metrics.gradient == 0)
        }
        let metrics = try SlopeHeightCalculation.fromHeight(
            horizontalDistance: 1, distanceUnit: .meters, height: 0, heightUnit: .millimeters
        ).get()
        #expect(metrics.heightMeters == 0)
        #expect(metrics.gradient == 0)
        #expect(SlopeHeightCalculation.fromSlope(
            horizontalDistance: 1, distanceUnit: .meters, slope: 0, slopeUnit: .ratio
        ) == .failure(.mustBeGreaterThanZero(field: "坡比")))
    }

    @Test func zeroNegativeAndNonFiniteSpansAreRejectedByBothOperations() {
        for value in [0, -1, Double.nan, .infinity, -.infinity] {
            let error: CalculationError = value.isFinite
                ? .mustBeGreaterThanZero(field: "水平距离") : .notFinite(field: "水平距离")
            #expect(SlopeHeightCalculation.fromSlope(
                horizontalDistance: value, distanceUnit: .meters, slope: 1, slopeUnit: .percent
            ) == .failure(error))
            #expect(SlopeHeightCalculation.fromHeight(
                horizontalDistance: value, distanceUnit: .meters, height: 1, heightUnit: .meters
            ) == .failure(error))
        }
    }

    @Test func negativeAndNonFiniteSlopesAreRejectedInEveryUnit() {
        for unit in SiteSlopeUnit.allCases {
            for value in [-1, Double.nan, .infinity, -.infinity] {
                let field = unit == .ratio ? "坡比" : "坡度"
                let error: CalculationError
                if !value.isFinite {
                    error = .notFinite(field: field)
                } else if unit == .ratio {
                    error = .mustBeGreaterThanZero(field: field)
                } else {
                    error = .mustBeNonNegative(field: field)
                }
                #expect(SlopeHeightCalculation.fromSlope(
                    horizontalDistance: 1, distanceUnit: .meters, slope: value, slopeUnit: unit
                ) == .failure(error))
            }
        }
    }

    @Test func negativeAndNonFiniteHeightsAreRejectedInEveryUnit() {
        for unit in SiteLengthUnit.allCases {
            for value in [-1, Double.nan, .infinity, -.infinity] {
                let error: CalculationError = value.isFinite
                    ? .mustBeNonNegative(field: "高差") : .notFinite(field: "高差")
                #expect(SlopeHeightCalculation.fromHeight(
                    horizontalDistance: 1, distanceUnit: .meters, height: value, heightUnit: unit
                ) == .failure(error))
            }
        }
    }

    @Test func overflowAndUnitConversionUnderflowDoNotProduceSuccess() {
        let overflow = CalculationError.notFinite(field: "计算结果")
        #expect(SlopeHeightCalculation.fromSlope(
            horizontalDistance: .greatestFiniteMagnitude, distanceUnit: .meters, slope: 1000, slopeUnit: .percent
        ) == .failure(overflow))
        #expect(SlopeHeightCalculation.fromSlope(
            horizontalDistance: 1, distanceUnit: .meters, slope: .leastNonzeroMagnitude, slopeUnit: .ratio
        ) == .failure(overflow))
        #expect(SlopeHeightCalculation.fromHeight(
            horizontalDistance: 1e-300, distanceUnit: .meters, height: 1e300, heightUnit: .meters
        ) == .failure(overflow))
        #expect(SlopeHeightCalculation.fromHeight(
            horizontalDistance: .leastNonzeroMagnitude, distanceUnit: .millimeters, height: 1, heightUnit: .meters
        ) == .failure(.mustBeGreaterThanZero(field: "水平距离")))
    }

    @Test func validFormBoundaryInputsPreserveTheOriginalViewExpressionsExactly() throws {
        // These are the original View expressions, evaluated over the form's
        // minimum/maximum and unit combinations; the app uses the complete core file.
        for distance in [0.0001, 1, 1_000_000] {
            for distanceUnit in SiteLengthUnit.allCases {
                let distanceMeters = distance * distanceUnit.metersPerUnit
                for slopeUnit in SiteSlopeUnit.allCases {
                    let values = slopeUnit == .ratio ? [0.0001, 0.5, 1, 1_000_000] : [0, 0.0001, 1, 1_000_000]
                    for value in values {
                        let originalGradient: Double
                        switch slopeUnit {
                        case .percent: originalGradient = value / 100
                        case .perMille: originalGradient = value / 1000
                        case .ratio: originalGradient = 1 / value
                        }
                        let metrics = try SlopeHeightCalculation.fromSlope(
                            horizontalDistance: distance, distanceUnit: distanceUnit, slope: value, slopeUnit: slopeUnit
                        ).get()
                        #expect(metrics == SlopeHeightMetrics(
                            distanceMeters: distanceMeters,
                            heightMeters: distanceMeters * originalGradient,
                            gradient: originalGradient
                        ))
                    }
                }
                for heightUnit in SiteLengthUnit.allCases {
                    for height in [0, 0.0001, 1, 1_000_000] {
                        let originalHeightMeters = height * heightUnit.metersPerUnit
                        let metrics = try SlopeHeightCalculation.fromHeight(
                            horizontalDistance: distance, distanceUnit: distanceUnit, height: height, heightUnit: heightUnit
                        ).get()
                        #expect(metrics == SlopeHeightMetrics(
                            distanceMeters: distanceMeters,
                            heightMeters: originalHeightMeters,
                            gradient: originalHeightMeters / distanceMeters
                        ))
                    }
                }
            }
        }
    }

    @Test func convertingHeightToSlopeAndBackPreservesMagnitude() throws {
        for distance in [0.0001, 12, 1_000_000] {
            for height in [0, 0.0001, 0.24, 1_000_000] {
                let fromHeight = try SlopeHeightCalculation.fromHeight(
                    horizontalDistance: distance, distanceUnit: .meters, height: height, heightUnit: .meters
                ).get()
                let fromSlope = try SlopeHeightCalculation.fromSlope(
                    horizontalDistance: distance, distanceUnit: .meters,
                    slope: fromHeight.gradient * 100, slopeUnit: .percent
                ).get()
                #expect(abs(fromSlope.heightMeters - height) <= max(1, height) * 1e-12)
            }
        }
    }
}

struct EarthworkAndSteelContractTests {
    @Test func earthworkPrismoidVolumeMatchesExactGeometryAndRejectsInvalidInputs() throws {
        // Rectangular vertical pit (k = 0, c = 0.5): effective bottom 11 x 7, h = 2 => V = 154 m³
        let vertical = try EngineeringCalculations.earthworkVolumeValidated(
            bottomLength: 10, bottomWidth: 6, depth: 2,
            slopeRatio: 0, workingMargin: 0.5, swellFactor: 1.25
        ).get()
        #expect(abs(vertical.effectiveBottomLength - 11.0) < 1e-9)
        #expect(abs(vertical.effectiveBottomWidth - 7.0) < 1e-9)
        #expect(abs(vertical.naturalVolumeM3 - 154.0) < 1e-9)
        #expect(abs(vertical.looseVolumeM3 - 192.5) < 1e-9)

        // Sloped pit (k = 0.5, c = 0): bottom 10 x 6 (A1=60), top 12 x 8 (A2=96), mid 11 x 7 (Am=77)
        // V = (2/6) * (60 + 96 + 4*77) = (1/3) * 464 = 154.6666666667
        let sloped = try EngineeringCalculations.earthworkVolumeValidated(
            bottomLength: 10, bottomWidth: 6, depth: 2,
            slopeRatio: 0.5, workingMargin: 0, swellFactor: 1.2
        ).get()
        let expected = (2.0 / 6.0) * (60.0 + 96.0 + 4.0 * 77.0)
        #expect(abs(sloped.naturalVolumeM3 - expected) < 1e-9)
        #expect(abs(sloped.looseVolumeM3 - expected * 1.2) < 1e-9)

        if case .success = EngineeringCalculations.earthworkVolumeValidated(
            bottomLength: 0, bottomWidth: 6, depth: 2, slopeRatio: 0.5, workingMargin: 0.3, swellFactor: 1.2
        ) { Issue.record("Zero bottom length must fail") }
        if case .success = EngineeringCalculations.earthworkVolumeValidated(
            bottomLength: 10, bottomWidth: 6, depth: 2, slopeRatio: -0.1, workingMargin: 0.3, swellFactor: 1.2
        ) { Issue.record("Negative slope ratio must fail") }
        if case .success = EngineeringCalculations.earthworkVolumeValidated(
            bottomLength: 10, bottomWidth: 6, depth: 2, slopeRatio: 0.5, workingMargin: 0.3, swellFactor: 0.8
        ) { Issue.record("Swell factor below 1.0 must fail") }
    }

    @Test func structuralSteelPresetsPipeFormulasAndTonnageValidation() throws {
        for category in EngineeringCalculations.StructuralSteelCategory.allCases {
            let presets = EngineeringCalculations.structuralSteelPresets(for: category)
            #expect(!presets.isEmpty)
            #expect(presets.allSatisfy { $0.unitWeightKgPerM > 0 && !$0.label.isEmpty })
        }

        // Rectangular tube 100x50x3: area = 2*(150)*3 - 4*9 = 864 mm² => 864 * 0.00785 = 6.7824 kg/m
        let rectWeight = try #require(EngineeringCalculations.rectangularTubeUnitWeightKgPerM(widthMM: 100, heightMM: 50, thicknessMM: 3))
        #expect(abs(rectWeight - 6.7824) < 1e-6)
        #expect(EngineeringCalculations.rectangularTubeUnitWeightKgPerM(widthMM: 20, heightMM: 20, thicknessMM: 10) == nil)

        // Round pipe DN100 (OD=114, t=4): 0.0246615 * 110 * 4 = 10.85106 kg/m
        let pipeWeight = try #require(EngineeringCalculations.roundPipeUnitWeightKgPerM(outerDiameterMM: 114, thicknessMM: 4))
        #expect(abs(pipeWeight - 10.85106) < 1e-5)
        #expect(EngineeringCalculations.roundPipeUnitWeightKgPerM(outerDiameterMM: 10, thicknessMM: 5) == nil)

        let metrics = try EngineeringCalculations.structuralSteelWeightValidated(
            unitWeightKgPerM: 21.3, lengthMeters: 6.0, quantity: 10
        ).get()
        #expect(abs(metrics.singlePieceKg - 127.8) < 1e-9)
        #expect(abs(metrics.totalWeightKg - 1278.0) < 1e-9)
        #expect(abs(metrics.tonnage - 1.278) < 1e-9)

        if case .success = EngineeringCalculations.structuralSteelWeightValidated(unitWeightKgPerM: 0, lengthMeters: 6, quantity: 1) {
            Issue.record("Zero unit weight must fail")
        }
    }
}

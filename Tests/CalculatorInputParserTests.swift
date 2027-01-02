import Testing
@testable import sitekeeper

struct CalculatorInputParserTests {
    @Test func smallQuantitiesSurviveMaterialDraftConversion() {
        let small = CalculatorFormatting.materialVolume(0.00004)
        #expect(small.quantity == NumericInputSupport.quantity("0.04"))
        #expect(small.unit == "L")
        let regular = CalculatorFormatting.materialVolume(0.0012)
        #expect(regular.quantity == NumericInputSupport.quantity("0.0012"))
        #expect(regular.unit == "m³")
        #expect(CalculatorFormatting.materialQuantity(0.0023).isPositive)
    }

    @Test func integerParsingIsExactAtMachineBounds() {
        #expect(CalculatorInputParser.int(String(Int.max)) == Int.max)
        #expect(CalculatorInputParser.int(String(Int.min)) == Int.min)
        #expect(CalculatorInputParser.int("9223372036854775808") == nil)
        #expect(CalculatorInputParser.int("-9223372036854775809") == nil)
        #expect(CalculatorInputParser.int("9007199254740993") == 9_007_199_254_740_993)
        #expect(CalculatorInputParser.int("9007199254740993.1") == nil)
        #expect(CalculatorInputParser.int("1.00000000000000001") == nil)
        #expect(CalculatorInputParser.int("1,234.00") == 1234)
        #expect(CalculatorInputParser.int(" +42.0 ") == 42)
        #expect(CalculatorInputParser.int("1,5") == nil)
        #expect(CalculatorInputParser.int("12 items") == nil)
    }

    @Test func doubleParsesGroupedInteger() {
        #expect(CalculatorInputParser.double("1,234") == 1234)
    }

    @Test func doubleParsesCommaDecimal() {
        let value = CalculatorInputParser.double("1,5")
        #expect(abs((value ?? 0) - 1.5) < 0.000_001)
    }

    @Test func doubleParsesMixedSeparators() {
        let value = CalculatorInputParser.double("1.234,56")
        #expect(abs((value ?? 0) - 1234.56) < 0.000_001)
    }

    @Test func doubleRejectsNonNumericInput() {
        #expect(CalculatorInputParser.double("abc") == nil)
        #expect(CalculatorInputParser.double("￥1,234") == nil)
    }
}

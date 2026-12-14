package com.chengjinfang.sitekeeper.core.model

import java.math.BigDecimal
import java.time.Instant
import java.time.ZoneId
import kotlinx.serialization.Serializable
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ValuePrimitivesTest {
    @Serializable
    private data class DateEnvelope(val date: BusinessDateText)

    @Serializable
    private data class DecimalEnvelope(val amount: DecimalText)

    @Test
    fun businessDateTextHandlesCivilDaysAndInstantsAcrossTimeZones() {
        val shanghai = ZoneId.of("Asia/Shanghai")
        val losAngeles = ZoneId.of("America/Los_Angeles")

        val leapDay = BusinessDateText("2024-02-29")
        assertFalse(leapDay.isEmpty)
        assertTrue(leapDay.isResolved)
        assertFalse(leapDay.includesTime)
        assertEquals("2024-02-29", leapDay.sortKey)
        assertEquals("2024-02-29", leapDay.toLocalDateOrNull(shanghai).toString())
        assertEquals("2024-02-29", leapDay.toLocalDateOrNull(losAngeles).toString())

        val slashDay = BusinessDateText("2024/5/1")
        assertTrue(slashDay.isResolved)
        assertEquals("2024-05-01", slashDay.sortKey)
        val roundTripped = BackupJsonCodec.json.decodeFromString<DateEnvelope>(
            BackupJsonCodec.json.encodeToString(DateEnvelope.serializer(), DateEnvelope(slashDay)),
        )
        assertEquals("2024/5/1", roundTripped.date.rawText)

        val legacyUtc = BusinessDateText("2026-10-12 17:30")
        assertTrue(legacyUtc.isResolved)
        assertTrue(legacyUtc.includesTime)
        assertEquals("2026-10-12T17:30:00.000Z", legacyUtc.sortKey)
        assertEquals(Instant.parse("2026-10-12T17:30:00Z"), legacyUtc.toInstantOrNull(shanghai))
        assertEquals(Instant.parse("2026-10-12T17:30:00Z"), legacyUtc.toInstantOrNull(losAngeles))

        val offsetIso = BusinessDateText("2026-10-13T01:30:00+08:00")
        assertEquals(Instant.parse("2026-10-12T17:30:00Z"), offsetIso.toInstantOrNull())
        assertEquals("2026-10-12T17:30:00.000Z", offsetIso.sortKey)
    }

    @Test
    fun businessDateTextPreservesEmptyAndUnresolvedDates() {
        assertTrue(BusinessDateText.EMPTY.isEmpty)
        assertFalse(BusinessDateText.EMPTY.isResolved)
        assertEquals("", BusinessDateText.EMPTY.sortKey)

        val whitespace = BusinessDateText("   ")
        assertTrue(whitespace.isEmpty)
        assertFalse(whitespace.isResolved)
        assertEquals("", whitespace.sortKey)
        assertEquals("   ", whitespace.rawText)

        val invalidLeap = BusinessDateText("2023-02-29")
        assertFalse(invalidLeap.isResolved)
        assertEquals("!2023-02-29", invalidLeap.sortKey)
        assertNull(invalidLeap.toInstantOrNull())

        val invalidFeb30 = BusinessDateText("2024-02-30")
        assertFalse(invalidFeb30.isResolved)

        val chineseText = BusinessDateText("待确认")
        assertFalse(chineseText.isResolved)
        assertEquals("!待确认", chineseText.sortKey)
        assertEquals("待确认", chineseText.rawText)
    }

    @Test
    fun decimalTextAcceptsStringNumberAndNullAndEncodesAsString() {
        val fromNumber = BackupJsonCodec.json.decodeFromString<DecimalEnvelope>(
            """{"amount":9007199254740993.01}""",
        )
        assertEquals("9007199254740993.01", fromNumber.amount.rawText)
        assertEquals(BigDecimal("9007199254740993.01"), fromNumber.amount.bigDecimalOrNull())
        assertTrue(fromNumber.amount.isValid)
        assertFalse(fromNumber.amount.isNegative)

        val encoded = BackupJsonCodec.json.encodeToString(DecimalEnvelope.serializer(), fromNumber)
        assertTrue(encoded.contains(""""9007199254740993.01""""))

        val fromNull = BackupJsonCodec.json.decodeFromString<DecimalEnvelope>("""{"amount":null}""")
        assertTrue(fromNull.amount.isEmpty)
        assertEquals("", fromNull.amount.rawText)
        assertNull(fromNull.amount.bigDecimalOrNull())

        val zero = DecimalText("0")
        assertFalse(zero.isEmpty)
        assertTrue(zero.isValid)
        assertEquals(BigDecimal.ZERO, zero.bigDecimalOrNull())

        val negative = DecimalText("-12.50")
        assertTrue(negative.isValid)
        assertTrue(negative.isNegative)

        val tooPrecise = DecimalText("1".repeat(39))
        assertFalse(tooPrecise.isValid)
        assertNull(tooPrecise.bigDecimalOrNull())
        assertEquals("1".repeat(39), tooPrecise.rawText)
    }

    @Test
    fun decimalTextFromUserInputNormalizesSeparators() {
        assertEquals(DecimalText.EMPTY, DecimalText.fromUserInput("   "))
        assertEquals(DecimalText("1234.5"), DecimalText.fromUserInput(" 1，234。50 "))
        assertEquals(DecimalText("0"), DecimalText.fromUserInput("0.00"))
        assertEquals("invalid", DecimalText.fromUserInput("invalid").rawText)
        assertFalse(DecimalText.fromUserInput("invalid").isValid)
    }
}

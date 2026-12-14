package com.chengjinfang.sitekeeper.core.model

import java.math.BigDecimal
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.OffsetDateTime
import java.time.ZoneId
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.time.format.DateTimeFormatterBuilder
import java.time.format.ResolverStyle
import java.time.temporal.ChronoField
import java.time.temporal.ChronoUnit
import java.util.Base64
import java.util.Locale
import java.util.UUID
import kotlin.math.roundToLong
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive

fun randomSitekeeperUuid(): String = UUID.randomUUID().toString().uppercase(Locale.US)

/**
 * Typed business date wire wrapper mirroring iOS `BusinessDateValue`.
 *
 * Preserves the exact source wire string (`rawText`) across decode/encode round-trips
 * while exposing resolved calendar-day / UTC-instant semantics and canonical `sortKey`.
 */
@Serializable(with = BusinessDateTextSerializer::class)
data class BusinessDateText(val rawText: String) : Comparable<BusinessDateText> {

    private sealed interface ParsedKind {
        data object Empty : ParsedKind
        data class Day(val date: LocalDate) : ParsedKind
        data class InstantValue(val instant: Instant) : ParsedKind
        data class Unresolved(val text: String) : ParsedKind
    }

    private val parsed: ParsedKind by lazy(LazyThreadSafetyMode.PUBLICATION) {
        parseLegacyText(rawText)
    }

    val isEmpty: Boolean
        get() = parsed is ParsedKind.Empty

    val isResolved: Boolean
        get() = parsed is ParsedKind.Day || parsed is ParsedKind.InstantValue

    val includesTime: Boolean
        get() = parsed is ParsedKind.InstantValue

    val sortKey: String
        get() = when (val kind = parsed) {
            ParsedKind.Empty -> ""
            is ParsedKind.Day -> kind.date.format(CANONICAL_DAY_FORMATTER)
            is ParsedKind.InstantValue -> CANONICAL_INSTANT_FORMATTER.format(kind.instant)
            is ParsedKind.Unresolved -> "!${kind.text}"
        }

    fun dayOrNull(): LocalDate? = (parsed as? ParsedKind.Day)?.date

    fun toInstantOrNull(zoneId: ZoneId = ZoneId.systemDefault()): Instant? = when (val kind = parsed) {
        is ParsedKind.Day -> kind.date.atStartOfDay(zoneId).toInstant()
        is ParsedKind.InstantValue -> kind.instant
        ParsedKind.Empty, is ParsedKind.Unresolved -> null
    }

    fun toLocalDateOrNull(zoneId: ZoneId = ZoneId.systemDefault()): LocalDate? = when (val kind = parsed) {
        is ParsedKind.Day -> kind.date
        is ParsedKind.InstantValue -> kind.instant.atZone(zoneId).toLocalDate()
        ParsedKind.Empty, is ParsedKind.Unresolved -> null
    }

    override fun compareTo(other: BusinessDateText): Int = sortKey.compareTo(other.sortKey)

    override fun toString(): String = rawText

    companion object {
        val EMPTY = BusinessDateText("")

        private val CALENDAR_DAY_REGEX = Regex("""^\d{4}[-/]\d{1,2}[-/]\d{1,2}$""")

        private val CANONICAL_DAY_FORMATTER: DateTimeFormatter =
            DateTimeFormatter.ofPattern("uuuu-MM-dd", Locale.US)

        private val CANONICAL_INSTANT_FORMATTER: DateTimeFormatter =
            DateTimeFormatter.ofPattern("uuuu-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US)
                .withZone(ZoneOffset.UTC)

        private val ISO_OFFSET_NO_COLON_FORMATTER: DateTimeFormatter = DateTimeFormatterBuilder()
            .appendPattern("uuuu-MM-dd'T'HH:mm:ss")
            .optionalStart()
            .appendFraction(ChronoField.NANO_OF_SECOND, 1, 9, true)
            .optionalEnd()
            .appendOffset("+HHMM", "Z")
            .toFormatter(Locale.US)
            .withResolverStyle(ResolverStyle.STRICT)

        private val UTC_Z_SPACE_FORMATTER: DateTimeFormatter =
            DateTimeFormatter.ofPattern("uuuu-MM-dd HH:mm:ss'Z'", Locale.US)
                .withResolverStyle(ResolverStyle.STRICT)

        private val UTC_FALLBACK_FORMATTERS: List<DateTimeFormatter> = listOf(
            "uuuu-MM-dd HH:mm",
            "uuuu-MM-dd HH:mm:ss",
            "uuuu-M-d HH:mm:ss",
            "uuuu-M-d HH:mm",
            "uuuu/MM/dd HH:mm:ss",
            "uuuu/MM/dd HH:mm",
        ).map { pattern ->
            DateTimeFormatter.ofPattern(pattern, Locale.US).withResolverStyle(ResolverStyle.STRICT)
        }

        fun today(zoneId: ZoneId = ZoneId.systemDefault()): BusinessDateText =
            fromLocalDate(LocalDate.now(zoneId))

        fun fromLocalDate(date: LocalDate): BusinessDateText =
            BusinessDateText(date.format(CANONICAL_DAY_FORMATTER))

        fun nowUtcIso(): BusinessDateText = fromInstant(Instant.now())

        fun fromInstant(instant: Instant): BusinessDateText {
            val roundedMillis = (instant.nano / 1_000_000.0).roundToLong()
            val normalized = Instant.ofEpochSecond(instant.epochSecond, 0L)
                .plusMillis(roundedMillis)
                .truncatedTo(ChronoUnit.MILLIS)
            return BusinessDateText(CANONICAL_INSTANT_FORMATTER.format(normalized))
        }

        private fun parseLegacyText(rawText: String): ParsedKind {
            val trimmed = rawText.trim()
            if (trimmed.isEmpty()) return ParsedKind.Empty

            parseCalendarDay(trimmed)?.let { return ParsedKind.Day(it) }

            if (trimmed.contains(':')) {
                parseDateTimeAsUtcInstant(trimmed)?.let { instant ->
                    val roundedMillis = (instant.nano / 1_000_000.0).roundToLong()
                    val normalized = Instant.ofEpochSecond(instant.epochSecond, 0L)
                        .plusMillis(roundedMillis)
                        .truncatedTo(ChronoUnit.MILLIS)
                    return ParsedKind.InstantValue(normalized)
                }
            }

            return ParsedKind.Unresolved(rawText)
        }

        private fun parseCalendarDay(text: String): LocalDate? {
            if (!CALENDAR_DAY_REGEX.matches(text)) return null
            val parts = text.split('-', '/')
            if (parts.size != 3) return null
            val year = parts[0].toIntOrNull() ?: return null
            val month = parts[1].toIntOrNull() ?: return null
            val day = parts[2].toIntOrNull() ?: return null
            if (year !in 1..9999 || month !in 1..12 || day !in 1..31) return null
            return runCatching { LocalDate.of(year, month, day) }.getOrNull()
        }

        private fun parseDateTimeAsUtcInstant(text: String): Instant? {
            if (text.contains('T')) {
                runCatching { OffsetDateTime.parse(text, DateTimeFormatter.ISO_OFFSET_DATE_TIME).toInstant() }
                    .getOrNull()
                    ?.let { return it }
                runCatching { OffsetDateTime.parse(text, ISO_OFFSET_NO_COLON_FORMATTER).toInstant() }
                    .getOrNull()
                    ?.let { return it }
                return null
            }

            if (text.endsWith("Z")) {
                runCatching { LocalDateTime.parse(text, UTC_Z_SPACE_FORMATTER).toInstant(ZoneOffset.UTC) }
                    .getOrNull()
                    ?.let { return it }
            }

            for (formatter in UTC_FALLBACK_FORMATTERS) {
                runCatching { LocalDateTime.parse(text, formatter).toInstant(ZoneOffset.UTC) }
                    .getOrNull()
                    ?.let { return it }
            }
            return null
        }
    }
}

object BusinessDateTextSerializer : KSerializer<BusinessDateText> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("BusinessDateText", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: BusinessDateText) {
        encoder.encodeString(value.rawText)
    }

    override fun deserialize(decoder: Decoder): BusinessDateText {
        if (decoder is JsonDecoder) {
            val element = decoder.decodeJsonElement()
            if (element is JsonNull) return BusinessDateText.EMPTY
            if (element is JsonPrimitive) {
                return BusinessDateText(element.content)
            }
        }
        return BusinessDateText(decoder.decodeString())
    }
}

/**
 * Typed decimal wire wrapper mirroring iOS `DecimalFieldStorage`.
 *
 * Accepts JSON strings, JSON numbers (preserving exact literal precision without binary float),
 * or JSON null (`""`); always encodes as a JSON string.
 */
@Serializable(with = DecimalTextSerializer::class)
data class DecimalText(val rawText: String) {

    val isEmpty: Boolean
        get() = normalizeSeparatorsAndStripWhitespace(rawText).isEmpty()

    val isValid: Boolean
        get() = bigDecimalOrNull() != null

    val isNegative: Boolean
        get() = bigDecimalOrNull()?.let { it < BigDecimal.ZERO } ?: false

    fun bigDecimalOrNull(): BigDecimal? = parseDecimal(rawText)

    override fun toString(): String = rawText

    companion object {
        val EMPTY = DecimalText("")
        val ZERO = DecimalText("0")

        private const val MAX_SIGNIFICANT_DIGITS = 38
        private val RAW_TOKEN_REGEX = Regex("""^[-+]?[0-9][0-9,.]*$""")
        private val NORMALIZED_DECIMAL_REGEX = Regex("""^[-+]?[0-9]+(\.[0-9]*)?$""")

        fun fromUserInput(input: String): DecimalText {
            val clean = normalizeSeparatorsAndStripWhitespace(input)
            if (clean.isEmpty()) return EMPTY
            val decimal = parseDecimal(clean) ?: return DecimalText(input)
            val normalizedText = if (decimal.compareTo(BigDecimal.ZERO) == 0) {
                "0"
            } else {
                decimal.stripTrailingZeros().toPlainString()
            }
            return DecimalText(normalizedText)
        }

        private fun normalizeSeparatorsAndStripWhitespace(text: String): String = buildString(text.length) {
            for (ch in text) {
                if (ch.isWhitespace()) continue
                when (ch) {
                    '，' -> append(',')
                    '。', '．' -> append('.')
                    else -> append(ch)
                }
            }
        }

        private fun parseDecimal(text: String): BigDecimal? {
            val clean = normalizeSeparatorsAndStripWhitespace(text)
            if (clean.isEmpty()) return null
            if (!RAW_TOKEN_REGEX.matches(clean)) return null
            val token = normalizeDecimalToken(clean)
            if (!NORMALIZED_DECIMAL_REGEX.matches(token)) return null
            val coefficient = token.filter { it.isDigit() }
            val significant = coefficient.trim('0')
            if (significant.length > MAX_SIGNIFICANT_DIGITS) return null
            val parsed = runCatching { BigDecimal(token) }.getOrNull() ?: return null
            if (parsed.compareTo(BigDecimal.ZERO) != 0 || significant.isEmpty()) {
                return parsed
            }
            return null
        }

        private fun normalizeDecimalToken(token: String): String {
            val commaCount = token.count { it == ',' }
            val dotCount = token.count { it == '.' }

            if (commaCount > 0 && dotCount > 0) {
                val lastComma = token.lastIndexOf(',')
                val lastDot = token.lastIndexOf('.')
                return if (lastComma > lastDot) {
                    token.replace(".", "").replace(',', '.')
                } else {
                    token.replace(",", "")
                }
            }

            if (commaCount > 0) {
                return if (isGroupedIntegerToken(token, ',')) {
                    token.replace(",", "")
                } else {
                    token.replace(',', '.')
                }
            }

            if (dotCount > 1 && isGroupedIntegerToken(token, '.')) {
                return token.replace(".", "")
            }

            return token
        }

        private fun isGroupedIntegerToken(token: String, separator: Char): Boolean {
            val groups = token.split(separator)
            if (groups.size < 2) return false
            val first = groups[0]
            val leadingDigits = if (first.startsWith('-') || first.startsWith('+')) {
                first.substring(1)
            } else {
                first
            }
            if (leadingDigits.length !in 1..3 || !leadingDigits.all { it.isDigit() }) {
                return false
            }
            return groups.drop(1).all { group ->
                group.length == 3 && group.all { it.isDigit() }
            }
        }
    }
}

object DecimalTextSerializer : KSerializer<DecimalText> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("DecimalText", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: DecimalText) {
        encoder.encodeString(value.rawText)
    }

    override fun deserialize(decoder: Decoder): DecimalText {
        if (decoder is JsonDecoder) {
            return when (val element = decoder.decodeJsonElement()) {
                is JsonNull -> DecimalText.EMPTY
                is JsonPrimitive -> {
                    val content = element.content
                    if (element.isString && content.trim().isEmpty()) {
                        DecimalText.EMPTY
                    } else {
                        DecimalText(content)
                    }
                }
                else -> DecimalText(element.toString())
            }
        }
        return DecimalText(decoder.decodeString())
    }
}

object Base64ByteArraySerializer : KSerializer<ByteArray> {
    override val descriptor: SerialDescriptor =
        PrimitiveSerialDescriptor("Base64ByteArray", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: ByteArray) {
        encoder.encodeString(Base64.getEncoder().encodeToString(value))
    }

    override fun deserialize(decoder: Decoder): ByteArray {
        val encoded = decoder.decodeString()
        if (encoded.isEmpty()) return ByteArray(0)
        return Base64.getDecoder().decode(encoded)
    }
}

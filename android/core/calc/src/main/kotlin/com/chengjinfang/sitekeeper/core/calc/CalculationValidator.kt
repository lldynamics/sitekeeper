package com.chengjinfang.sitekeeper.core.calc

import java.util.Locale

sealed class CalcError {
    abstract val field: String

    data class InvalidNumber(override val field: String) : CalcError()
    data class NotFinite(override val field: String) : CalcError()
    data class MustBeNonNegative(override val field: String) : CalcError()
    data class MustBeGreaterThanZero(override val field: String) : CalcError()
    data class OutOfRange(override val field: String, val min: Double, val max: Double) : CalcError()
    data class CountOutOfRange(override val field: String, val min: Int, val max: Int) : CalcError()

    val userMessage: String
        get() {
            val fieldName = this.field
            return when (this) {
                is InvalidNumber -> "$fieldName 不是有效数字"
                is NotFinite -> "$fieldName 数值异常，请检查输入"
                is MustBeNonNegative -> "$fieldName 不能小于 0"
                is MustBeGreaterThanZero -> "$fieldName 必须大于 0"
                is OutOfRange -> "$fieldName 超出范围（${display(min)} - ${display(max)}）"
                is CountOutOfRange -> "$fieldName 超出范围（$min - $max）"
            }
        }

    private fun display(value: Double): String =
        if (value % 1.0 == 0.0) {
            String.format(Locale.US, "%.0f", value)
        } else {
            String.format(Locale.US, "%.2f", value)
        }
}

sealed interface CalcResult<out T> {
    data class Success<T>(val value: T) : CalcResult<T>
    data class Failure(val error: CalcError) : CalcResult<Nothing>
}

inline fun <T, R> CalcResult<T>.map(transform: (T) -> R): CalcResult<R> = when (this) {
    is CalcResult.Success -> CalcResult.Success(transform(value))
    is CalcResult.Failure -> this
}

inline fun <T, R> CalcResult<T>.flatMap(transform: (T) -> CalcResult<R>): CalcResult<R> = when (this) {
    is CalcResult.Success -> transform(value)
    is CalcResult.Failure -> this
}

fun <T> CalcResult<T>.getOrNull(): T? = when (this) {
    is CalcResult.Success -> value
    is CalcResult.Failure -> null
}

object CalculationValidator {
    fun positive(value: Double, field: String, max: Double? = null): CalcResult<Double> {
        if (!value.isFinite()) return CalcResult.Failure(CalcError.NotFinite(field))
        if (value <= 0.0) return CalcResult.Failure(CalcError.MustBeGreaterThanZero(field))
        if (max != null && value > max) {
            return CalcResult.Failure(CalcError.OutOfRange(field = field, min = 0.0, max = max))
        }
        return CalcResult.Success(value)
    }

    fun nonNegative(value: Double, field: String, max: Double? = null): CalcResult<Double> {
        if (!value.isFinite()) return CalcResult.Failure(CalcError.NotFinite(field))
        if (value < 0.0) return CalcResult.Failure(CalcError.MustBeNonNegative(field))
        if (max != null && value > max) {
            return CalcResult.Failure(CalcError.OutOfRange(field = field, min = 0.0, max = max))
        }
        return CalcResult.Success(value)
    }

    fun within(
        value: Double,
        field: String,
        min: Double,
        max: Double,
        includeMin: Boolean = true,
        includeMax: Boolean = true,
    ): CalcResult<Double> {
        if (!value.isFinite()) return CalcResult.Failure(CalcError.NotFinite(field))
        val minValid = if (includeMin) value >= min else value > min
        val maxValid = if (includeMax) value <= max else value < max
        if (!minValid || !maxValid) {
            return CalcResult.Failure(CalcError.OutOfRange(field = field, min = min, max = max))
        }
        return CalcResult.Success(value)
    }

    fun positiveCount(value: Int, field: String, max: Int): CalcResult<Int> {
        if (value <= 0 || value > max) {
            return CalcResult.Failure(CalcError.CountOutOfRange(field = field, min = 1, max = max))
        }
        return CalcResult.Success(value)
    }
}

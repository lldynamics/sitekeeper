package com.chengjinfang.sitekeeper.core.model

import java.math.BigDecimal

private val HUNDRED = BigDecimal(100)

fun DecimalText.nonNegativeBigDecimalOrNull(): BigDecimal? {
    val decimal = bigDecimalOrNull() ?: return null
    return if (decimal < BigDecimal.ZERO) null else decimal
}

fun BigDecimal.toCleanPlainString(): String =
    if (compareTo(BigDecimal.ZERO) == 0) {
        "0"
    } else {
        stripTrailingZeros().toPlainString()
    }

data class ProjectFinancialSummary(
    val income: BigDecimal,
    val expense: BigDecimal,
    val collectionAmount: BigDecimal,
    val balance: BigDecimal,
    val invalidActiveCount: Int,
)

object ProjectFinancialMetrics {
    fun summarize(records: Iterable<ProjectFinancialRecord>): ProjectFinancialSummary {
        var income = BigDecimal.ZERO
        var expense = BigDecimal.ZERO
        var collectionAmount = BigDecimal.ZERO
        var invalidActiveCount = 0

        for (record in records) {
            if (record.status != ProjectFinancialStatus.ACTIVE) continue
            val amount = record.amount.nonNegativeBigDecimalOrNull()
            if (amount == null) {
                invalidActiveCount += 1
                continue
            }
            when (record.direction) {
                ProjectFinancialDirection.INCOME -> {
                    income = income.add(amount)
                    if (record.category == ProjectFinancialCategory.COLLECTION ||
                        record.category == ProjectFinancialCategory.RECEIPT
                    ) {
                        collectionAmount = collectionAmount.add(amount)
                    }
                }

                ProjectFinancialDirection.EXPENSE -> {
                    expense = expense.add(amount)
                }
            }
        }

        return ProjectFinancialSummary(
            income = income,
            expense = expense,
            collectionAmount = collectionAmount,
            balance = income.subtract(expense),
            invalidActiveCount = invalidActiveCount,
        )
    }

    fun effectivePaidAmount(
        project: Project,
        records: List<ProjectFinancialRecord>,
    ): BigDecimal? {
        var collectionSum = BigDecimal.ZERO
        for (record in records) {
            if (record.status != ProjectFinancialStatus.ACTIVE) continue
            if (record.direction != ProjectFinancialDirection.INCOME) continue
            if (record.category != ProjectFinancialCategory.COLLECTION &&
                record.category != ProjectFinancialCategory.RECEIPT
            ) {
                continue
            }
            val amount = record.amount.nonNegativeBigDecimalOrNull() ?: return null
            collectionSum = collectionSum.add(amount)
        }

        if (collectionSum > BigDecimal.ZERO) {
            return collectionSum
        }
        if (project.paidAmount.isEmpty) {
            return BigDecimal.ZERO
        }
        return project.paidAmount.nonNegativeBigDecimalOrNull()
    }

    fun unpaidAmount(
        project: Project,
        records: List<ProjectFinancialRecord>,
    ): BigDecimal? {
        if (project.contractAmount.isEmpty) return null
        val contract = project.contractAmount.nonNegativeBigDecimalOrNull() ?: return null
        val paid = effectivePaidAmount(project, records) ?: return null
        return contract.subtract(paid).coerceAtLeast(BigDecimal.ZERO)
    }
}

data class MaterialSubtotalSummary(
    val pricedSubtotal: BigDecimal,
    val unpricedCount: Int,
    val invalidCount: Int,
) {
    val totalAmount: BigDecimal?
        get() = if (unpricedCount == 0 && invalidCount == 0) pricedSubtotal else null
}

object MaterialMetrics {
    fun lineTotal(item: MaterialItem): BigDecimal? {
        val quantity = item.quantity.nonNegativeBigDecimalOrNull() ?: return null
        val unitPrice = item.unitPrice.nonNegativeBigDecimalOrNull() ?: return null
        return quantity.multiply(unitPrice)
    }

    fun summarize(items: List<MaterialItem>): MaterialSubtotalSummary {
        var pricedSubtotal = BigDecimal.ZERO
        var unpricedCount = 0
        var invalidCount = 0

        for (item in items) {
            val quantity = item.quantity.nonNegativeBigDecimalOrNull()
            if (quantity == null) {
                invalidCount += 1
                continue
            }
            if (item.unitPrice.isEmpty) {
                unpricedCount += 1
                continue
            }
            val unitPrice = item.unitPrice.nonNegativeBigDecimalOrNull()
            if (unitPrice == null) {
                invalidCount += 1
                continue
            }
            pricedSubtotal = pricedSubtotal.add(quantity.multiply(unitPrice))
        }

        return MaterialSubtotalSummary(
            pricedSubtotal = pricedSubtotal,
            unpricedCount = unpricedCount,
            invalidCount = invalidCount,
        )
    }
}

data class QuoteSubtotalSummary(
    val totalAmount: BigDecimal?,
    val invalidCount: Int,
)

object QuoteMetrics {
    fun lineTotal(item: QuoteItem): BigDecimal? {
        val quantity = item.quantity.nonNegativeBigDecimalOrNull() ?: return null
        val unitPrice = item.unitPrice.nonNegativeBigDecimalOrNull() ?: return null
        val taxRate = if (item.taxRate.isEmpty) {
            BigDecimal.ZERO
        } else {
            item.taxRate.nonNegativeBigDecimalOrNull() ?: return null
        }
        val rawDiscountRate = if (item.discountRate.isEmpty) {
            BigDecimal.ZERO
        } else {
            item.discountRate.nonNegativeBigDecimalOrNull() ?: return null
        }
        val clampedDiscountRate = rawDiscountRate.min(HUNDRED)
        val base = quantity.multiply(unitPrice)
        val tax = base.multiply(taxRate.movePointLeft(2))
        val discount = base.multiply(clampedDiscountRate.movePointLeft(2))
        return base.add(tax).subtract(discount).coerceAtLeast(BigDecimal.ZERO)
    }

    fun summarize(items: List<QuoteItem>): QuoteSubtotalSummary {
        var subtotal = BigDecimal.ZERO
        var invalidCount = 0

        for (item in items) {
            val total = lineTotal(item)
            if (total == null) {
                invalidCount += 1
            } else {
                subtotal = subtotal.add(total)
            }
        }

        return QuoteSubtotalSummary(
            totalAmount = if (invalidCount == 0) subtotal else null,
            invalidCount = invalidCount,
        )
    }
}

data class LaborSubtotalSummary(
    val totalAmount: BigDecimal?,
    val settledAmount: BigDecimal?,
    val unsettledAmount: BigDecimal?,
    val unpricedCount: Int,
    val unspecifiedUnitCount: Int,
    val invalidCount: Int,
)

object LaborMetrics {
    fun workload(record: LaborRecord): BigDecimal? {
        val hours = record.hours.nonNegativeBigDecimalOrNull() ?: return null
        val workers = if (record.workers.isEmpty) {
            BigDecimal.ONE
        } else {
            record.workers.nonNegativeBigDecimalOrNull() ?: return null
        }
        return workers.multiply(hours)
    }

    fun lineAmount(record: LaborRecord): BigDecimal? {
        val totalWorkload = workload(record) ?: return null
        val rate = record.unitRate.nonNegativeBigDecimalOrNull() ?: return null
        return totalWorkload.multiply(rate)
    }

    fun summarize(records: List<LaborRecord>): LaborSubtotalSummary {
        var knownTotal = BigDecimal.ZERO
        var knownSettled = BigDecimal.ZERO
        var knownUnsettled = BigDecimal.ZERO
        var unpricedCount = 0
        var unspecifiedUnitCount = 0
        var invalidCount = 0

        for (record in records) {
            if (record.workloadUnit == LaborWorkloadUnit.LEGACY_UNSPECIFIED) {
                unspecifiedUnitCount += 1
            }
            val totalWorkload = workload(record)
            if (totalWorkload == null) {
                invalidCount += 1
                continue
            }
            if (record.unitRate.isEmpty) {
                unpricedCount += 1
                continue
            }
            val rate = record.unitRate.nonNegativeBigDecimalOrNull()
            if (rate == null) {
                invalidCount += 1
                continue
            }
            val amount = totalWorkload.multiply(rate)
            knownTotal = knownTotal.add(amount)
            if (record.isSettled) {
                knownSettled = knownSettled.add(amount)
            } else {
                knownUnsettled = knownUnsettled.add(amount)
            }
        }

        val hasGap = unpricedCount > 0 || invalidCount > 0
        return LaborSubtotalSummary(
            totalAmount = if (hasGap) null else knownTotal,
            settledAmount = if (hasGap) null else knownSettled,
            unsettledAmount = if (hasGap) null else knownUnsettled,
            unpricedCount = unpricedCount,
            unspecifiedUnitCount = unspecifiedUnitCount,
            invalidCount = invalidCount,
        )
    }
}

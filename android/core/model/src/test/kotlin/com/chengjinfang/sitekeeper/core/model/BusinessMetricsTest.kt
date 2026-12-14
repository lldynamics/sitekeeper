package com.chengjinfang.sitekeeper.core.model

import java.math.BigDecimal
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class BusinessMetricsTest {

    @Test
    fun financialMetricsIncludesOnlyActiveRecordsAndFallsBackToProjectPaidAmount() {
        val project = Project(
            id = "p-1",
            name = "Warehouse Upgrade",
            startDate = BusinessDateText("2026-03-01"),
            contractAmount = DecimalText("1000.00"),
            paidAmount = DecimalText("250.00"),
        )
        val records = listOf(
            ProjectFinancialRecord(
                id = "r-1",
                projectId = "p-1",
                direction = ProjectFinancialDirection.INCOME,
                category = ProjectFinancialCategory.COLLECTION,
                amount = DecimalText("400.50"),
                status = ProjectFinancialStatus.ACTIVE,
            ),
            ProjectFinancialRecord(
                id = "r-2",
                projectId = "p-1",
                direction = ProjectFinancialDirection.INCOME,
                category = ProjectFinancialCategory.RECEIPT,
                amount = DecimalText("99.50"),
                status = ProjectFinancialStatus.ACTIVE,
            ),
            ProjectFinancialRecord(
                id = "r-3",
                projectId = "p-1",
                direction = ProjectFinancialDirection.INCOME,
                category = ProjectFinancialCategory.OTHER,
                amount = DecimalText("50.00"),
                status = ProjectFinancialStatus.ACTIVE,
            ),
            ProjectFinancialRecord(
                id = "r-4",
                projectId = "p-1",
                direction = ProjectFinancialDirection.EXPENSE,
                category = ProjectFinancialCategory.MATERIAL,
                amount = DecimalText("120.25"),
                status = ProjectFinancialStatus.ACTIVE,
            ),
            ProjectFinancialRecord(
                id = "r-draft",
                projectId = "p-1",
                direction = ProjectFinancialDirection.INCOME,
                category = ProjectFinancialCategory.COLLECTION,
                amount = DecimalText("9999.00"),
                status = ProjectFinancialStatus.DRAFT,
            ),
            ProjectFinancialRecord(
                id = "r-archived",
                projectId = "p-1",
                direction = ProjectFinancialDirection.EXPENSE,
                category = ProjectFinancialCategory.LABOR,
                amount = DecimalText("8888.00"),
                status = ProjectFinancialStatus.ARCHIVED,
            ),
            ProjectFinancialRecord(
                id = "r-invalid",
                projectId = "p-1",
                direction = ProjectFinancialDirection.EXPENSE,
                category = ProjectFinancialCategory.OTHER,
                amount = DecimalText("bad"),
                status = ProjectFinancialStatus.ACTIVE,
            ),
        )

        val summary = ProjectFinancialMetrics.summarize(records)
        assertEquals(0, BigDecimal("550.00").compareTo(summary.income))
        assertEquals(0, BigDecimal("120.25").compareTo(summary.expense))
        assertEquals(0, BigDecimal("500.00").compareTo(summary.collectionAmount))
        assertEquals(0, BigDecimal("429.75").compareTo(summary.balance))
        assertEquals(1, summary.invalidActiveCount)

        // Collection sum > 0 overrides project.paidAmount
        val paidFromRecords = ProjectFinancialMetrics.effectivePaidAmount(project, records)
        assertEquals(0, BigDecimal("500.00").compareTo(paidFromRecords))
        val unpaid = ProjectFinancialMetrics.unpaidAmount(project, records)
        assertEquals(0, BigDecimal("500.00").compareTo(unpaid))

        // Without active collections, falls back to project.paidAmount
        val draftOnly = records.filter { it.status != ProjectFinancialStatus.ACTIVE }
        assertEquals(
            0,
            BigDecimal("250.00").compareTo(ProjectFinancialMetrics.effectivePaidAmount(project, draftOnly)),
        )
        assertEquals(
            0,
            BigDecimal("750.00").compareTo(ProjectFinancialMetrics.unpaidAmount(project, draftOnly)),
        )
    }

    @Test
    fun financialMetricsReturnsNullPaidWhenCollectionRecordIsInvalidOrNegative() {
        val project = Project(
            id = "p-2",
            name = "Panel Replacement",
            startDate = BusinessDateText("2026-03-02"),
            contractAmount = DecimalText("500"),
            paidAmount = DecimalText("100"),
        )
        val negativeCollection = listOf(
            ProjectFinancialRecord(
                projectId = "p-2",
                direction = ProjectFinancialDirection.INCOME,
                category = ProjectFinancialCategory.COLLECTION,
                amount = DecimalText("-10"),
                status = ProjectFinancialStatus.ACTIVE,
            ),
        )
        assertNull(ProjectFinancialMetrics.effectivePaidAmount(project, negativeCollection))
        assertNull(ProjectFinancialMetrics.unpaidAmount(project, negativeCollection))

        val blankContractProject = project.copy(contractAmount = DecimalText.EMPTY)
        assertNull(ProjectFinancialMetrics.unpaidAmount(blankContractProject, emptyList()))
    }

    @Test
    fun materialMetricsTracksPricedSubtotalUnpricedAndInvalidWithoutDoubleDrift() {
        val items = listOf(
            MaterialItem(
                name = "Copper Cable",
                quantity = DecimalText("0.1"),
                unitPrice = DecimalText("0.2"),
            ),
            MaterialItem(
                name = "Conduit",
                quantity = DecimalText("3"),
                unitPrice = DecimalText("12.50"),
            ),
            MaterialItem(
                name = "Switch",
                quantity = DecimalText("5"),
                unitPrice = DecimalText.EMPTY,
            ),
            MaterialItem(
                name = "Breaker",
                quantity = DecimalText("-2"),
                unitPrice = DecimalText("10"),
            ),
        )

        val summary = MaterialMetrics.summarize(items)
        // Exact decimal: 0.1 * 0.2 + 3 * 12.50 = 0.02 + 37.50 = 37.52
        assertEquals(0, BigDecimal("37.52").compareTo(summary.pricedSubtotal))
        assertEquals(1, summary.unpricedCount)
        assertEquals(1, summary.invalidCount)
        assertNull(summary.totalAmount)
    }

    @Test
    fun quoteMetricsCapsDiscountAt100PercentAndRejectsInvalidItems() {
        val validItems = listOf(
            QuoteItem(
                name = "Main Panel",
                quantity = DecimalText("2"),
                unitPrice = DecimalText("100.00"),
                taxRate = DecimalText("10"),
                discountRate = DecimalText("150"), // clamped to 100%
            ),
            QuoteItem(
                name = "Wiring",
                quantity = DecimalText("3"),
                unitPrice = DecimalText("50.00"),
                taxRate = DecimalText("6"),
                discountRate = DecimalText("10"),
            ),
        )

        // Item 1: base 200 + tax 20 - discount 200 (100% clamped) = 20
        // Item 2: base 150 + tax 9 - discount 15 = 144
        val validSummary = QuoteMetrics.summarize(validItems)
        assertEquals(0, BigDecimal("164.00").compareTo(validSummary.totalAmount))
        assertEquals(0, validSummary.invalidCount)

        val withInvalid = validItems + QuoteItem(
            name = "Broken",
            quantity = DecimalText("oops"),
            unitPrice = DecimalText("10"),
        )
        val invalidSummary = QuoteMetrics.summarize(withInvalid)
        assertNull(invalidSummary.totalAmount)
        assertEquals(1, invalidSummary.invalidCount)
    }

    @Test
    fun laborMetricsHandlesLegacyWorkloadUnpricedRateAndUnspecifiedUnits() {
        val completeRecords = listOf(
            LaborRecord(
                date = BusinessDateText("2026-03-01"),
                workers = DecimalText.EMPTY, // legacy workload defaults workers=1
                hours = DecimalText("8"),
                unitRate = DecimalText("35.50"),
                workloadUnit = LaborWorkloadUnit.HOUR,
                isSettled = true,
            ),
            LaborRecord(
                date = BusinessDateText("2026-03-02"),
                workers = DecimalText("3"),
                hours = DecimalText("1.5"),
                unitRate = DecimalText("200"),
                workloadUnit = LaborWorkloadUnit.WORKDAY,
                isSettled = false,
            ),
        )
        // Record 1: 8 * 35.50 = 284.00 settled
        // Record 2: 4.5 * 200 = 900.00 unsettled
        val complete = LaborMetrics.summarize(completeRecords)
        assertEquals(0, BigDecimal("1184.00").compareTo(complete.totalAmount))
        assertEquals(0, BigDecimal("284.00").compareTo(complete.settledAmount))
        assertEquals(0, BigDecimal("900.00").compareTo(complete.unsettledAmount))
        assertEquals(0, complete.unpricedCount)
        assertEquals(0, complete.unspecifiedUnitCount)
        assertEquals(0, complete.invalidCount)

        val incomplete = LaborMetrics.summarize(
            completeRecords + LaborRecord(
                date = BusinessDateText("2026-03-03"),
                workers = DecimalText("2"),
                hours = DecimalText("4"),
                unitRate = DecimalText.EMPTY,
                workloadUnit = LaborWorkloadUnit.LEGACY_UNSPECIFIED,
            ),
        )
        assertNull(incomplete.totalAmount)
        assertNull(incomplete.settledAmount)
        assertNull(incomplete.unsettledAmount)
        assertEquals(1, incomplete.unpricedCount)
        assertEquals(1, incomplete.unspecifiedUnitCount)
        assertEquals(0, incomplete.invalidCount)
    }
}

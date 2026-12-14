package com.chengjinfang.sitekeeper.feature.calculators

import androidx.annotation.StringRes
import androidx.compose.runtime.Composable
import androidx.compose.ui.res.stringResource
import com.chengjinfang.sitekeeper.core.calc.CalcError
import com.chengjinfang.sitekeeper.core.calc.CivilCalcFields

internal object CalcFieldKeys {
    const val WIRE_AREA = "wireArea"
    const val MAX_DROP_PERCENT = "maxDropPercent"
    const val CIRCUIT_LOAD = "circuitLoad"
    const val ROOM_LENGTH = "roomLength"
    const val ROOM_WIDTH = "roomWidth"
    const val TILE_LENGTH = "tileLength"
    const val TILE_WIDTH = "tileWidth"
    const val PIECES_PER_PACKAGE = "piecesPerPackage"
}

@StringRes
internal fun resolveCalcFieldNameRes(field: String): Int = when (field) {
    "换算数值" -> R.string.calculators_field_convert_value
    "原单位系数" -> R.string.calculators_field_from_factor
    "目标单位系数" -> R.string.calculators_field_to_factor
    "功率" -> R.string.calculators_field_power
    "电压" -> R.string.calculators_field_voltage
    "功率因数" -> R.string.calculators_field_power_factor
    "计算过程", "计算结果" -> R.string.calculators_field_calculation
    "电流" -> R.string.calculators_field_current
    "长度", CivilCalcFields.LENGTH -> R.string.calculators_field_length
    CivilCalcFields.WIDTH -> R.string.calculators_field_width
    "截面积" -> R.string.calculators_field_wire_section
    "电阻率" -> R.string.calculators_field_resistivity
    "线管内径" -> R.string.calculators_field_conduit_diameter
    "导线外径" -> R.string.calculators_field_wire_diameter
    "导线根数" -> R.string.calculators_field_wire_count
    CalcFieldKeys.WIRE_AREA -> R.string.calculators_field_wire_area
    "穿线率", "填充率" -> R.string.calculators_field_fill_rate
    "电缆外径" -> R.string.calculators_field_cable_diameter
    "电缆根数" -> R.string.calculators_field_cable_count
    "电缆面积", "电缆总面积" -> R.string.calculators_field_cable_area
    "桥架宽度" -> R.string.calculators_field_tray_width
    "桥架高度" -> R.string.calculators_field_tray_height
    CalcFieldKeys.MAX_DROP_PERCENT -> R.string.calculators_field_max_drop
    CalcFieldKeys.CIRCUIT_LOAD -> R.string.calculators_field_circuit_load
    CivilCalcFields.THICKNESS_CM -> R.string.calculators_field_thickness_cm
    CivilCalcFields.WASTE_PERCENT -> R.string.calculators_field_waste_percent
    CivilCalcFields.DIAMETER_MM -> R.string.calculators_field_rebar_diameter
    CivilCalcFields.BAR_COUNT -> R.string.calculators_field_bar_count
    CivilCalcFields.UNIT_PRICE -> R.string.calculators_field_unit_price
    CalcFieldKeys.ROOM_LENGTH -> R.string.calculators_field_room_length
    CalcFieldKeys.ROOM_WIDTH -> R.string.calculators_field_room_width
    CalcFieldKeys.TILE_LENGTH -> R.string.calculators_field_tile_length
    CalcFieldKeys.TILE_WIDTH -> R.string.calculators_field_tile_width
    CalcFieldKeys.PIECES_PER_PACKAGE -> R.string.calculators_field_pieces_per_box
    CivilCalcFields.WALL_LENGTH -> R.string.calculators_field_wall_length
    CivilCalcFields.HEIGHT -> R.string.calculators_field_wall_height
    CivilCalcFields.DOOR_DEDUCTION -> R.string.calculators_field_door_deduction
    CivilCalcFields.WINDOW_DEDUCTION -> R.string.calculators_field_window_deduction
    CivilCalcFields.TOTAL_DEDUCTION -> R.string.calculators_field_total_deduction
    "坡比" -> R.string.calculators_field_slope_ratio
    "坡度" -> R.string.calculators_field_slope
    "高差" -> R.string.calculators_field_height_diff
    "水平距离" -> R.string.calculators_field_horizontal_distance
    else -> R.string.calculators_field_generic
}

@StringRes
internal fun resolveCalcErrorTemplateRes(error: CalcError): Int = when (error) {
    is CalcError.InvalidNumber -> R.string.calculators_error_invalid_number
    is CalcError.NotFinite -> R.string.calculators_error_not_finite
    is CalcError.MustBeNonNegative -> R.string.calculators_error_non_negative
    is CalcError.MustBeGreaterThanZero -> R.string.calculators_error_greater_than_zero
    is CalcError.OutOfRange -> R.string.calculators_error_out_of_range
    is CalcError.CountOutOfRange -> R.string.calculators_error_count_out_of_range
}

@Composable
internal fun CalcError.localizedMessage(): String {
    val fieldLabel = stringResource(resolveCalcFieldNameRes(field))
    val templateRes = resolveCalcErrorTemplateRes(this)
    return when (this) {
        is CalcError.InvalidNumber,
        is CalcError.NotFinite,
        is CalcError.MustBeNonNegative,
        is CalcError.MustBeGreaterThanZero -> stringResource(templateRes, fieldLabel)
        is CalcError.OutOfRange -> stringResource(
            templateRes,
            fieldLabel,
            formatEngineeringDecimal(min, maxScale = 2),
            formatEngineeringDecimal(max, maxScale = 2),
        )
        is CalcError.CountOutOfRange -> stringResource(
            templateRes,
            fieldLabel,
            min,
            max,
        )
    }
}

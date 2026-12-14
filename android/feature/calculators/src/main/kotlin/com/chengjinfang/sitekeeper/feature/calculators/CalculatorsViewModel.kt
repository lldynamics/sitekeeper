package com.chengjinfang.sitekeeper.feature.calculators

import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.chengjinfang.sitekeeper.core.calc.CalcError
import com.chengjinfang.sitekeeper.core.calc.CalcResult
import com.chengjinfang.sitekeeper.core.calc.CalculationValidator
import com.chengjinfang.sitekeeper.core.calc.CivilCalcFields
import com.chengjinfang.sitekeeper.core.calc.CivilCalculations
import com.chengjinfang.sitekeeper.core.calc.ConcreteGrade
import com.chengjinfang.sitekeeper.core.calc.EngineeringCalculations
import com.chengjinfang.sitekeeper.core.calc.SiteLengthUnit
import com.chengjinfang.sitekeeper.core.calc.SiteSlopeUnit
import com.chengjinfang.sitekeeper.core.calc.SlopeHeightCalculation
import com.chengjinfang.sitekeeper.core.calc.TraySize
import com.chengjinfang.sitekeeper.core.database.HistoryRecordRepository
import com.chengjinfang.sitekeeper.core.model.BusinessDateText
import com.chengjinfang.sitekeeper.core.model.HistoryRecord
import java.math.BigDecimal
import kotlin.math.PI
import kotlin.math.sqrt
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.flowOf
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

class CalculatorsViewModel(
    private val historyRecordRepository: HistoryRecordRepository? = null,
) : ViewModel() {

    private val _uiState = MutableStateFlow(
        CalculatorsUiState(
            currentBreaker = recalculateCurrentBreaker(CurrentBreakerState()),
            voltageDrop = recalculateVoltageDrop(VoltageDropState()),
            conduitFill = recalculateConduitFill(ConduitFillState()),
            trayFill = recalculateTrayFill(TrayFillState()),
            threePhaseBalance = recalculateThreePhaseBalance(ThreePhaseBalanceState()),
            concrete = recalculateConcrete(ConcreteState()),
            rebar = recalculateRebar(RebarState()),
            tileEstimate = recalculateTileEstimate(TileEstimateState()),
            wallArea = recalculateWallArea(WallAreaState()),
            slopeHeight = recalculateSlopeHeight(SlopeHeightState()),
            unitConverter = recalculateUnitConverter(UnitConverterState()),
        ),
    )
    val uiState: StateFlow<CalculatorsUiState> = _uiState.asStateFlow()

    init {
        if (historyRecordRepository != null) {
            viewModelScope.launch {
                (historyRecordRepository?.observeAll() ?: flowOf(emptyList()))
                    .catch { emit(emptyList()) }
                    .collect { records ->
                    val sorted = records.sortedByDescending { it.date.sortKey }
                    _uiState.update { it.copy(historyRecords = sorted) }
                }
            }
        }
    }

    // --- Calculation History ---

    fun openHistoryDialog() {
        _uiState.update { it.copy(isHistoryDialogOpen = true) }
    }

    fun dismissHistoryDialog() {
        _uiState.update { it.copy(isHistoryDialogOpen = false) }
    }

    fun clearHistorySaveError() {
        _uiState.update { it.copy(historySaveError = false) }
    }

    fun saveActiveCalculationToHistory(
        labels: CalculatorHistoryLabels = CalculatorHistoryLabels.DEFAULT,
    ) {
        val draft = buildCalculatorHistoryDraft(_uiState.value, labels) ?: return
        val repository = historyRecordRepository ?: return
        val record = HistoryRecord(
            tool = draft.tool,
            input = draft.input,
            result = draft.result,
            date = BusinessDateText.nowUtcIso(),
        )
        viewModelScope.launch {
            try {
                repository.append(record)
                _uiState.update {
                    it.copy(
                        historySavedEventId = it.historySavedEventId + 1L,
                        lastSavedHistoryTool = record.tool,
                        historySaveError = false,
                    )
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                _uiState.update { it.copy(historySaveError = true) }
            }
        }
    }

    fun deleteHistoryRecord(id: String) {
        val repository = historyRecordRepository ?: return
        viewModelScope.launch {
            try {
                repository.deleteById(id)
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Keep UI safe if deletion fails
            }
        }
    }

    fun clearAllHistory() {
        val repository = historyRecordRepository ?: return
        viewModelScope.launch {
            try {
                repository.clearAll()
            } catch (e: CancellationException) {
                throw e
            } catch (_: Exception) {
                // Keep UI safe if clearing fails
            }
        }
    }

    // --- Hub & Navigation ---

    fun selectMode(mode: CalculatorMode) {
        _uiState.update { it.copy(activeMode = mode, isDetailOpen = true) }
    }

    fun openCalculator(mode: CalculatorMode) {
        selectMode(mode)
    }

    fun closeCalculator() {
        _uiState.update { it.copy(isDetailOpen = false) }
    }

    fun selectGroup(group: CalculatorGroup) {
        _uiState.update { it.copy(selectedGroup = group) }
    }

    fun resetActiveCalculator() {
        _uiState.update { state ->
            when (state.activeMode) {
                CalculatorMode.CURRENT_BREAKER -> state.copy(
                    currentBreaker = recalculateCurrentBreaker(CurrentBreakerState()),
                )
                CalculatorMode.VOLTAGE_DROP -> state.copy(
                    voltageDrop = recalculateVoltageDrop(VoltageDropState()),
                )
                CalculatorMode.CONDUIT_FILL -> state.copy(
                    conduitFill = recalculateConduitFill(ConduitFillState()),
                )
                CalculatorMode.TRAY_FILL -> state.copy(
                    trayFill = recalculateTrayFill(TrayFillState()),
                )
                CalculatorMode.THREE_PHASE_BALANCE -> state.copy(
                    threePhaseBalance = recalculateThreePhaseBalance(ThreePhaseBalanceState()),
                )
                CalculatorMode.CONCRETE -> state.copy(
                    concrete = recalculateConcrete(ConcreteState()),
                )
                CalculatorMode.REBAR -> state.copy(
                    rebar = recalculateRebar(RebarState()),
                )
                CalculatorMode.TILE_ESTIMATE -> state.copy(
                    tileEstimate = recalculateTileEstimate(TileEstimateState()),
                )
                CalculatorMode.WALL_AREA -> state.copy(
                    wallArea = recalculateWallArea(WallAreaState()),
                )
                CalculatorMode.SLOPE_HEIGHT -> state.copy(
                    slopeHeight = recalculateSlopeHeight(SlopeHeightState()),
                )
                CalculatorMode.UNIT_CONVERTER -> state.copy(
                    unitConverter = recalculateUnitConverter(UnitConverterState()),
                )
            }
        }
    }

    // --- 1. Current & Breaker ---

    fun setThreePhase(isThreePhase: Boolean) {
        _uiState.update { state ->
            val updatedVoltage = toggleDefaultPhaseVoltage(
                currentVoltage = state.currentBreaker.voltageInput,
                isThreePhase = isThreePhase,
            )
            val updated = state.currentBreaker.copy(
                isThreePhase = isThreePhase,
                voltageInput = updatedVoltage,
            )
            state.copy(currentBreaker = recalculateCurrentBreaker(updated))
        }
    }

    fun setCopperConductor(isCopper: Boolean) {
        _uiState.update { state ->
            val updated = state.currentBreaker.copy(isCopper = isCopper)
            state.copy(currentBreaker = recalculateCurrentBreaker(updated))
        }
    }

    fun updatePowerKw(value: String) {
        _uiState.update { state ->
            val updated = state.currentBreaker.copy(powerKwInput = value)
            state.copy(currentBreaker = recalculateCurrentBreaker(updated))
        }
    }

    fun updateVoltage(value: String) {
        _uiState.update { state ->
            val updated = state.currentBreaker.copy(voltageInput = value)
            state.copy(currentBreaker = recalculateCurrentBreaker(updated))
        }
    }

    fun updatePowerFactor(value: String) {
        _uiState.update { state ->
            val updated = state.currentBreaker.copy(powerFactorInput = value)
            state.copy(currentBreaker = recalculateCurrentBreaker(updated))
        }
    }

    // --- 2. Voltage Drop ---

    fun setVoltageDropThreePhase(isThreePhase: Boolean) {
        _uiState.update { state ->
            val updatedVoltage = toggleDefaultPhaseVoltage(
                currentVoltage = state.voltageDrop.voltageInput,
                isThreePhase = isThreePhase,
            )
            val updated = state.voltageDrop.copy(
                isThreePhase = isThreePhase,
                voltageInput = updatedVoltage,
            )
            state.copy(voltageDrop = recalculateVoltageDrop(updated))
        }
    }

    fun setVoltageDropCopper(isCopper: Boolean) {
        _uiState.update { state ->
            val updated = state.voltageDrop.copy(isCopper = isCopper)
            state.copy(voltageDrop = recalculateVoltageDrop(updated))
        }
    }

    fun setVoltageDropLoopLength(isLoopLength: Boolean) {
        _uiState.update { state ->
            val updated = state.voltageDrop.copy(isLoopLength = isLoopLength)
            state.copy(voltageDrop = recalculateVoltageDrop(updated))
        }
    }

    fun updateVoltageDropCurrent(value: String) {
        _uiState.update { state ->
            val updated = state.voltageDrop.copy(currentAmpsInput = value)
            state.copy(voltageDrop = recalculateVoltageDrop(updated))
        }
    }

    fun updateVoltageDropLength(value: String) {
        _uiState.update { state ->
            val updated = state.voltageDrop.copy(lengthMetersInput = value)
            state.copy(voltageDrop = recalculateVoltageDrop(updated))
        }
    }

    fun updateVoltageDropSection(value: String) {
        _uiState.update { state ->
            val updated = state.voltageDrop.copy(sectionMm2Input = value)
            state.copy(voltageDrop = recalculateVoltageDrop(updated))
        }
    }

    fun updateVoltageDropVoltage(value: String) {
        _uiState.update { state ->
            val updated = state.voltageDrop.copy(voltageInput = value)
            state.copy(voltageDrop = recalculateVoltageDrop(updated))
        }
    }

    fun updateVoltageDropMaxDropPercent(value: String) {
        _uiState.update { state ->
            val updated = state.voltageDrop.copy(maxDropPercentInput = value)
            state.copy(voltageDrop = recalculateVoltageDrop(updated))
        }
    }

    // --- 3. Conduit Fill ---

    fun setConduitWireInputMode(mode: ConduitWireInputMode) {
        _uiState.update { state ->
            val current = state.conduitFill
            if (current.inputMode == mode) return@update state
            val updated = when (mode) {
                ConduitWireInputMode.AREA -> {
                    val d = current.wireDiameterMmInput.trim().toDoubleOrNull()
                    val convertedArea = if (d != null && d.isFinite() && d > 0.0) {
                        formatEngineeringDecimal(EngineeringCalculations.circleArea(d), 2)
                    } else {
                        current.wireAreaMm2Input
                    }
                    current.copy(inputMode = mode, wireAreaMm2Input = convertedArea)
                }
                ConduitWireInputMode.DIAMETER -> {
                    val area = current.wireAreaMm2Input.trim().toDoubleOrNull()
                    val convertedDiameter = if (area != null && area.isFinite() && area > 0.0) {
                        formatEngineeringDecimal(sqrt(4.0 * area / PI), 2)
                    } else {
                        current.wireDiameterMmInput
                    }
                    current.copy(inputMode = mode, wireDiameterMmInput = convertedDiameter)
                }
            }
            state.copy(conduitFill = recalculateConduitFill(updated))
        }
    }

    fun updateConduitDiameter(value: String) {
        _uiState.update { state ->
            val updated = state.conduitFill.copy(conduitDiameterMmInput = value)
            state.copy(conduitFill = recalculateConduitFill(updated))
        }
    }

    fun updateConduitWireDiameter(value: String) {
        _uiState.update { state ->
            val updated = state.conduitFill.copy(wireDiameterMmInput = value)
            state.copy(conduitFill = recalculateConduitFill(updated))
        }
    }

    fun updateConduitWireArea(value: String) {
        _uiState.update { state ->
            val updated = state.conduitFill.copy(wireAreaMm2Input = value)
            state.copy(conduitFill = recalculateConduitFill(updated))
        }
    }

    fun updateConduitWireCount(value: String) {
        _uiState.update { state ->
            val updated = state.conduitFill.copy(wireCountInput = value)
            state.copy(conduitFill = recalculateConduitFill(updated))
        }
    }

    // --- 4. Tray Fill ---

    fun updateTrayWidth(value: String) {
        _uiState.update { state ->
            val updated = state.trayFill.copy(trayWidthMmInput = value)
            state.copy(trayFill = recalculateTrayFill(updated))
        }
    }

    fun updateTrayHeight(value: String) {
        _uiState.update { state ->
            val updated = state.trayFill.copy(trayHeightMmInput = value)
            state.copy(trayFill = recalculateTrayFill(updated))
        }
    }

    fun selectTraySizePreset(size: TraySize) {
        _uiState.update { state ->
            val updated = state.trayFill.copy(
                trayWidthMmInput = formatEngineeringDecimal(size.width, 0),
                trayHeightMmInput = formatEngineeringDecimal(size.height, 0),
            )
            state.copy(trayFill = recalculateTrayFill(updated))
        }
    }

    fun addTrayCableGroup() {
        _uiState.update { state ->
            val current = state.trayFill
            val nextId = current.nextGroupId
            val newGroup = TrayCableGroup(
                id = nextId,
                diameterMmInput = "12",
                countInput = "4",
            )
            val updated = current.copy(
                cableGroups = current.cableGroups + newGroup,
                nextGroupId = nextId + 1L,
            )
            state.copy(trayFill = recalculateTrayFill(updated))
        }
    }

    fun removeTrayCableGroup(id: Long) {
        _uiState.update { state ->
            val current = state.trayFill
            if (current.cableGroups.size <= 1) return@update state
            val updated = current.copy(
                cableGroups = current.cableGroups.filterNot { it.id == id },
            )
            state.copy(trayFill = recalculateTrayFill(updated))
        }
    }

    fun updateTrayCableGroupDiameter(id: Long, value: String) {
        _uiState.update { state ->
            val updated = state.trayFill.copy(
                cableGroups = state.trayFill.cableGroups.map { group ->
                    if (group.id == id) group.copy(diameterMmInput = value) else group
                },
            )
            state.copy(trayFill = recalculateTrayFill(updated))
        }
    }

    fun updateTrayCableGroupCount(id: Long, value: String) {
        _uiState.update { state ->
            val updated = state.trayFill.copy(
                cableGroups = state.trayFill.cableGroups.map { group ->
                    if (group.id == id) group.copy(countInput = value) else group
                },
            )
            state.copy(trayFill = recalculateTrayFill(updated))
        }
    }

    // --- 5. Three-Phase Balance ---

    fun addThreePhaseCircuit(defaultPowerKw: String = "2.0") {
        _uiState.update { state ->
            val current = state.threePhaseBalance
            val nextId = current.nextCircuitId
            val newCircuit = ThreePhaseCircuitItem(
                id = nextId,
                label = "",
                powerKwInput = defaultPowerKw,
            )
            val updated = current.copy(
                circuits = current.circuits + newCircuit,
                nextCircuitId = nextId + 1L,
            )
            state.copy(threePhaseBalance = recalculateThreePhaseBalance(updated))
        }
    }

    fun removeThreePhaseCircuit(id: Long) {
        _uiState.update { state ->
            val current = state.threePhaseBalance
            if (current.circuits.size <= 1) return@update state
            val updated = current.copy(
                circuits = current.circuits.filterNot { it.id == id },
            )
            state.copy(threePhaseBalance = recalculateThreePhaseBalance(updated))
        }
    }

    fun updateThreePhaseCircuitLabel(id: Long, label: String) {
        _uiState.update { state ->
            val updated = state.threePhaseBalance.copy(
                circuits = state.threePhaseBalance.circuits.map { item ->
                    if (item.id == id) item.copy(label = label) else item
                },
            )
            state.copy(threePhaseBalance = updated)
        }
    }

    fun updateThreePhaseCircuitPower(id: Long, value: String) {
        _uiState.update { state ->
            val updated = state.threePhaseBalance.copy(
                circuits = state.threePhaseBalance.circuits.map { item ->
                    if (item.id == id) item.copy(powerKwInput = value) else item
                },
            )
            state.copy(threePhaseBalance = recalculateThreePhaseBalance(updated))
        }
    }

    // --- 6. Concrete ---

    fun selectConcreteGrade(grade: ConcreteGrade) {
        _uiState.update { state ->
            val updated = state.concrete.copy(grade = grade)
            state.copy(concrete = recalculateConcrete(updated))
        }
    }

    fun updateConcreteLength(value: String) {
        _uiState.update { state ->
            val updated = state.concrete.copy(lengthMetersInput = value)
            state.copy(concrete = recalculateConcrete(updated))
        }
    }

    fun updateConcreteWidth(value: String) {
        _uiState.update { state ->
            val updated = state.concrete.copy(widthMetersInput = value)
            state.copy(concrete = recalculateConcrete(updated))
        }
    }

    fun updateConcreteThicknessCm(value: String) {
        _uiState.update { state ->
            val updated = state.concrete.copy(thicknessCmInput = value)
            state.copy(concrete = recalculateConcrete(updated))
        }
    }

    fun updateConcreteWastePercent(value: String) {
        _uiState.update { state ->
            val updated = state.concrete.copy(wastePercentInput = value)
            state.copy(concrete = recalculateConcrete(updated))
        }
    }

    // --- 7. Rebar ---

    fun updateRebarDiameter(value: String) {
        _uiState.update { state ->
            val updated = state.rebar.copy(diameterMmInput = value)
            state.copy(rebar = recalculateRebar(updated))
        }
    }

    fun updateRebarLength(value: String) {
        _uiState.update { state ->
            val updated = state.rebar.copy(lengthMetersInput = value)
            state.copy(rebar = recalculateRebar(updated))
        }
    }

    fun updateRebarCount(value: String) {
        _uiState.update { state ->
            val updated = state.rebar.copy(barCountInput = value)
            state.copy(rebar = recalculateRebar(updated))
        }
    }

    fun updateRebarUnitPrice(value: String) {
        _uiState.update { state ->
            val updated = state.rebar.copy(unitPriceInput = value)
            state.copy(rebar = recalculateRebar(updated))
        }
    }

    // --- 8. Tile Estimate ---

    fun updateTileRoomLength(value: String) {
        _uiState.update { state ->
            val updated = state.tileEstimate.copy(roomLengthMetersInput = value)
            state.copy(tileEstimate = recalculateTileEstimate(updated))
        }
    }

    fun updateTileRoomWidth(value: String) {
        _uiState.update { state ->
            val updated = state.tileEstimate.copy(roomWidthMetersInput = value)
            state.copy(tileEstimate = recalculateTileEstimate(updated))
        }
    }

    fun updateTileLengthMm(value: String) {
        _uiState.update { state ->
            val updated = state.tileEstimate.copy(tileLengthMmInput = value)
            state.copy(tileEstimate = recalculateTileEstimate(updated))
        }
    }

    fun updateTileWidthMm(value: String) {
        _uiState.update { state ->
            val updated = state.tileEstimate.copy(tileWidthMmInput = value)
            state.copy(tileEstimate = recalculateTileEstimate(updated))
        }
    }

    fun selectTilePreset(lengthMm: Int, widthMm: Int) {
        _uiState.update { state ->
            val updated = state.tileEstimate.copy(
                tileLengthMmInput = lengthMm.toString(),
                tileWidthMmInput = widthMm.toString(),
            )
            state.copy(tileEstimate = recalculateTileEstimate(updated))
        }
    }

    fun updateTileWastePercent(value: String) {
        _uiState.update { state ->
            val updated = state.tileEstimate.copy(wastePercentInput = value)
            state.copy(tileEstimate = recalculateTileEstimate(updated))
        }
    }

    fun updateTilePiecesPerPackage(value: String) {
        _uiState.update { state ->
            val updated = state.tileEstimate.copy(piecesPerPackageInput = value)
            state.copy(tileEstimate = recalculateTileEstimate(updated))
        }
    }

    // --- 9. Wall Area ---

    fun updateWallLength(wallIndex: Int, value: String) {
        _uiState.update { state ->
            val current = state.wallArea
            val updated = when (wallIndex) {
                0 -> current.copy(wall1MetersInput = value)
                1 -> current.copy(wall2MetersInput = value)
                2 -> current.copy(wall3MetersInput = value)
                3 -> current.copy(wall4MetersInput = value)
                else -> current
            }
            state.copy(wallArea = recalculateWallArea(updated))
        }
    }

    fun updateWallHeight(value: String) {
        _uiState.update { state ->
            val updated = state.wallArea.copy(heightMetersInput = value)
            state.copy(wallArea = recalculateWallArea(updated))
        }
    }

    fun updateWallDoorDeduction(value: String) {
        _uiState.update { state ->
            val updated = state.wallArea.copy(doorDeductionM2Input = value)
            state.copy(wallArea = recalculateWallArea(updated))
        }
    }

    fun updateWallWindowDeduction(value: String) {
        _uiState.update { state ->
            val updated = state.wallArea.copy(windowDeductionM2Input = value)
            state.copy(wallArea = recalculateWallArea(updated))
        }
    }

    // --- 10. Slope & Height ---

    fun setSlopeMode(mode: SlopeCalculationMode) {
        _uiState.update { state ->
            val updated = state.slopeHeight.copy(mode = mode)
            state.copy(slopeHeight = recalculateSlopeHeight(updated))
        }
    }

    fun updateSlopeDistance(value: String) {
        _uiState.update { state ->
            val updated = state.slopeHeight.copy(distanceInput = value)
            state.copy(slopeHeight = recalculateSlopeHeight(updated))
        }
    }

    fun selectSlopeDistanceUnit(unit: SiteLengthUnit) {
        _uiState.update { state ->
            val updated = state.slopeHeight.copy(distanceUnit = unit)
            state.copy(slopeHeight = recalculateSlopeHeight(updated))
        }
    }

    fun updateSlopeValue(value: String) {
        _uiState.update { state ->
            val updated = state.slopeHeight.copy(slopeInput = value)
            state.copy(slopeHeight = recalculateSlopeHeight(updated))
        }
    }

    fun selectSlopeUnit(unit: SiteSlopeUnit) {
        _uiState.update { state ->
            val updated = state.slopeHeight.copy(slopeUnit = unit)
            state.copy(slopeHeight = recalculateSlopeHeight(updated))
        }
    }

    fun updateSlopeHeight(value: String) {
        _uiState.update { state ->
            val updated = state.slopeHeight.copy(heightInput = value)
            state.copy(slopeHeight = recalculateSlopeHeight(updated))
        }
    }

    fun selectSlopeHeightUnit(unit: SiteLengthUnit) {
        _uiState.update { state ->
            val updated = state.slopeHeight.copy(heightUnit = unit)
            state.copy(slopeHeight = recalculateSlopeHeight(updated))
        }
    }

    // --- 11. Unit Converter ---

    fun selectUnitCategory(category: UnitCategory) {
        _uiState.update { state ->
            val options = unitOptionsFor(category)
            val from = options.first()
            val to = options.getOrElse(1) { options.first() }
            val updated = state.unitConverter.copy(
                category = category,
                fromUnit = from,
                toUnit = to,
            )
            state.copy(unitConverter = recalculateUnitConverter(updated))
        }
    }

    fun updateUnitInput(value: String) {
        _uiState.update { state ->
            val updated = state.unitConverter.copy(inputText = value)
            state.copy(unitConverter = recalculateUnitConverter(updated))
        }
    }

    fun selectFromUnit(unit: UnitOption) {
        _uiState.update { state ->
            val updated = state.unitConverter.copy(fromUnit = unit)
            state.copy(unitConverter = recalculateUnitConverter(updated))
        }
    }

    fun selectToUnit(unit: UnitOption) {
        _uiState.update { state ->
            val updated = state.unitConverter.copy(toUnit = unit)
            state.copy(unitConverter = recalculateUnitConverter(updated))
        }
    }

    fun swapUnits() {
        _uiState.update { state ->
            val current = state.unitConverter
            val updated = current.copy(
                fromUnit = current.toUnit,
                toUnit = current.fromUnit,
            )
            state.copy(unitConverter = recalculateUnitConverter(updated))
        }
    }

    // --- Recalculation Engines ---

    private fun recalculateCurrentBreaker(input: CurrentBreakerState): CurrentBreakerState {
        val power = parseDoubleField(input.powerKwInput, "功率")
        val voltage = parseDoubleField(input.voltageInput, "电压")
        val powerFactor = parseDoubleField(input.powerFactorInput, "功率因数")
        return withAllParsed(
            power,
            voltage,
            powerFactor,
            onAbort = { err ->
                input.copy(
                    currentAmps = null,
                    recommendedBreakerAmps = null,
                    recommendedWireSectionMm2 = null,
                    error = err,
                )
            },
        ) {
            when (
                val result = EngineeringCalculations.circuitCurrentValidated(
                    powerKW = (power as ParsedField.Valid).value,
                    voltage = (voltage as ParsedField.Valid).value,
                    powerFactor = (powerFactor as ParsedField.Valid).value,
                    isThreePhase = input.isThreePhase,
                )
            ) {
                is CalcResult.Success -> {
                    val amps = result.value
                    input.copy(
                        currentAmps = amps,
                        recommendedBreakerAmps = EngineeringCalculations.recommendedBreaker(amps),
                        recommendedWireSectionMm2 = EngineeringCalculations.recommendedWireSectionByAmpacity(
                            current = amps,
                            isCopper = input.isCopper,
                        ),
                        error = null,
                    )
                }
                is CalcResult.Failure -> input.copy(
                    currentAmps = null,
                    recommendedBreakerAmps = null,
                    recommendedWireSectionMm2 = null,
                    error = result.error,
                )
            }
        }
    }

    private fun recalculateVoltageDrop(input: VoltageDropState): VoltageDropState {
        val currentField = parseDoubleField(input.currentAmpsInput, "电流")
        val lengthField = parseDoubleField(input.lengthMetersInput, "长度")
        val sectionField = parseDoubleField(input.sectionMm2Input, "截面积")
        val voltageField = parseDoubleField(input.voltageInput, "电压")
        val maxDropField = parseDoubleField(input.maxDropPercentInput, CalcFieldKeys.MAX_DROP_PERCENT)

        return withAllParsed(
            currentField,
            lengthField,
            sectionField,
            voltageField,
            maxDropField,
            onAbort = { err -> input.clearVoltageDropResults(error = err) },
        ) {
            val current = (currentField as ParsedField.Valid).value
            val length = (lengthField as ParsedField.Valid).value
            val section = (sectionField as ParsedField.Valid).value
            val voltage = (voltageField as ParsedField.Valid).value
            val maxDropRaw = (maxDropField as ParsedField.Valid).value

            val maxDropValidation = CalculationValidator.within(
                value = maxDropRaw,
                field = CalcFieldKeys.MAX_DROP_PERCENT,
                min = 0.0,
                max = 100.0,
                includeMin = false,
            )
            if (maxDropValidation is CalcResult.Failure) {
                return@withAllParsed input.clearVoltageDropResults(error = maxDropValidation.error)
            }
            val maxDropPercent = (maxDropValidation as CalcResult.Success).value
            val resistivity = if (input.isCopper) COPPER_RESISTIVITY else ALUMINUM_RESISTIVITY

            when (
                val result = EngineeringCalculations.voltageDropValidated(
                    current = current,
                    length = length,
                    section = section,
                    voltage = voltage,
                    isLoopLength = input.isLoopLength,
                    resistivity = resistivity,
                    isThreePhase = input.isThreePhase,
                )
            ) {
                is CalcResult.Success -> {
                    val metrics = result.value
                    val ampacity = EngineeringCalculations.ampacity(section = section, isCopper = input.isCopper)
                        .takeIf { it > 0.0 }
                    val recommended = EngineeringCalculations.recommendedWireSection(
                        current = current,
                        length = length,
                        voltage = voltage,
                        isLoopLength = input.isLoopLength,
                        isCopper = input.isCopper,
                        maxDropPercent = maxDropPercent,
                        isThreePhase = input.isThreePhase,
                    )
                    input.copy(
                        dropV = metrics.dropV,
                        dropPercent = metrics.dropPercent,
                        resistanceOhm = metrics.resistance,
                        endVoltageV = (voltage - metrics.dropV).coerceAtLeast(0.0),
                        sectionAmpacityAmps = ampacity,
                        recommendedSectionMm2 = recommended,
                        isWithinDropLimit = metrics.dropPercent <= maxDropPercent,
                        isWithinAmpacity = ampacity?.let { current <= it },
                        error = null,
                    )
                }
                is CalcResult.Failure -> input.clearVoltageDropResults(error = result.error)
            }
        }
    }

    private fun recalculateConduitFill(input: ConduitFillState): ConduitFillState {
        val conduitField = parseDoubleField(input.conduitDiameterMmInput, "线管内径")
        val countField = parseIntField(input.wireCountInput, "导线根数", max = COUNT_MAX)
        val wireField = when (input.inputMode) {
            ConduitWireInputMode.DIAMETER -> parseDoubleField(input.wireDiameterMmInput, "导线外径")
            ConduitWireInputMode.AREA -> parseDoubleField(input.wireAreaMm2Input, CalcFieldKeys.WIRE_AREA)
        }

        return withAllParsed(
            conduitField,
            wireField,
            countField,
            onAbort = { err -> input.clearConduitResults(error = err) },
        ) {
            val conduitDiameter = (conduitField as ParsedField.Valid).value
            val wireCount = (countField as ParsedField.Valid).value
            val wireInput = (wireField as ParsedField.Valid).value

            val effectiveWireDiameter: Double
            val singleWireArea: Double
            if (input.inputMode == ConduitWireInputMode.DIAMETER) {
                effectiveWireDiameter = wireInput
                singleWireArea = EngineeringCalculations.circleArea(wireInput)
            } else {
                val maxArea = EngineeringCalculations.circleArea(DIAMETER_MAX)
                val areaValidation = CalculationValidator.positive(
                    value = wireInput,
                    field = CalcFieldKeys.WIRE_AREA,
                    max = maxArea,
                )
                if (areaValidation is CalcResult.Failure) {
                    return@withAllParsed input.clearConduitResults(error = areaValidation.error)
                }
                singleWireArea = (areaValidation as CalcResult.Success).value
                effectiveWireDiameter = sqrt(4.0 * singleWireArea / PI)
            }

            when (
                val result = EngineeringCalculations.conduitFillRateValidated(
                    conduitInnerDiameter = conduitDiameter,
                    wireDiameter = effectiveWireDiameter,
                    wireCount = wireCount,
                )
            ) {
                is CalcResult.Success -> {
                    val fillRate = result.value
                    val recommended = EngineeringCalculations.recommendedConduitDiameter(
                        wireDiameter = effectiveWireDiameter,
                        wireCount = wireCount,
                        maxFill = MAX_FILL_RATIO,
                    )
                    input.copy(
                        fillRatePercent = fillRate * 100.0,
                        isCompliant = fillRate <= MAX_FILL_RATIO,
                        conduitAreaMm2 = EngineeringCalculations.circleArea(conduitDiameter),
                        totalWireAreaMm2 = singleWireArea * wireCount.toDouble(),
                        recommendedDiameterMm = recommended,
                        error = null,
                    )
                }
                is CalcResult.Failure -> input.clearConduitResults(error = result.error)
            }
        }
    }

    private fun recalculateTrayFill(input: TrayFillState): TrayFillState {
        val widthField = parseDoubleField(input.trayWidthMmInput, "桥架宽度")
        val heightField = parseDoubleField(input.trayHeightMmInput, "桥架高度")

        var hasBlankGroup = false
        var firstGroupError: CalcError? = null
        val evaluatedGroups = input.cableGroups.map { group ->
            val diameterField = parseDoubleField(group.diameterMmInput, "电缆外径")
            val countField = parseIntField(group.countInput, "电缆根数", max = COUNT_MAX)
            val syntaxError = listOf(diameterField, countField)
                .filterIsInstance<ParsedField.Invalid>()
                .firstOrNull()?.error
            if (syntaxError != null) {
                if (firstGroupError == null) firstGroupError = syntaxError
                group.copy(computedAreaMm2 = null, error = syntaxError)
            } else if (diameterField is ParsedField.Blank || countField is ParsedField.Blank) {
                hasBlankGroup = true
                group.copy(computedAreaMm2 = null, error = null)
            } else {
                when (
                    val areaResult = EngineeringCalculations.cableAreaValidated(
                        diameter = (diameterField as ParsedField.Valid).value,
                        count = (countField as ParsedField.Valid).value,
                    )
                ) {
                    is CalcResult.Success -> group.copy(computedAreaMm2 = areaResult.value, error = null)
                    is CalcResult.Failure -> {
                        if (firstGroupError == null) firstGroupError = areaResult.error
                        group.copy(computedAreaMm2 = null, error = areaResult.error)
                    }
                }
            }
        }

        val traySyntaxError = listOf(widthField, heightField)
            .filterIsInstance<ParsedField.Invalid>()
            .firstOrNull()?.error
        val error = traySyntaxError ?: firstGroupError
        if (error != null) {
            return input.copy(
                cableGroups = evaluatedGroups,
                fillRatePercent = null,
                isCompliant = null,
                trayAreaMm2 = null,
                totalCableAreaMm2 = null,
                recommendedTraySize = null,
                error = error,
            )
        }

        if (widthField is ParsedField.Blank || heightField is ParsedField.Blank || hasBlankGroup) {
            return input.copy(
                cableGroups = evaluatedGroups,
                fillRatePercent = null,
                isCompliant = null,
                trayAreaMm2 = null,
                totalCableAreaMm2 = null,
                recommendedTraySize = null,
                error = null,
            )
        }

        val width = (widthField as ParsedField.Valid).value
        val height = (heightField as ParsedField.Valid).value
        val totalCableArea = evaluatedGroups.sumOf { it.computedAreaMm2 ?: 0.0 }

        return when (
            val fillResult = EngineeringCalculations.trayFillRateValidated(
                width = width,
                height = height,
                cableArea = totalCableArea,
            )
        ) {
            is CalcResult.Success -> {
                val fillRate = fillResult.value
                input.copy(
                    cableGroups = evaluatedGroups,
                    fillRatePercent = fillRate * 100.0,
                    isCompliant = fillRate <= MAX_FILL_RATIO,
                    trayAreaMm2 = width * height,
                    totalCableAreaMm2 = totalCableArea,
                    recommendedTraySize = EngineeringCalculations.recommendedTraySize(
                        cableArea = totalCableArea,
                        maxFill = MAX_FILL_RATIO,
                    ),
                    error = null,
                )
            }
            is CalcResult.Failure -> input.copy(
                cableGroups = evaluatedGroups,
                fillRatePercent = null,
                isCompliant = null,
                trayAreaMm2 = null,
                totalCableAreaMm2 = null,
                recommendedTraySize = null,
                error = fillResult.error,
            )
        }
    }

    private fun recalculateThreePhaseBalance(input: ThreePhaseBalanceState): ThreePhaseBalanceState {
        if (input.circuits.isEmpty()) {
            return input.copy(
                phaseTotalsKw = emptyList(),
                totalLoadKw = null,
                imbalancePercent = null,
                isBalanced = null,
                error = null,
            )
        }

        val parsedFields = input.circuits.map { item ->
            parseDoubleField(item.powerKwInput, CalcFieldKeys.CIRCUIT_LOAD)
        }
        val firstInvalid = parsedFields.filterIsInstance<ParsedField.Invalid>().firstOrNull()?.error
        if (firstInvalid != null) {
            return input.clearThreePhaseResults(error = firstInvalid)
        }
        if (parsedFields.any { it is ParsedField.Blank }) {
            return input.clearThreePhaseResults(error = null)
        }

        val validatedLoads = mutableListOf<Double>()
        for (field in parsedFields) {
            val raw = (field as ParsedField.Valid).value
            when (
                val check = CalculationValidator.positive(
                    value = raw,
                    field = CalcFieldKeys.CIRCUIT_LOAD,
                    max = POWER_KW_MAX,
                )
            ) {
                is CalcResult.Success -> validatedLoads += check.value
                is CalcResult.Failure -> return input.clearThreePhaseResults(error = check.error)
            }
        }

        val assignments = EngineeringCalculations.assignThreePhases(validatedLoads)
        val totals = EngineeringCalculations.phaseTotals(validatedLoads, assignments)
        val imbalance = EngineeringCalculations.threePhaseImbalancePercent(totals)

        return input.copy(
            circuits = input.circuits.mapIndexed { index, item ->
                item.copy(assignedPhase = assignments.getOrNull(index))
            },
            phaseTotalsKw = totals,
            totalLoadKw = totals.sum(),
            imbalancePercent = imbalance,
            isBalanced = imbalance <= THREE_PHASE_IMBALANCE_LIMIT_PERCENT,
            error = null,
        )
    }

    private fun recalculateConcrete(input: ConcreteState): ConcreteState {
        val lengthField = parseDoubleField(input.lengthMetersInput, CivilCalcFields.LENGTH)
        val widthField = parseDoubleField(input.widthMetersInput, CivilCalcFields.WIDTH)
        val thicknessField = parseDoubleField(input.thicknessCmInput, CivilCalcFields.THICKNESS_CM)
        val wasteField = parseDoubleField(input.wastePercentInput, CivilCalcFields.WASTE_PERCENT)

        return withAllParsed(
            lengthField,
            widthField,
            thicknessField,
            wasteField,
            onAbort = { err -> input.copy(metrics = null, error = err) },
        ) {
            when (
                val result = CivilCalculations.concreteEstimateValidated(
                    lengthMeters = (lengthField as ParsedField.Valid).value,
                    widthMeters = (widthField as ParsedField.Valid).value,
                    thicknessCm = (thicknessField as ParsedField.Valid).value,
                    wastePercent = (wasteField as ParsedField.Valid).value,
                    grade = input.grade,
                )
            ) {
                is CalcResult.Success -> input.copy(metrics = result.value, error = null)
                is CalcResult.Failure -> input.copy(metrics = null, error = result.error)
            }
        }
    }

    private fun recalculateRebar(input: RebarState): RebarState {
        val diameterField = parseDoubleField(input.diameterMmInput, CivilCalcFields.DIAMETER_MM)
        val lengthField = parseDoubleField(input.lengthMetersInput, CivilCalcFields.LENGTH)
        val countField = parseIntField(input.barCountInput, CivilCalcFields.BAR_COUNT, max = COUNT_MAX)
        val priceField = parseOptionalDoubleField(input.unitPriceInput, CivilCalcFields.UNIT_PRICE)

        return withAllParsed(
            diameterField,
            lengthField,
            countField,
            priceField,
            onAbort = { err -> input.copy(metrics = null, error = err) },
        ) {
            when (
                val result = CivilCalculations.rebarEstimateValidated(
                    diameterMm = (diameterField as ParsedField.Valid).value,
                    lengthMeters = (lengthField as ParsedField.Valid).value,
                    count = (countField as ParsedField.Valid).value,
                    unitPricePerKg = (priceField as ParsedField.Valid).value,
                )
            ) {
                is CalcResult.Success -> input.copy(metrics = result.value, error = null)
                is CalcResult.Failure -> input.copy(metrics = null, error = result.error)
            }
        }
    }

    private fun recalculateTileEstimate(input: TileEstimateState): TileEstimateState {
        val roomLengthField = parseDoubleField(input.roomLengthMetersInput, CalcFieldKeys.ROOM_LENGTH)
        val roomWidthField = parseDoubleField(input.roomWidthMetersInput, CalcFieldKeys.ROOM_WIDTH)
        val tileLengthField = parseDoubleField(input.tileLengthMmInput, CalcFieldKeys.TILE_LENGTH)
        val tileWidthField = parseDoubleField(input.tileWidthMmInput, CalcFieldKeys.TILE_WIDTH)
        val wasteField = parseDoubleField(input.wastePercentInput, CivilCalcFields.WASTE_PERCENT)
        val piecesField = parseIntField(input.piecesPerPackageInput, CalcFieldKeys.PIECES_PER_PACKAGE, max = 1_000)

        return withAllParsed(
            roomLengthField,
            roomWidthField,
            tileLengthField,
            tileWidthField,
            wasteField,
            piecesField,
            onAbort = { err -> input.copy(metrics = null, error = err) },
        ) {
            val roomLength = (roomLengthField as ParsedField.Valid).value
            val roomWidth = (roomWidthField as ParsedField.Valid).value
            val tileLength = (tileLengthField as ParsedField.Valid).value
            val tileWidth = (tileWidthField as ParsedField.Valid).value
            val waste = (wasteField as ParsedField.Valid).value
            val piecesPerPkg = (piecesField as ParsedField.Valid).value

            val validationError = listOf(
                CalculationValidator.positive(roomLength, CalcFieldKeys.ROOM_LENGTH, max = 10_000.0),
                CalculationValidator.positive(roomWidth, CalcFieldKeys.ROOM_WIDTH, max = 10_000.0),
                CalculationValidator.positive(tileLength, CalcFieldKeys.TILE_LENGTH, max = 10_000.0),
                CalculationValidator.positive(tileWidth, CalcFieldKeys.TILE_WIDTH, max = 10_000.0),
                CalculationValidator.within(waste, CivilCalcFields.WASTE_PERCENT, min = 0.0, max = 50.0),
                CalculationValidator.positiveCount(piecesPerPkg, CalcFieldKeys.PIECES_PER_PACKAGE, max = 1_000),
            ).filterIsInstance<CalcResult.Failure>().firstOrNull()?.error

            if (validationError != null) {
                return@withAllParsed input.copy(metrics = null, error = validationError)
            }

            val roomLengthBd = input.roomLengthMetersInput.toSafeBigDecimal(roomLength)
            val roomWidthBd = input.roomWidthMetersInput.toSafeBigDecimal(roomWidth)
            val tileLengthBd = input.tileLengthMmInput.toSafeBigDecimal(tileLength)
            val tileWidthBd = input.tileWidthMmInput.toSafeBigDecimal(tileWidth)
            val wasteBd = input.wastePercentInput.toSafeBigDecimal(waste)

            val metrics = EngineeringCalculations.tileEstimate(
                roomLengthMeters = roomLengthBd,
                roomWidthMeters = roomWidthBd,
                tileLengthMillimeters = tileLengthBd,
                tileWidthMillimeters = tileWidthBd,
                wastePercent = wasteBd,
                piecesPerPackage = piecesPerPkg,
            ) ?: return@withAllParsed input.copy(
                metrics = null,
                error = CalcError.OutOfRange(CalcFieldKeys.ROOM_LENGTH, min = 0.01, max = 10_000.0),
            )

            input.copy(metrics = metrics, error = null)
        }
    }

    private fun recalculateWallArea(input: WallAreaState): WallAreaState {
        val rawWalls = listOf(
            input.wall1MetersInput,
            input.wall2MetersInput,
            input.wall3MetersInput,
            input.wall4MetersInput,
        )
        val wallFields = rawWalls.map { parseOptionalDoubleField(it, CivilCalcFields.WALL_LENGTH) }
        val heightField = parseDoubleField(input.heightMetersInput, CivilCalcFields.HEIGHT)
        val doorField = parseOptionalDoubleField(input.doorDeductionM2Input, CivilCalcFields.DOOR_DEDUCTION)
        val windowField = parseOptionalDoubleField(input.windowDeductionM2Input, CivilCalcFields.WINDOW_DEDUCTION)

        val syntaxError = (wallFields + listOf(heightField, doorField, windowField))
            .filterIsInstance<ParsedField.Invalid>()
            .firstOrNull()?.error
        if (syntaxError != null) {
            return input.copy(metrics = null, error = syntaxError)
        }

        val allWallsBlank = rawWalls.all { it.isBlank() }
        if (allWallsBlank || heightField is ParsedField.Blank) {
            return input.copy(metrics = null, error = null)
        }

        val walls = wallFields.map { field ->
            (field as ParsedField.Valid).value ?: 0.0
        }
        val height = (heightField as ParsedField.Valid).value
        val doorDeduction = (doorField as ParsedField.Valid).value ?: 0.0
        val windowDeduction = (windowField as ParsedField.Valid).value ?: 0.0

        return when (
            val result = CivilCalculations.wallAreaValidated(
                walls = walls,
                heightMeters = height,
                doorDeductionM2 = doorDeduction,
                windowDeductionM2 = windowDeduction,
            )
        ) {
            is CalcResult.Success -> input.copy(metrics = result.value, error = null)
            is CalcResult.Failure -> input.copy(metrics = null, error = result.error)
        }
    }

    private fun recalculateSlopeHeight(input: SlopeHeightState): SlopeHeightState {
        val distanceField = parseDoubleField(input.distanceInput, "水平距离")
        val targetField = when (input.mode) {
            SlopeCalculationMode.SLOPE_TO_HEIGHT -> {
                val fieldName = if (input.slopeUnit == SiteSlopeUnit.RATIO) "坡比" else "坡度"
                parseDoubleField(input.slopeInput, fieldName)
            }
            SlopeCalculationMode.HEIGHT_TO_SLOPE -> {
                parseDoubleField(input.heightInput, "高差")
            }
        }

        return withAllParsed(
            distanceField,
            targetField,
            onAbort = { err -> input.copy(metrics = null, error = err) },
        ) {
            val distance = (distanceField as ParsedField.Valid).value
            val target = (targetField as ParsedField.Valid).value

            val result = when (input.mode) {
                SlopeCalculationMode.SLOPE_TO_HEIGHT -> SlopeHeightCalculation.fromSlope(
                    horizontalDistance = distance,
                    distanceUnit = input.distanceUnit,
                    slope = target,
                    slopeUnit = input.slopeUnit,
                )
                SlopeCalculationMode.HEIGHT_TO_SLOPE -> SlopeHeightCalculation.fromHeight(
                    horizontalDistance = distance,
                    distanceUnit = input.distanceUnit,
                    height = target,
                    heightUnit = input.heightUnit,
                )
            }

            when (result) {
                is CalcResult.Success -> input.copy(metrics = result.value, error = null)
                is CalcResult.Failure -> input.copy(metrics = null, error = result.error)
            }
        }
    }

    private fun recalculateUnitConverter(input: UnitConverterState): UnitConverterState {
        val valueField = parseDoubleField(input.inputText, "换算数值")
        when (valueField) {
            is ParsedField.Invalid -> return input.copy(convertedValue = null, error = valueField.error)
            is ParsedField.Blank -> return input.copy(convertedValue = null, error = null)
            is ParsedField.Valid -> Unit
        }
        return when (
            val result = EngineeringCalculations.unitConvertValidated(
                value = valueField.value,
                fromFactor = input.fromUnit.factorToBase,
                toFactor = input.toUnit.factorToBase,
            )
        ) {
            is CalcResult.Success -> input.copy(convertedValue = result.value, error = null)
            is CalcResult.Failure -> input.copy(convertedValue = null, error = result.error)
        }
    }

    private fun toggleDefaultPhaseVoltage(currentVoltage: String, isThreePhase: Boolean): String {
        val trimmed = currentVoltage.trim()
        return when {
            isThreePhase && trimmed == "220" -> "380"
            !isThreePhase && trimmed == "380" -> "220"
            else -> currentVoltage
        }
    }

    private fun parseDoubleField(raw: String, field: String): ParsedField<Double> {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return ParsedField.Blank
        val parsed = trimmed.toDoubleOrNull()
            ?: return ParsedField.Invalid(CalcError.InvalidNumber(field))
        if (!parsed.isFinite()) {
            return ParsedField.Invalid(CalcError.NotFinite(field))
        }
        return ParsedField.Valid(parsed)
    }

    private fun parseOptionalDoubleField(raw: String, field: String): ParsedField<Double?> {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return ParsedField.Valid(null)
        val parsed = trimmed.toDoubleOrNull()
            ?: return ParsedField.Invalid(CalcError.InvalidNumber(field))
        if (!parsed.isFinite()) {
            return ParsedField.Invalid(CalcError.NotFinite(field))
        }
        return ParsedField.Valid(parsed)
    }

    private fun parseIntField(raw: String, field: String, max: Int): ParsedField<Int> {
        val trimmed = raw.trim()
        if (trimmed.isEmpty()) return ParsedField.Blank
        trimmed.toIntOrNull()?.let { return ParsedField.Valid(it) }
        trimmed.toLongOrNull()?.let {
            return ParsedField.Invalid(CalcError.CountOutOfRange(field = field, min = 1, max = max))
        }
        return ParsedField.Invalid(CalcError.InvalidNumber(field))
    }

    private inline fun <T> withAllParsed(
        vararg fields: ParsedField<*>,
        onAbort: (CalcError?) -> T,
        onValid: () -> T,
    ): T {
        val invalid = fields.filterIsInstance<ParsedField.Invalid>().firstOrNull()
        if (invalid != null) return onAbort(invalid.error)
        if (fields.any { it is ParsedField.Blank }) return onAbort(null)
        return onValid()
    }

    private sealed interface ParsedField<out T> {
        data object Blank : ParsedField<Nothing>
        data class Valid<T>(val value: T) : ParsedField<T>
        data class Invalid(val error: CalcError) : ParsedField<Nothing>
    }

    private fun String.toSafeBigDecimal(fallback: Double): BigDecimal =
        trim().toBigDecimalOrNull() ?: BigDecimal.valueOf(fallback)

    private fun VoltageDropState.clearVoltageDropResults(error: CalcError?): VoltageDropState = copy(
        dropV = null,
        dropPercent = null,
        resistanceOhm = null,
        endVoltageV = null,
        sectionAmpacityAmps = null,
        recommendedSectionMm2 = null,
        isWithinDropLimit = null,
        isWithinAmpacity = null,
        error = error,
    )

    private fun ConduitFillState.clearConduitResults(error: CalcError?): ConduitFillState = copy(
        fillRatePercent = null,
        isCompliant = null,
        conduitAreaMm2 = null,
        totalWireAreaMm2 = null,
        recommendedDiameterMm = null,
        error = error,
    )

    private fun ThreePhaseBalanceState.clearThreePhaseResults(error: CalcError?): ThreePhaseBalanceState = copy(
        circuits = circuits.map { it.copy(assignedPhase = null) },
        phaseTotalsKw = emptyList(),
        totalLoadKw = null,
        imbalancePercent = null,
        isBalanced = null,
        error = error,
    )

    companion object {
        private const val COPPER_RESISTIVITY = 0.0175
        private const val ALUMINUM_RESISTIVITY = 0.0283
        private const val MAX_FILL_RATIO = 0.4
        private const val THREE_PHASE_IMBALANCE_LIMIT_PERCENT = 15.0
        private const val COUNT_MAX = 100_000
        private const val DIAMETER_MAX = 10_000.0
        private const val POWER_KW_MAX = 5_000_000.0

        fun factory(historyRecordRepository: HistoryRecordRepository): ViewModelProvider.Factory =
            object : ViewModelProvider.Factory {
                @Suppress("UNCHECKED_CAST")
                override fun <T : ViewModel> create(modelClass: Class<T>): T {
                    require(modelClass.isAssignableFrom(CalculatorsViewModel::class.java))
                    return CalculatorsViewModel(historyRecordRepository = historyRecordRepository) as T
                }
            }
    }
}

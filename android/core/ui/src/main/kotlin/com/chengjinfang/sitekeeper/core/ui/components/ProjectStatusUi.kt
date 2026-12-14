package com.chengjinfang.sitekeeper.core.ui.components

import androidx.annotation.StringRes
import com.chengjinfang.sitekeeper.core.model.ProjectStatus
import com.chengjinfang.sitekeeper.core.ui.R

private val statusLabelMap: Map<ProjectStatus, Int> = mapOf(
    ProjectStatus.ACTIVE to R.string.core_ui_status_active,
    ProjectStatus.PAUSED to R.string.core_ui_status_paused,
    ProjectStatus.COMPLETED to R.string.core_ui_status_completed,
    ProjectStatus.SETTLED to R.string.core_ui_status_settled,
    ProjectStatus.ARCHIVED to R.string.core_ui_status_archived,
)

private val statusToneMap: Map<ProjectStatus, StatusTone> = mapOf(
    ProjectStatus.ACTIVE to StatusTone.SUCCESS,
    ProjectStatus.PAUSED to StatusTone.WARNING,
    ProjectStatus.COMPLETED to StatusTone.INFO,
    ProjectStatus.SETTLED to StatusTone.INFO,
    ProjectStatus.ARCHIVED to StatusTone.NEUTRAL,
)

@StringRes
fun ProjectStatus.labelRes(): Int = statusLabelMap[this] ?: R.string.core_ui_status_active

fun ProjectStatus.statusTone(): StatusTone = statusToneMap[this] ?: StatusTone.NEUTRAL

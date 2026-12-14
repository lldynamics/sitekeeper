package com.chengjinfang.sitekeeper.core.ui.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import com.chengjinfang.sitekeeper.core.datastore.AppAppearanceMode

@Immutable
data class SitekeeperSemanticColors(
    val success: Color,
    val successContainer: Color,
    val onSuccessContainer: Color,
    val warning: Color,
    val warningContainer: Color,
    val onWarningContainer: Color,
    val info: Color,
    val infoContainer: Color,
    val onInfoContainer: Color,
)

private val LightSemanticColors = SitekeeperSemanticColors(
    success = SuccessLight,
    successContainer = SuccessContainerLight,
    onSuccessContainer = OnSuccessContainerLight,
    warning = WarningLight,
    warningContainer = WarningContainerLight,
    onWarningContainer = OnWarningContainerLight,
    info = InfoLight,
    infoContainer = InfoContainerLight,
    onInfoContainer = OnInfoContainerLight,
)

private val DarkSemanticColors = SitekeeperSemanticColors(
    success = SuccessDark,
    successContainer = SuccessContainerDark,
    onSuccessContainer = OnSuccessContainerDark,
    warning = WarningDark,
    warningContainer = WarningContainerDark,
    onWarningContainer = OnWarningContainerDark,
    info = InfoDark,
    infoContainer = InfoContainerDark,
    onInfoContainer = OnInfoContainerDark,
)

val LocalSitekeeperSemanticColors = staticCompositionLocalOf { LightSemanticColors }

private val LightColorScheme = lightColorScheme(
    primary = JiangnanPrimaryLight,
    onPrimary = JiangnanOnPrimaryLight,
    primaryContainer = JiangnanPrimaryContainerLight,
    onPrimaryContainer = JiangnanOnPrimaryContainerLight,
    secondary = JiangnanSecondaryLight,
    onSecondary = JiangnanOnSecondaryLight,
    secondaryContainer = JiangnanSecondaryContainerLight,
    onSecondaryContainer = JiangnanOnSecondaryContainerLight,
    tertiary = JiangnanTertiaryLight,
    onTertiary = JiangnanOnTertiaryLight,
    tertiaryContainer = JiangnanTertiaryContainerLight,
    onTertiaryContainer = JiangnanOnTertiaryContainerLight,
    error = JiangnanErrorLight,
    onError = JiangnanOnErrorLight,
    errorContainer = JiangnanErrorContainerLight,
    onErrorContainer = JiangnanOnErrorContainerLight,
    background = JiangnanBackgroundLight,
    onBackground = JiangnanOnBackgroundLight,
    surface = JiangnanSurfaceLight,
    onSurface = JiangnanOnSurfaceLight,
    surfaceVariant = JiangnanSurfaceVariantLight,
    onSurfaceVariant = JiangnanOnSurfaceVariantLight,
    surfaceContainerLowest = JiangnanSurfaceContainerLowestLight,
    surfaceContainerLow = JiangnanSurfaceContainerLowLight,
    surfaceContainer = JiangnanSurfaceContainerLight,
    surfaceContainerHigh = JiangnanSurfaceContainerHighLight,
    surfaceContainerHighest = JiangnanSurfaceContainerHighestLight,
    outline = JiangnanOutlineLight,
    outlineVariant = JiangnanOutlineVariantLight,
)

private val DarkColorScheme = darkColorScheme(
    primary = JiangnanPrimaryDark,
    onPrimary = JiangnanOnPrimaryDark,
    primaryContainer = JiangnanPrimaryContainerDark,
    onPrimaryContainer = JiangnanOnPrimaryContainerDark,
    secondary = JiangnanSecondaryDark,
    onSecondary = JiangnanOnSecondaryDark,
    secondaryContainer = JiangnanSecondaryContainerDark,
    onSecondaryContainer = JiangnanOnSecondaryContainerDark,
    tertiary = JiangnanTertiaryDark,
    onTertiary = JiangnanOnTertiaryDark,
    tertiaryContainer = JiangnanTertiaryContainerDark,
    onTertiaryContainer = JiangnanOnTertiaryContainerDark,
    error = JiangnanErrorDark,
    onError = JiangnanOnErrorDark,
    errorContainer = JiangnanErrorContainerDark,
    onErrorContainer = JiangnanOnErrorContainerDark,
    background = JiangnanBackgroundDark,
    onBackground = JiangnanOnBackgroundDark,
    surface = JiangnanSurfaceDark,
    onSurface = JiangnanOnSurfaceDark,
    surfaceVariant = JiangnanSurfaceVariantDark,
    onSurfaceVariant = JiangnanOnSurfaceVariantDark,
    surfaceContainerLowest = JiangnanSurfaceContainerLowestDark,
    surfaceContainerLow = JiangnanSurfaceContainerLowDark,
    surfaceContainer = JiangnanSurfaceContainerDark,
    surfaceContainerHigh = JiangnanSurfaceContainerHighDark,
    surfaceContainerHighest = JiangnanSurfaceContainerHighestDark,
    outline = JiangnanOutlineDark,
    outlineVariant = JiangnanOutlineVariantDark,
)

/**
 * Material 3 theme inspired by Jiangnan Spring, honoring [AppAppearanceMode].
 */
@Composable
fun SitekeeperTheme(
    appearanceMode: AppAppearanceMode = AppAppearanceMode.SYSTEM,
    content: @Composable () -> Unit,
) {
    val isDark = when (appearanceMode) {
        AppAppearanceMode.SYSTEM -> isSystemInDarkTheme()
        AppAppearanceMode.LIGHT -> false
        AppAppearanceMode.DARK -> true
    }
    val colorScheme = if (isDark) DarkColorScheme else LightColorScheme
    val semanticColors = if (isDark) DarkSemanticColors else LightSemanticColors

    CompositionLocalProvider(LocalSitekeeperSemanticColors provides semanticColors) {
        MaterialTheme(
            colorScheme = colorScheme,
            typography = SitekeeperTypography,
            content = content,
        )
    }
}

object SitekeeperThemeExtras {
    val semanticColors: SitekeeperSemanticColors
        @Composable get() = LocalSitekeeperSemanticColors.current
}

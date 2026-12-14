package com.chengjinfang.sitekeeper

import android.graphics.Color as AndroidColor
import android.os.Bundle
import androidx.activity.SystemBarStyle
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.appcompat.app.AppCompatActivity
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import com.chengjinfang.sitekeeper.core.datastore.AppAppearanceMode
import com.chengjinfang.sitekeeper.core.ui.theme.SitekeeperTheme

class MainActivity : AppCompatActivity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        enableEdgeToEdge()
        super.onCreate(savedInstanceState)

        val sitekeeper = application as SitekeeperApplication
        val container = sitekeeper.container

        setContent {
            val recovery by container.startupRecovery.collectAsStateWithLifecycle()
            val preferences by container.userPreferencesRepository.preferences
                .collectAsStateWithLifecycle(initialValue = null)
            val appearanceMode = preferences?.appearance ?: AppAppearanceMode.SYSTEM
            val isDarkTheme = when (appearanceMode) {
                AppAppearanceMode.SYSTEM -> isSystemInDarkTheme()
                AppAppearanceMode.LIGHT -> false
                AppAppearanceMode.DARK -> true
            }

            LaunchedEffect(isDarkTheme) {
                if (isDarkTheme) {
                    enableEdgeToEdge(
                        statusBarStyle = SystemBarStyle.dark(AndroidColor.TRANSPARENT),
                        navigationBarStyle = SystemBarStyle.dark(AndroidColor.TRANSPARENT),
                    )
                } else {
                    enableEdgeToEdge(
                        statusBarStyle = SystemBarStyle.light(
                            AndroidColor.TRANSPARENT,
                            AndroidColor.TRANSPARENT,
                        ),
                        navigationBarStyle = SystemBarStyle.light(
                            AndroidColor.TRANSPARENT,
                            AndroidColor.TRANSPARENT,
                        ),
                    )
                }
            }

            val workspaceState = rememberSaveableStateHolder()
            SitekeeperTheme(appearanceMode = appearanceMode) {
                when (recovery) {
                    StartupRecovery.READY -> workspaceState.SaveableStateProvider("workspace") {
                        SitekeeperNavHost(container = container)
                    }
                    StartupRecovery.PREPARING -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        Column(
                            modifier = Modifier.padding(32.dp),
                            verticalArrangement = Arrangement.spacedBy(16.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            CircularProgressIndicator()
                            Text(stringResource(R.string.restore_preparing))
                            Button(onClick = container::cancelRestorePreparation) {
                                Text(stringResource(android.R.string.cancel))
                            }
                        }
                    }
                    StartupRecovery.CHECKING, StartupRecovery.APPLYING -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator()
                    }
                    StartupRecovery.REQUIRED -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        Column(
                            modifier = Modifier.padding(32.dp),
                            verticalArrangement = Arrangement.spacedBy(16.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                        ) {
                            Text(stringResource(R.string.restore_recovery_required))
                            Button(onClick = sitekeeper::retryRestoreRecovery) {
                                Text(stringResource(R.string.restore_recovery_retry))
                            }
                        }
                    }
                }
            }
        }
    }
}

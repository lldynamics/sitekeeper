package com.chengjinfang.sitekeeper

import android.app.Application
import android.util.Log
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch

class SitekeeperApplication : Application() {
    lateinit var container: AppContainer
        private set

    private val appScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    override fun onCreate() {
        super.onCreate()
        container = AppContainer(this)
        recover()
    }

    fun retryRestoreRecovery() {
        if (container.beginRecoveryRetry()) recover()
    }

    private fun recover() {
        appScope.launch {
            try {
                container.recoverInterruptedRestoreIfNeeded()
                container.markRecoveryReady()
            } catch (error: CancellationException) {
                throw error
            } catch (error: Exception) {
                Log.e("Sitekeeper", "Restore recovery requires attention", error)
                container.requireRestoreRecovery()
            }
        }
    }
}

package com.chengjinfang.sitekeeper.core.datastore

import android.content.Context
import androidx.test.core.app.ApplicationProvider
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner

@RunWith(RobolectricTestRunner::class)
class UserPreferencesRepositoryTest {

    @Test
    fun defaultsAndUpdatesLanguageAndAppearance() = runTest {
        val context = ApplicationProvider.getApplicationContext<Context>()
        val repository = UserPreferencesRepository(context)

        val initial = repository.preferences.first()
        assertEquals(AppLanguage.CHINESE, initial.language)
        assertEquals(AppAppearanceMode.SYSTEM, initial.appearance)

        repository.setLanguage(AppLanguage.ENGLISH)
        repository.setAppearance(AppAppearanceMode.DARK)

        val updated = repository.preferences.first()
        assertEquals(AppLanguage.ENGLISH, updated.language)
        assertEquals(AppAppearanceMode.DARK, updated.appearance)
    }
}

package com.chengjinfang.sitekeeper.core.datastore

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.core.handlers.ReplaceFileCorruptionHandler
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.emptyPreferences
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import java.io.IOException
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.catch
import kotlinx.coroutines.flow.map

private val Context.sitekeeperPreferencesDataStore: DataStore<Preferences> by preferencesDataStore(
    name = "sitekeeper_user_preferences",
    corruptionHandler = ReplaceFileCorruptionHandler { emptyPreferences() },
)

enum class AppLanguage(val tag: String) {
    CHINESE("zh-Hans"),
    ENGLISH("en");

    companion object {
        fun fromTagOrDefault(tag: String?): AppLanguage =
            entries.firstOrNull { it.tag == tag } ?: CHINESE
    }
}

enum class AppAppearanceMode(val rawValue: String) {
    SYSTEM("system"),
    LIGHT("light"),
    DARK("dark");

    companion object {
        fun fromRawOrDefault(rawValue: String?): AppAppearanceMode =
            entries.firstOrNull { it.rawValue == rawValue } ?: SYSTEM
    }
}

data class UserPreferences(
    val language: AppLanguage = AppLanguage.CHINESE,
    val appearance: AppAppearanceMode = AppAppearanceMode.SYSTEM,
)

class UserPreferencesRepository(private val context: Context) {

    private val dataStore: DataStore<Preferences>
        get() = context.applicationContext.sitekeeperPreferencesDataStore

    val preferences: Flow<UserPreferences> = dataStore.data
        .catch { exception ->
            if (exception is IOException) {
                emit(emptyPreferences())
            } else {
                throw exception
            }
        }
        .map { prefs ->
            UserPreferences(
                language = AppLanguage.fromTagOrDefault(prefs[KEY_LANGUAGE]),
                appearance = AppAppearanceMode.fromRawOrDefault(prefs[KEY_APPEARANCE]),
            )
        }

    suspend fun setLanguage(language: AppLanguage) {
        dataStore.edit { prefs ->
            prefs[KEY_LANGUAGE] = language.tag
        }
    }

    suspend fun setAppearance(mode: AppAppearanceMode) {
        dataStore.edit { prefs ->
            prefs[KEY_APPEARANCE] = mode.rawValue
        }
    }

    private companion object {
        val KEY_LANGUAGE = stringPreferencesKey("language_tag")
        val KEY_APPEARANCE = stringPreferencesKey("appearance_mode")
    }
}

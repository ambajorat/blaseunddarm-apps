package de.bajorat.blaseunddarm.data

import android.content.Context
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json

/** Optionale Trinkmengen-Erfassung — eigener Prefs-Key, Defaults identisch zu iOS. */
@Serializable
data class DrinkSettings(
    val enabled: Boolean = false,
    val presets: List<Int> = listOf(150, 200, 300, 500),
    // 2.13 Trinkerinnerung (iOS 4.24): Takt in Minuten, Fenster in vollen Stunden (inklusive).
    // kotlinx-Defaults → Bestands-JSON ohne diese Felder bleibt lesbar.
    val reminderEnabled: Boolean = false,
    val reminderInterval: Int = 120,
    val reminderFrom: Int = 8,
    val reminderTo: Int = 20
) {
    /** Erinnerungszeiten in Minuten seit Mitternacht; leer, wenn aus. */
    fun reminderSlots(): List<Int> =
        if (enabled && reminderEnabled) slots(reminderFrom, reminderTo, reminderInterval) else emptyList()

    companion object {
        private const val PREFS = "bb_data"
        private const val KEY = "drink_settings"
        private val json = Json { ignoreUnknownKeys = true }
        val INTERVAL_CHOICES = listOf(60, 90, 120, 180)

        fun slots(fromHour: Int, toHour: Int, interval: Int): List<Int> {
            val start = fromHour.coerceIn(0, 23) * 60
            val end = toHour.coerceIn(0, 23) * 60
            val step = interval.coerceAtLeast(30)
            if (start >= end) return emptyList()
            return (start..end step step).toList()
        }

        fun load(context: Context): DrinkSettings {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val data = prefs.getString(KEY, null) ?: return DrinkSettings()
            return try { json.decodeFromString(data) } catch (_: Exception) { DrinkSettings() }
        }
    }

    fun save(context: Context) {
        val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        prefs.edit().putString(KEY, Json.encodeToString(this)).apply()
    }
}

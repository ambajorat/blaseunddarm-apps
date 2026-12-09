package de.bajorat.blaseunddarm

import de.bajorat.blaseunddarm.notification.AlertWorker
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import de.bajorat.blaseunddarm.data.BDMDataStore
import de.bajorat.blaseunddarm.data.MedicationSettings
import de.bajorat.blaseunddarm.data.tr
import de.bajorat.blaseunddarm.notification.ReminderManager
import de.bajorat.blaseunddarm.ui.*

class MainActivity : ComponentActivity() {
    private lateinit var dataStore: BDMDataStore
    private lateinit var reminderManager: ReminderManager

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        AlertWorker.schedule(this)
        enableEdgeToEdge()

        dataStore = BDMDataStore(this)
        reminderManager = ReminderManager(this)
        val s = dataStore.settings.value
        reminderManager.scheduleQuietHoursNotifications(s.quietFrom, s.quietTo, s.quietHoursEnabled)

        setContent {
            BlaseUndDarmTheme {
                MainScreen(dataStore, reminderManager)
            }
        }
    }

    // 2.10: beim Zurückkehren in die App Grundplan lernen, an den Entleerungen ausrichten, Alarm sichern
    override fun onResume() {
        super.onResume()
        if (!::dataStore.isInitialized) return
        dataStore.learnTemplateIfDue()
        dataStore.alignFixedTimesIfNeeded()
        val s = dataStore.settings.value
        if (s.reminderEnabled && s.useFixedTimes) reminderManager.scheduleFixedPlan(s)
    }
}

@Composable
fun MainScreen(dataStore: BDMDataStore, reminderManager: ReminderManager) {
    var selectedTab by remember { mutableIntStateOf(0) }
    val settings by dataStore.settings.collectAsState()

    val scheduleReminder: () -> Unit = {
        if (settings.reminderEnabled) {
            if (settings.useFixedTimes) {
                // Wecker-Modus: der Eintrag hat den Tagesplan ggf. neu getaktet (2.10) — aus dem aktuellen Stand planen.
                reminderManager.scheduleFixedPlan(dataStore.settings.value)
            } else {
                reminderManager.scheduleReminder(
                    afterMinutes = settings.intervalMinutes,
                    quietFrom = settings.quietFrom,
                    quietTo = settings.quietTo,
                    quietEnabled = settings.quietHoursEnabled
                )
            }
        }
    }

    // Selbstheilung (iOS-Fix17-Parität): App-Updates/Reinstalls können den
    // anstehenden Alarm verlieren — beim Start aus letztem Blaseneintrag +
    // Intervall neu planen (idempotent, überfällig bleibt still).
    val appCtx = androidx.compose.ui.platform.LocalContext.current
    LaunchedEffect(Unit) {
        // Einnahme-Erinnerungen mit-heilen (Update/Reinstall verliert Alarme).
        reminderManager.scheduleMedicationReminders(MedicationSettings.load(appCtx))
        reminderManager.scheduleDrinkReminders(de.bajorat.blaseunddarm.data.DrinkSettings.load(appCtx))
        dataStore.learnTemplateIfDue()
        dataStore.alignFixedTimesIfNeeded()
        val s = dataStore.settings.value
        if (s.reminderEnabled) {
            if (s.useFixedTimes) {
                reminderManager.scheduleFixedPlan(s)
            } else {
                dataStore.lastBladderEntry?.let { last ->
                    val elapsed = java.time.Duration.between(last.dateTime, java.time.LocalDateTime.now()).toMinutes().toInt()
                    val remaining = s.intervalMinutes - elapsed
                    if (remaining > 0) {
                        reminderManager.scheduleReminder(remaining, s.quietFrom, s.quietTo, s.quietHoursEnabled)
                    }
                }
            }
        }
    }

    Scaffold(
        bottomBar = {
            NavigationBar {
                NavigationBarItem(
                    selected = selectedTab == 0,
                    onClick = { selectedTab = 0 },
                    icon = { Icon(Icons.Filled.Add, tr("Erfassen")) },
                    label = { Text(tr("Erfassen"), maxLines = 1, softWrap = false) }
                )
                NavigationBarItem(
                    selected = selectedTab == 1,
                    onClick = { selectedTab = 1 },
                    icon = { Icon(Icons.Filled.List, tr("Verlauf")) },
                    label = { Text(tr("Verlauf"), maxLines = 1, softWrap = false) }
                )
                NavigationBarItem(
                    selected = selectedTab == 2,
                    onClick = { selectedTab = 2 },
                    icon = { Icon(Icons.Filled.BarChart, tr("Statistik")) },
                    label = { Text(tr("Statistik"), maxLines = 1, softWrap = false) }
                )
                NavigationBarItem(
                    selected = selectedTab == 3,
                    onClick = { selectedTab = 3 },
                    icon = { Icon(Icons.Filled.Notifications, tr("Hinweise")) },
                    label = { Text(tr("Hinweise"), maxLines = 1, softWrap = false) }
                )
                NavigationBarItem(
                    selected = selectedTab == 4,
                    onClick = { selectedTab = 4 },
                    icon = { Icon(Icons.Filled.Settings, tr("Einstellungen")) },
                    label = { Text(tr("Einstellungen"), maxLines = 1, softWrap = false) }
                )
            }
        }
    ) { padding ->
        Box(Modifier.padding(padding)) {
            when (selectedTab) {
                0 -> LogScreen(dataStore, scheduleReminder)
                1 -> HistoryScreen(dataStore)
                2 -> StatsScreen(dataStore)
                3 -> AlertsScreen(dataStore)
                4 -> SettingsScreen(dataStore, reminderManager)
            }
        }
    }
}

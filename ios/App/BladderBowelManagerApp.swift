import SwiftUI

@main
struct BladderBowelManagerApp: App {
    @State private var store: DataStore
    @State private var notificationManager = NotificationManager()
    @State private var cloudBackup = CloudBackupManager()
    @State private var storeManager = StoreManager()
    @State private var sharedLog = SharedLog.shared
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    init() {
        let store = DataStore()
        _store = State(initialValue: store)
        // Gemeinsames Protokoll (4.25): Store verbinden, Abgleich ggf. starten
        SharedLog.shared.attach(store)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                // Kaltstart (z. B. nach Update): willEnterForeground feuert hier
                // nicht — feste Zeiten trotzdem sofort aus allen Einträgen ausrichten.
                .onAppear {
                    store.learnTemplateIfDue()
                    store.alignFixedTimesIfNeeded()
                    cloudBackup.backupIfDue(entries: store.entries, settings: store.settings)
                }
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in
                    store.reload()
                    sharedLog.syncNow()
                    store.syncToWatch()
                    // Siri-/Fremd-Einträge: feste Zeiten ggf. noch ausrichten
                    store.learnTemplateIfDue()
                    store.alignFixedTimesIfNeeded()
                    cloudBackup.backupIfDue(entries: store.entries, settings: store.settings)
                    AlertEngine.checkDay(entries: store.entries)
                    // Kein Timer-NEUSTART beim Öffnen — nur Wiederaufnahme,
                    // falls gar keine Activity läuft (z. B. von iOS beendet).
                    // WICHTIG: ab dem letzten BLASENEINTRAG — Trink-/Stuhl-/
                    // Symptom-Einträge takten den Timer nicht (Fix13).
                    if let last = store.lastBladderEntry {
                        Task { await LiveActivityManager.shared.ensureRunning(
                            from: last.timestamp,
                            intervalMinutes: store.settings.intervalMinutes,
                            todayMl: store.todayMl,
                            todayCount: store.todayCount,
                            settings: store.settings
                        ) }
                        // Fix17: Verlorene Erinnerungen selbst heilen — nach
                        // Neuinstallation (Xcode-Build!) oder Backup-Restore sind
                        // anstehende Mitteilungen weg, geplant wird sonst aber nur
                        // beim Eintrag. Idempotent: fester Identifier ersetzt die
                        // bestehende Planung mit derselben Zeit; überfällig bleibt
                        // still (Guard interval > 0); Wecker-Modus plant seine
                        // festen Zeiten über die eingebaute Weiche neu.
                        // Einnahme-Erinnerungen mit-heilen (gleiches Reinstall-Risiko).
                        NotificationManager.rescheduleMedicationReminders(settings: MedicationSettings.load())
                        NotificationManager.rescheduleDrinkReminders(settings: DrinkSettings.load())
                        if store.settings.reminderEnabled {
                            let elapsed = Int(Date.now.timeIntervalSince(last.timestamp)) / 60
                            NotificationManager.rescheduleReminder(
                                afterMinutes: store.settings.intervalMinutes - elapsed,
                                settings: store.settings
                            )
                        }
                    }
                }
                .modifier(ReviewRequester())
                .alert(
                    String(localized: "Gemeinsames Protokoll"),
                    isPresented: Binding(
                        get: { sharedLog.notice != nil },
                        set: { if !$0 { sharedLog.notice = nil } }
                    )
                ) {
                    Button("OK") { sharedLog.notice = nil }
                } message: {
                    Text(sharedLog.notice ?? "")
                }
                .environment(store)
                .environment(notificationManager)
                .environment(cloudBackup)
                .environment(storeManager)
                .onAppear {
                    notificationManager.requestPermission()
                    notificationManager.scheduleQuietHoursNotifications(settings: store.settings)
                    storeManager.startTrialIfNeeded()
                }
        }
    }
}

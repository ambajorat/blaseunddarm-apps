import Foundation
import Observation
import WidgetKit

@Observable
final class DataStore {
    private(set) var entries: [ToiletEntry] = []
    var settings: AppSettings = .init() {
        didSet { saveSettings() }
    }

    private let entriesKey = "bb_entries"
    private let settingsKey = "bb_settings"
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()

    init() {
        loadEntries()
        loadSettings()
        setupWatchSync()
    }

    // MARK: - Watch Sync

    private func setupWatchSync() {
        let connectivity = ConnectivityManager.shared
        connectivity.onNewEntry = { [weak self] entry in
            guard let self else { return }
            self.add(entry)
            // Uhr-Eintrag taktet auch die iPhone-Erinnerung neu (wie Formular/Siri);
            // im Wecker-Modus plant rescheduleReminder die festen Zeiten.
            if entry.urineMl > 0, self.settings.reminderEnabled {
                NotificationManager.rescheduleReminder(
                    afterMinutes: self.settings.intervalMinutes,
                    settings: self.settings
                )
            }
        }
        syncToWatch()
    }

    func syncToWatch() {
        ConnectivityManager.shared.sendContext(entries: entries, settings: settings)
    }

    // MARK: - Entries

    func add(_ entry: ToiletEntry) {
        var e = entry
        // Standardsorte automatisch hinterlegen, wenn Blaseneintrag ohne Sorte ankommt
        // (Watch, Siri, Schnellerfassung bei nur einer Sorte).
        if e.urineMl > 0, e.catheterSort == nil,
           let name = CatheterStock.load().defaultSortName {
            e.catheterSort = name
        }
        // Doppelte Zustellung (z. B. Watch: sendMessage + transferUserInfo-Fallback)
        // darf nie zu Duplikaten führen: gleiche ID = Update statt zweiter Zeile.
        if let idx = entries.firstIndex(where: { $0.id == e.id }) {
            entries[idx] = e
        } else {
            entries.insert(e, at: 0)
        }
        saveEntries()
        SharedLog.shared.entriesSaved([e.id])
        // Hinweise: Sofort-Check des Eintrags + Tages-Checks
        AlertEngine.checkEntry(e)
        AlertEngine.checkDay(entries: entries)
        // Feste Zeiten ggf. an der ersten Morgen-Entleerung ausrichten
        if e.urineMl > 0 { alignFixedTimesIfNeeded() }
    }

    // MARK: - Feste Zeiten an der ersten Entleerung ausrichten

    /// Einmal pro Tag: verschiebt die festen Zeiten auf die heutige erste
    /// Morgen-Entleerung und plant die Erinnerungen neu. Idempotent.
    func alignFixedTimesIfNeeded() {
        // Bestehenden Grundplan einmalig heilen (Lücken > 4 h), danach idempotent.
        if settings.useFixedTimes ?? false {
            let healed = AppSettings.filledFixedTimes(settings.fixedTemplate)
            if healed != settings.fixedTemplate {
                setFixedTemplate(healed)
                return
            }
        }
        var s = settings
        guard s.alignFixedTimes(entries: entries) else { return }
        settings = s
        NotificationManager.scheduleFixedTimeReminders(settings: s)
    }

    /// Lernender Grundplan: einmal täglich, nur solange heute noch keine
    /// Entleerung eingetragen ist (der laufende Tag wird nie umgeplant), den
    /// Grundplan aus der Füllrate der letzten 14 Tage neu ableiten — Ziel ist,
    /// die Zielmenge je Entleerung (Standard 400 ml) nicht zu überschreiten.
    /// Nur im Wecker-Modus mit Ausrichtung; die Leitplanken stehen in
    /// AppSettings.learnedTemplate.
    func learnTemplateIfDue(now: Date = .now) {
        guard settings.learnsTemplate, settings.anchorsToFirstVoid,
              settings.useFixedTimes ?? false else { return }
        let cal = Calendar.current
        let key = now.formatted(.iso8601.year().month().day())
        guard settings.templateLearnDayKey != key else { return }
        guard !entries.contains(where: { $0.urineMl > 0 && cal.isDate($0.timestamp, inSameDayAs: now) })
        else { return }
        var s = settings
        s.templateLearnDayKey = key
        let target = s.targetVolumeMl ?? SuggestionEngine.defaultTargetMl
        guard let plan = SuggestionEngine.intervalPlan(entries: entries, targetMl: target, now: now, days: 14),
              let learned = AppSettings.learnedTemplate(current: s.fixedTemplate, proposed: plan.times)
        else { settings = s; return }
        s.templateLearnedFrom = s.fixedTemplate
        s.templateLearnedAt = now
        settings = s
        setFixedTemplate(learned)
    }

    /// Grundplan setzen (Einstellungen, Vorschlag). Bei Ausrichtung wird die
    /// Vorlage gespeichert und — falls heute schon eine Morgen-Entleerung da
    /// ist — sofort verschoben.
    func setFixedTemplate(_ times: [Int]) {
        // Lücken über 4 h schließt die App selbst — niemand soll Zeiten tippen müssen.
        let sorted = AppSettings.filledFixedTimes(times)
        var s = settings
        if s.anchorsToFirstVoid { s.fixedTimesTemplate = sorted; s.anchorDayKey = nil }
        s.fixedTimes = sorted
        _ = s.alignFixedTimes(entries: entries)
        settings = s
        if s.reminderEnabled && s.fixedTimesEnabled {
            NotificationManager.scheduleFixedTimeReminders(settings: s)
        }
    }

    func setAnchorToFirstVoid(_ on: Bool) {
        var s = settings
        if on {
            s.fixedTimesTemplate = AppSettings.filledFixedTimes(s.sortedFixedTimes)
            s.fixedTimes = s.fixedTimesTemplate
            s.anchorToFirstVoid = true
            s.anchorDayKey = nil
            _ = s.alignFixedTimes(entries: entries)
        } else {
            s.fixedTimes = s.fixedTemplate
            s.anchorToFirstVoid = false
            s.anchorDayKey = nil
        }
        settings = s
        if s.reminderEnabled && s.fixedTimesEnabled {
            NotificationManager.scheduleFixedTimeReminders(settings: s)
        }
    }

    func delete(_ entry: ToiletEntry) {
        entries.removeAll { $0.id == entry.id }
        saveEntries()
        SharedLog.shared.entriesDeleted([entry.id])
    }

    func update(_ entry: ToiletEntry) {
        if let idx = entries.firstIndex(where: { $0.id == entry.id }) {
            entries[idx] = entry
            entries.sort { $0.timestamp > $1.timestamp }
            saveEntries()
            SharedLog.shared.entriesSaved([entry.id])
        }
    }

    func reload() {
        let before = Set(entries.map(\.id))
        loadEntries()
        loadSettings()
        // Siri/Kurzbefehle schreiben am DataStore vorbei — neue Einträge
        // nachträglich ins gemeinsame Protokoll melden.
        let added = entries.map(\.id).filter { !before.contains($0) }
        SharedLog.shared.entriesSaved(added)
    }

    func deleteAll() {
        entries.removeAll()
        saveEntries()
    }

    func restoreFromBackup(entries: [ToiletEntry], settings: AppSettings?) {
        let oldIDs = Set(self.entries.map(\.id))
        self.entries = entries.sorted { $0.timestamp > $1.timestamp }
        saveEntries()
        let newIDs = Set(self.entries.map(\.id))
        SharedLog.shared.entriesSaved(Array(newIDs))
        SharedLog.shared.entriesDeleted(Array(oldIDs.subtracting(newIDs)))
        if let settings {
            self.settings = settings
        }
    }

    // MARK: - Gemeinsames Protokoll (4.25)

    private static let personalEntriesKey = "bb_entries_personal"

    /// Änderungen von anderen iPhones übernehmen — OHNE sie zurückzumelden.
    /// Rückt Erinnerung, Live Activity, Widget und Uhr nach, wenn sich die
    /// letzte Blasen-Entleerung geändert hat.
    func applyShared(saved: [ToiletEntry], deleted: [UUID]) {
        let lastBefore = lastBladderEntry?.id
        entries = Self.mergeShared(entries, saved: saved, deleted: deleted)
        saveEntries()
        guard lastBladderEntry?.id != lastBefore else { return }
        alignFixedTimesIfNeeded()
        if settings.reminderEnabled, let last = lastBladderEntry {
            let elapsed = Int(Date.now.timeIntervalSince(last.timestamp)) / 60
            NotificationManager.rescheduleReminder(
                afterMinutes: settings.intervalMinutes - elapsed,
                settings: settings
            )
        }
    }

    /// Rein, testbar: Neu/Geändert per ID ersetzen, Gelöschte entfernen, sortieren.
    static func mergeShared(_ current: [ToiletEntry], saved: [ToiletEntry], deleted: [UUID]) -> [ToiletEntry] {
        var byID = Dictionary(current.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for e in saved { byID[e.id] = e }
        for id in deleted { byID[id] = nil }
        return byID.values.sorted { $0.timestamp > $1.timestamp }
    }

    /// Beim Beitritt: eigenes Protokoll sichern und Platz für das gemeinsame machen.
    func enterSharedLog() {
        if UserDefaults.standard.data(forKey: Self.personalEntriesKey) == nil,
           let data = try? encoder.encode(entries) {
            UserDefaults.standard.set(data, forKey: Self.personalEntriesKey)
        }
        entries = []
        saveEntries()
    }

    /// Beim Verlassen: gemeinsames Protokoll entfernen, eigenes zurückholen.
    func leaveSharedLog() {
        if let data = UserDefaults.standard.data(forKey: Self.personalEntriesKey),
           let personal = try? decoder.decode([ToiletEntry].self, from: data) {
            entries = personal.sorted { $0.timestamp > $1.timestamp }
        } else {
            entries = []
        }
        UserDefaults.standard.removeObject(forKey: Self.personalEntriesKey)
        saveEntries()
    }

    // MARK: - Convenience

    var todayEntries: [ToiletEntry] {
        let cal = Calendar.current
        return entries.filter { cal.isDateInToday($0.timestamp) }
    }

    var todayMl: Int { todayEntries.reduce(0) { $0 + $1.urineMl } }
    var todayDrink: Int { todayEntries.reduce(0) { $0 + ($1.drinkMl ?? 0) } }
    var todayBowel: Int { todayEntries.filter(\.bowel).count }
    var todayCount: Int { todayEntries.count }

    var lastEntry: ToiletEntry? { entries.first }

    /// Letzter BLASEN-Eintrag — nur der taktet Erinnerung, Countdown und Live Activity.
    /// Reine Stuhl-, Trink- oder Symptom-Einträge verschieben den ISK-Rhythmus nicht.
    var lastBladderEntry: ToiletEntry? { entries.first(where: { $0.urineMl > 0 }) }

    // MARK: - Persistence

    private func saveEntries() {
        if let data = try? encoder.encode(entries) {
            UserDefaults.standard.set(data, forKey: entriesKey)
        }
        syncToWatch()
        updateWidget()
        updateLiveActivity()
    }

    private func loadEntries() {
        guard let data = UserDefaults.standard.data(forKey: entriesKey),
              let decoded = try? decoder.decode([ToiletEntry].self, from: data) else { return }
        var seen = Set<UUID>()
        entries = decoded
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.timestamp > $1.timestamp }
    }

    private func saveSettings() {
        if let data = try? encoder.encode(settings) {
            UserDefaults.standard.set(data, forKey: settingsKey)
        }
        syncToWatch()
        updateWidget()
        // Intervall-/Ruhezeitänderung in eine ggf. laufende Live Activity spiegeln
        if let last = lastBladderEntry {
            let snap = settings
            Task { await LiveActivityManager.shared.updateStats(
                startTime: last.timestamp,
                todayMl: self.todayMl,
                todayCount: self.todayCount,
                intervalMinutes: snap.intervalMinutes,
                settings: snap
            ) }
        }
    }

    private func loadSettings() {
        guard let data = UserDefaults.standard.data(forKey: settingsKey),
              let decoded = try? decoder.decode(AppSettings.self, from: data) else { return }
        settings = decoded
    }

    private func updateWidget() {
        let data = WidgetData(
            todayMl: todayMl,
            todayBowel: todayBowel,
            todayCount: todayCount,
            lastEntryDate: lastBladderEntry?.timestamp,
            intervalMinutes: settings.intervalMinutes,
            reminderEnabled: settings.reminderEnabled,
            quietHoursEnabled: settings.quietHoursEnabled,
            quietFrom: settings.quietFrom,
            quietTo: settings.quietTo,
            updatedAt: .now,
            useFixedTimes: settings.useFixedTimes,
            fixedTimes: settings.fixedTimes,
            fixedTimesTemplate: settings.fixedTimesTemplate,
            anchorToFirstVoid: settings.anchorToFirstVoid,
            anchorDayKey: settings.anchorDayKey
        )
        data.save()
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Live Activity nach jedem Eintrag ab dem letzten Eintragszeitpunkt (neu) starten.
    /// Fälligkeit ruhezeitbewusst. Ohne Einträge wird eine laufende Activity beendet.
    private func updateLiveActivity() {
        if let last = lastBladderEntry {
            let snap = settings
            let ml = todayMl, cnt = todayCount
            Task { await LiveActivityManager.shared.startTimer(
                from: last.timestamp,
                intervalMinutes: snap.intervalMinutes,
                todayMl: ml,
                todayCount: cnt,
                settings: snap
            ) }
        } else {
            Task { await LiveActivityManager.shared.stopTimer() }
        }
    }
}

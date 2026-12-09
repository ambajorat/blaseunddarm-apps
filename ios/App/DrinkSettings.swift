import Foundation

/// Einstellungen für die optionale Trinkmengen-Erfassung.
/// Bewusst EIGENER Speicher-Schlüssel (nicht AppSettings erweitern):
/// So bleibt das Decoding der bestehenden Einstellungen von
/// Bestandsnutzern beim Update unangetastet.
///
/// 4.24: Trinkerinnerung — feste Zeiten im Takt `reminderInterval`
/// von `reminderFrom` bis `reminderTo` (volle Stunden, beide inklusive).
/// Decoding über decodeIfPresent: Bestands-JSON ohne die neuen Felder
/// bleibt lesbar (sonst fiele die ganze Trink-Einstellung auf .init()).
struct DrinkSettings: Codable, Equatable {
    var enabled: Bool = false
    var presets: [Int] = [150, 200, 300, 500]
    var reminderEnabled: Bool = false
    var reminderInterval: Int = 120   // Minuten
    var reminderFrom: Int = 8         // Stunde (5–22)
    var reminderTo: Int = 20          // Stunde (6–23)

    static let storageKey = "bb_drink_settings"
    static let intervalChoices = [60, 90, 120, 180]

    init() {}

    enum CodingKeys: String, CodingKey {
        case enabled, presets, reminderEnabled, reminderInterval, reminderFrom, reminderTo
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        presets = try c.decodeIfPresent([Int].self, forKey: .presets) ?? [150, 200, 300, 500]
        reminderEnabled = try c.decodeIfPresent(Bool.self, forKey: .reminderEnabled) ?? false
        reminderInterval = try c.decodeIfPresent(Int.self, forKey: .reminderInterval) ?? 120
        reminderFrom = try c.decodeIfPresent(Int.self, forKey: .reminderFrom) ?? 8
        reminderTo = try c.decodeIfPresent(Int.self, forKey: .reminderTo) ?? 20
    }

    /// Erinnerungszeiten in Minuten seit Mitternacht. Leer, wenn das Modul
    /// oder die Erinnerung aus ist oder das Fenster ungültig.
    var reminderSlots: [Int] {
        guard enabled, reminderEnabled else { return [] }
        return Self.slots(fromHour: reminderFrom, toHour: reminderTo, interval: reminderInterval)
    }

    static func slots(fromHour: Int, toHour: Int, interval: Int) -> [Int] {
        let start = max(0, min(23, fromHour)) * 60
        let end = max(0, min(23, toHour)) * 60
        let step = max(30, interval)
        guard start < end else { return [] }
        return Array(stride(from: start, through: end, by: step))
    }

    static func load() -> DrinkSettings {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(DrinkSettings.self, from: data) else {
            return .init()
        }
        return decoded
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

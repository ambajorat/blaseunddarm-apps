import SwiftUI
import Charts
import UIKit

enum TimeRange: String, CaseIterable, Identifiable {
    case week = "7 Tage"
    case month = "30 Tage"
    case quarter = "3 Monate"
    case year = "1 Jahr"
    case all = "Alle"
    var id: String { rawValue }
    var label: String { String(localized: String.LocalizationValue(rawValue)) }
    var days: Int {
        switch self {
        case .week: 7
        case .month: 30
        case .quarter: 90
        case .year: 365
        case .all: 9999
        }
    }
}

struct StatsView: View {
    @Environment(DataStore.self) private var store
    @State private var range: TimeRange = .week

    private var summaries: [DaySummary] { store.entries.summariesForRange(days: range.days) }
    private var activeDays: [DaySummary] { summaries.filter { $0.visitCount > 0 } }
    private var avgMl: Int { guard !activeDays.isEmpty else { return 0 }; return activeDays.reduce(0) { $0 + $1.totalMl } / activeDays.count }
    private var avgCount: Double { guard !activeDays.isEmpty else { return 0 }; return Double(activeDays.reduce(0) { $0 + $1.visitCount }) / Double(activeDays.count) }
    private var avgBowel: Double { let w = activeDays.filter { $0.bowelCount > 0 }; guard !w.isEmpty else { return 0 }; return Double(w.reduce(0) { $0 + $1.bowelCount }) / Double(w.count) }

    // Verdichtung (4.22): bis 30 Tage Tageswerte, 3 Monate Wochenmittel, ab 1 Jahr Monatsmittel.
    private var granularity: StatsGranularity {
        var span = range.days
        if range == .all, let oldest = store.entries.map(\.timestamp).min() {
            span = (Calendar.current.dateComponents([.day], from: oldest, to: .now).day ?? 0) + 1
        }
        return StatsTrend.granularity(forDays: range.days, spanDays: span)
    }
    private var chartPoints: [StatsBucket] { StatsTrend.buckets(summaries, by: granularity) }
    private var chartUnit: Calendar.Component {
        switch granularity {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
    }
    private var xAxisValues: AxisMarkValues {
        (range == .week || range == .month) ? .stride(by: xAxisStride) : .automatic(desiredCount: 6)
    }
    /// Für VoiceOver ausgeschrieben („11. Dezember 2026“), unabhängig von der knappen Achsenbeschriftung.
    private var xAxisSpokenFormat: Date.FormatStyle {
        switch granularity {
        case .month: .dateTime.month(.wide).year()
        default: .dateTime.day().month(.wide).year()
        }
    }

    private var xAxisLabelFormat: Date.FormatStyle {
        granularity == .month ? .dateTime.month(.abbreviated) : xAxisFormat
    }

    private func chartTitle(_ title: String) -> some View {
        HStack(spacing: 4) {
            Text(verbatim: title)
            switch granularity {
            case .day: EmptyView()
            case .week: Text(verbatim: "· " + String(localized: "Ø je Woche"))
            case .month: Text(verbatim: "· " + String(localized: "Ø je Monat"))
            }
        }
        .font(.caption.weight(.bold)).foregroundStyle(Color.subtleText)
    }

    private func trendText(_ t: StatsTrendLine) -> String {
        guard let pct = t.changePercent else { return String(localized: "Gestrichelte Linie: Trend im Zeitraum") }
        if abs(pct) < 3 { return String(localized: "Trend (gestrichelte Linie): gleichbleibend") }
        let change = (pct > 0 ? "+" : "−") + "\(abs(pct)) %"
        return String(format: String(localized: "Trend (gestrichelte Linie): %@ im Zeitraum"), change)
    }

    @ViewBuilder
    private func trendCaption(_ trend: StatsTrendLine?) -> some View {
        if let trend {
            Text(verbatim: trendText(trend))
                .font(.caption2)
                .foregroundStyle(Color.subtleText)
        }
    }

    private var xAxisStride: Calendar.Component {
        switch range {
        case .week: .day
        case .month: .weekOfYear
        case .quarter: .weekOfYear
        case .year: .month
        case .all: .month
        }
    }

    private var xAxisFormat: Date.FormatStyle {
        switch range {
        case .week: .dateTime.weekday(.abbreviated)
        default: .dateTime.day().month(.twoDigits)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if store.entries.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "chart.bar.fill").font(.system(size: 40)).foregroundStyle(.quaternary)
                        Text(String(localized: "no_data")).font(.subheadline).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 16) {
                            rangePicker
                            averageCards
                            catheterCard
                            SupplyStatusCard(entries: store.entries)
                            sortVolumeCard
                            daytimeVolumeCard
                            palpationCard
                            symptomsCard
                            bowelCard
                            balanceCard
                            targetCard
                            FillRateCard()
                            urineChart
                            toiletCountChart
                            overviewTable
                            exportButton
                        }
                        .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 40)
                    }
                }
            }
            .background(Color.pageBg)
            .navigationTitle(String(localized: "tab_stats"))
        }
    }

    private var rangePicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(TimeRange.allCases) { r in
                    Button(r.label) { range = r }
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(range == r ? Color.pillActiveBg : Color.clear, in: .capsule)
                        .foregroundStyle(range == r ? Color.pillActiveText : .primary)
                        .overlay(Capsule().stroke(range == r ? Color.clear : Color.pillBorder, lineWidth: 1))
                }
            }
        }
    }

    @ViewBuilder
    private var catheterCard: some View {
        let stock = CatheterStock.load()
        if stock.enabled {
            let count = stock.currentStock(entries: store.entries)
            let sorts = stock.effectiveSorts
            HStack(spacing: 12) {
                Image(systemName: "cross.vial.fill")
                    .font(.title3)
                    .foregroundStyle(Color.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(count) Katheter im Bestand")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    if sorts.count > 1 {
                        // Eine Zeile je Sorte: Name + Bestand (ohne per-Sorte-Tage,
                        // weil die Zuordnung über belongs() unzuverlässig ist, wenn
                        // Einträge keinen Sortennamen tragen).
                        ForEach(sorts) { sort in
                            let sCount = stock.stock(of: sort, entries: store.entries)
                            HStack(spacing: 6) {
                                Text(sort.name)
                                    .font(.caption.weight(.semibold))
                                    .lineLimit(1)
                                Text("\(sCount) Stück")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                Spacer()
                            }
                            if sort.sizeCharriere != nil || sort.material != nil {
                                Text([sort.sizeCharriere.map { "Ch \($0)" }, sort.material]
                                    .compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        // Gesamt-Reichweite über alle Sorten
                        if let days = stock.daysRemaining(entries: store.entries),
                           let empty = stock.estimatedEmptyDate(entries: store.entries) {
                            Text("Reicht insgesamt etwa \(days) Tage — bis ca. \(empty.formatted(.dateTime.day().month()))")
                                .font(.caption)
                                .warnStatus(days <= stock.warnDays)
                        }
                    } else {
                        if let days = stock.daysRemaining(entries: store.entries),
                           let empty = stock.estimatedEmptyDate(entries: store.entries) {
                            Text("Reicht etwa \(days) Tage — bis ca. \(empty.formatted(.dateTime.day().month()))")
                                .font(.caption)
                                .warnStatus(days <= stock.warnDays)
                        } else {
                            Text("Reichweite folgt nach ein paar Tagen mit Einträgen")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let first = sorts.first, first.sizeCharriere != nil || first.material != nil {
                            Text([first.sizeCharriere.map { "Ch \($0)" }, first.material]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let days = stock.prescriptionDaysLeft, let date = stock.prescriptionDate {
                        if days >= 0 {
                            Text(String(format: String(localized: "Rezept: noch %lld Tage (bis %@)"),
                                        days, date.formatted(.dateTime.day().month())))
                                .font(.caption)
                                .warnStatus(days <= 14)
                        } else {
                            Text(String(format: String(localized: "Rezept abgelaufen am %@"),
                                        date.formatted(.dateTime.day().month())))
                                .font(.caption)
                                .warnStatus(true)
                        }
                    }
                }
                Spacer()
            }
            .padding(16)
            .background(Color.cardBg, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.pillBorder, lineWidth: 0.5))
        }
    }

    @ViewBuilder
    private var sortVolumeCard: some View {
        let stock = CatheterStock.load()
        if stock.enabled && stock.effectiveSorts.count > 1 {
            let start = Calendar.current.date(byAdding: .day, value: -range.days, to: .now) ?? .distantPast
            let rows = stock.averageMlPerSort(entries: store.entries, since: start)
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "cross.vial.fill")
                            .font(.subheadline)
                            .foregroundStyle(Color.accent)
                        Text("Ø Menge je Kathetersorte")
                            .font(.subheadline.weight(.semibold))
                    }
                    ForEach(rows, id: \.sort.id) { row in
                        HStack {
                            Text(row.sort.name)
                                .font(.caption)
                                .lineLimit(1)
                            Spacer()
                            Text("Ø \(row.avgMl) ml")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                            Text("(\(row.count)×)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Text("Durchschnittliche Urinmenge je Sorte im gewählten Zeitraum — nur Einträge mit hinterlegter Sorte.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .background(Color.cardBg, in: .rect(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.pillBorder, lineWidth: 0.5))
            }
        }
    }

    @ViewBuilder
    private var daytimeVolumeCard: some View {
        let start = Calendar.current.date(byAdding: .day, value: -range.days, to: .now) ?? .distantPast
        let blocks = SuggestionEngine.volumeBlocks(entries: store.entries, since: start)
        if !blocks.isEmpty {
            let maxMl = max(blocks.map(\.avgMl).max() ?? 1, 1)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "clock.fill")
                        .font(.subheadline)
                        .foregroundStyle(Color.accent)
                    Text("Menge nach Tageszeit")
                        .font(.subheadline.weight(.semibold))
                }
                ForEach(blocks) { block in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(verbatim: block.label)
                                .font(.caption)
                                .lineLimit(1)
                            Text(verbatim: block.rangeText)
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: 92, alignment: .leading)
                        GeometryReader { geo in
                            Capsule()
                                .fill(Color.accent.opacity(0.7))
                                .frame(width: max(4, geo.size.width * CGFloat(block.avgMl) / CGFloat(maxMl)))
                        }
                        .frame(height: 8)
                        Text("Ø \(block.avgMl) ml")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                        Text("(\(block.count)×)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    .accessibilityElement(children: .combine)
                }
                Text("Durchschnittliche Urinmenge je Entleerung in 3-Stunden-Blöcken, im gewählten Zeitraum.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .background(Color.cardBg, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.pillBorder, lineWidth: 0.5))
        }
    }

    @ViewBuilder
    private var palpationCard: some View {
        if PalpationSettings.load().enabled {
            let rows: [(PalpationFinding, Int, Int)] = PalpationFinding.allCases.compactMap { f in
                let mls = store.entries.filter { $0.palpation == f && $0.urineMl > 0 }.map(\.urineMl)
                guard mls.count >= 3 else { return nil }
                return (f, mls.reduce(0, +) / mls.count, mls.count)
            }
            if !rows.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Image(systemName: "hand.point.up.left.fill")
                            .font(.subheadline)
                            .foregroundStyle(Color.accent)
                        Text("Dein Tastbefund, kalibriert")
                            .font(.subheadline.weight(.semibold))
                    }
                    ForEach(rows, id: \.0) { row in
                        HStack {
                            Text(row.0.label)
                                .font(.caption)
                            Spacer()
                            Text("Ø \(row.1) ml")
                                .font(.caption.weight(.semibold))
                                .monospacedDigit()
                            Text("(\(row.2)×)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    Text("Durchschnittliche Menge je Befundstufe — aus deinen eigenen Einträgen.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .background(Color.cardBg, in: .rect(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.pillBorder, lineWidth: 0.5))
            }
        }
    }

    @ViewBuilder
    private var symptomsCard: some View {
        let start = Calendar.current.date(byAdding: .day, value: -range.days, to: .now) ?? .distantPast
        let inRange = store.entries.filter { $0.timestamp >= start }
        let utiRows: [(String, Int)] = UtiSymptom.allCases.compactMap { sym in
            let n = inRange.filter { ($0.symptoms ?? []).contains(sym) }.count
            return n > 0 ? (sym.label, n) : nil
        }
        let adRows: [(String, Int)] = AdSign.allCases.compactMap { z in
            let n = inRange.filter { ($0.adSigns ?? []).contains(z) }.count
            return n > 0 ? (z.label, n) : nil
        }
        let bps = inRange.compactMap(\.systolicBp)
        if !utiRows.isEmpty || !adRows.isEmpty || !bps.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.shield.fill")
                        .font(.subheadline)
                        .foregroundStyle(Color.accent)
                    Text("Auffälligkeiten im Zeitraum")
                        .font(.subheadline.weight(.semibold))
                }
                ForEach(utiRows + adRows, id: \.0) { row in
                    HStack {
                        Text(row.0)
                            .font(.caption)
                        Spacer()
                        Text("\(row.1)×")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                    }
                }
                if let lo = bps.min(), let hi = bps.max() {
                    HStack {
                        Text("RR systolisch")
                            .font(.caption)
                        Spacer()
                        Text(lo == hi ? "\(lo) mmHg" : "\(lo)–\(hi) mmHg")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                    }
                }
            }
            .padding(16)
            .background(Color.cardBg, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.pillBorder, lineWidth: 0.5))
        }
    }

    /// Bilanz-Berechnung außerhalb des ViewBuilders (Schleifen sind dort nicht erlaubt).
    // MARK: - Darm (4.10): Ø Abstand + Bristol-Bänder

    @ViewBuilder
    private var bowelCard: some View {
        let cal = Calendar.current
        let cutoff = cal.date(byAdding: .day, value: -range.days, to: cal.startOfDay(for: .now)) ?? .distantPast
        let bowelEntries = store.entries.filter { $0.bowel && $0.timestamp >= cutoff }.sorted { $0.timestamp < $1.timestamp }
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "Darm"))
                .font(.subheadline.weight(.bold))
            if bowelEntries.isEmpty {
                Text(String(localized: "Noch keine Stuhlgänge im Zeitraum"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                let days = bowelEntries.map { cal.startOfDay(for: $0.timestamp) }
                let uniqueDays = Array(Set(days)).sorted()
                let gaps: [Int] = uniqueDays.count > 1
                    ? zip(uniqueDays.dropFirst(), uniqueDays).compactMap {
                        cal.dateComponents([.day], from: $1, to: $0).day
                      }
                    : []
                let lastAgo = cal.dateComponents([.day], from: uniqueDays.last ?? .now, to: cal.startOfDay(for: .now)).day ?? 0
                let perDay = Double(bowelEntries.count) / Double(uniqueDays.count)
                HStack(spacing: 14) {
                    if perDay >= 1.5 {
                        // Mehrfach täglich (z. B. neurogener Darm): Frequenz statt Tages-Abstand
                        Text(String(format: String(localized: "Ø %@× pro Tag"),
                                    String(format: "%.1f", perDay)))
                            .font(.caption.weight(.semibold))
                    } else if !gaps.isEmpty {
                        let avg = Double(gaps.reduce(0, +)) / Double(gaps.count)
                        Text(String(format: String(localized: "Ø Abstand %@ Tage"),
                                    String(format: "%.1f", avg)))
                            .font(.caption.weight(.semibold))
                    }
                    if lastAgo == 0 {
                        let hrs = max(1, Int(Date.now.timeIntervalSince(bowelEntries.last?.timestamp ?? .now) / 3600))
                        Text(String(format: String(localized: "zuletzt vor %lld Std"), hrs))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text(String(format: String(localized: "zuletzt vor %lld Tagen"), lastAgo))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                let typed = bowelEntries.filter { $0.bristolType != BristolType.none }
                if !typed.isEmpty {
                    Text(String(format: String(localized: "%lld Stuhlgänge im Zeitraum, nach Bristol-Typ erfasst."), typed.count))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    let hard = typed.filter { (1...2).contains($0.bristolType.rawValue) }.count
                    let ok = typed.filter { (3...5).contains($0.bristolType.rawValue) }.count
                    let loose = typed.filter { (6...7).contains($0.bristolType.rawValue) }.count
                    bristolBand(String(localized: "Zu fest (Typ 1–2)"), hard, of: typed.count, color: .orange)
                    bristolBand(String(localized: "Unauffällig (Typ 3–5)"), ok, of: typed.count, color: .green)
                    bristolBand(String(localized: "Zu weich (Typ 6–7)"), loose, of: typed.count, color: .blue)
                    Text(String(localized: "Typ 3 bis 5 gilt als unauffällig. Häufungen bei Typ 1 und 2 sprechen für zu wenig Flüssigkeit oder zu lange Abstände."))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.cardBg, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.pillBorder, lineWidth: 0.5))
    }

    private func bristolBand(_ label: String, _ count: Int, of total: Int, color: Color) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .frame(width: 150, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.pillBg)
                    Capsule().fill(color.opacity(0.75))
                        .frame(width: total > 0 ? geo.size.width * CGFloat(count) / CGFloat(total) : 0)
                }
            }
            .frame(height: 8)
            Text("\(count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 24, alignment: .trailing)
        }
    }

    private func balanceData() -> (days: Int, avgDrink: Int, avgUrine: Int)? {
        let cal = Calendar.current
        let start = cal.date(byAdding: .day, value: -range.days, to: .now) ?? .distantPast
        var byDay: [Date: (drink: Int, urine: Int)] = [:]
        for e in store.entries where e.timestamp >= start {
            let d = cal.startOfDay(for: e.timestamp)
            var t = byDay[d] ?? (0, 0)
            t.drink += e.drinkMl ?? 0
            t.urine += e.urineMl
            byDay[d] = t
        }
        let drinkDays = byDay.values.filter { $0.drink > 0 }
        guard drinkDays.count >= 3 else { return nil }
        return (drinkDays.count,
                drinkDays.map(\.drink).reduce(0, +) / drinkDays.count,
                drinkDays.map(\.urine).reduce(0, +) / drinkDays.count)
    }

    /// „Zielmenge eingehalten“ — Anteil der Entleerungen bis zur Zielmenge im
    /// gewählten Zeitraum und das Tagesfenster, in dem es am häufigsten reißt.
    private struct TargetData { let target: Int; let total: Int; let over: Int; let pct: Int; let worstSlot: Int?; let worstCount: Int }

    private func targetData() -> TargetData? {
        let target = store.settings.targetVolumeMl ?? SuggestionEngine.defaultTargetMl
        let voids = summaries.flatMap(\.entries).filter { $0.urineMl > 0 }
        guard voids.count >= 5 else { return nil }
        let over = voids.filter { $0.urineMl > target }
        let cal = Calendar.current
        var perSlot = Array(repeating: 0, count: SuggestionEngine.slotBounds.count)
        for e in over {
            let m = cal.component(.hour, from: e.timestamp) * 60 + cal.component(.minute, from: e.timestamp)
            perSlot[SuggestionEngine.slotIndex(forMinute: m)] += 1
        }
        let worst = perSlot.indices.max { perSlot[$0] < perSlot[$1] }
        return TargetData(target: target, total: voids.count, over: over.count,
                          pct: Int((Double(voids.count - over.count) / Double(voids.count) * 100).rounded()),
                          worstSlot: worst, worstCount: worst.map { perSlot[$0] } ?? 0)
    }

    @ViewBuilder
    private var targetCard: some View {
        if let d = targetData() {
            let target = d.target, pct = d.pct
            HStack(spacing: 12) {
                Image(systemName: pct >= 90 ? "checkmark.seal.fill" : "gauge.with.needle.fill")
                    .font(.title3)
                    .foregroundStyle(pct >= 90 ? Color.green : Color.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(String(localized: "Zielmenge \(target) ml eingehalten"))
                        .font(.subheadline.weight(.semibold))
                    Text(String(localized: "\(pct) % der Entleerungen · \(d.over) von \(d.total) darüber"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    if let w = d.worstSlot, d.worstCount > 0 {
                        Text(String(localized: "Am häufigsten \(DaytimeSlot.name(for: w)) (\(d.worstCount)×)"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
            }
            .padding(16)
            .background(Color.cardBg, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.pillBorder, lineWidth: 0.5))
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder
    private var balanceCard: some View {
        if let bal = balanceData() {
            let avgDrink = bal.avgDrink
            let avgUrine = bal.avgUrine
            HStack(spacing: 12) {
                Image(systemName: "arrow.left.arrow.right.circle.fill")
                    .font(.title3)
                    .foregroundStyle(Color.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ein- und Ausfuhr")
                        .font(.subheadline.weight(.semibold))
                    Text(String(localized: "Ø getrunken \(avgDrink) ml · Ø ausgeschieden \(avgUrine) ml"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(String(localized: "Tage mit Trink-Einträgen: \(bal.days)"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(16)
            .background(Color.cardBg, in: .rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.pillBorder, lineWidth: 0.5))
        }
    }

    private var averageCards: some View {
        HStack(spacing: 0) {
            avgItem("⌀ Urin", "\(avgMl)", "ml", Color.accent)
            Rectangle().fill(Color.pillBorder).frame(width: 0.5, height: 30)
            avgItem("⌀ Gänge", String(format: "%.1f", avgCount), nil, Color.subtleText)
            Rectangle().fill(Color.pillBorder).frame(width: 0.5, height: 30)
            avgItem("⌀ Stuhl", String(format: "%.1f", avgBowel), nil, Color.bowel)
        }
        .padding(.vertical, 14)
        .background(Color.cardBg, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.pillBorder, lineWidth: 0.5))
    }

    private func avgItem(_ title: String, _ value: String, _ unit: String?, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(title).scaledFont(10, relativeTo: .caption2).foregroundStyle(Color.subtleText)
            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text(value).font(.title3.weight(.bold)).foregroundStyle(color)
                if let unit { Text(unit).font(.caption2).foregroundStyle(color.opacity(0.7)) }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private var urineChart: some View {
        let pts = chartPoints
        let unit = chartUnit
        let trend = StatsTrend.trend(pts) { $0.avgMl }
        let trendPts = trend?.points ?? []
        return VStack(alignment: .leading, spacing: 8) {
            chartTitle(String(localized: "urine_per_day"))
            Chart {
                ForEach(pts) { p in
                    BarMark(x: .value("Tag", p.start, unit: unit), y: .value("ml", p.avgMl))
                        .foregroundStyle(Color.accent.gradient).cornerRadius(2)
                        .accessibilityLabel(Text(verbatim: p.start.formatted(xAxisSpokenFormat)))
                        .accessibilityValue(Text("\(Int(p.avgMl.rounded())) ml"))
                }
                ForEach(trendPts) { t in
                    LineMark(x: .value("Tag", t.date), y: .value("ml", t.value), series: .value("Reihe", "Trend"))
                        .foregroundStyle(Color.primary.opacity(0.65))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
                        .accessibilityHidden(true)
                }
            }
            .chartXAxis { AxisMarks(values: xAxisValues) { _ in AxisValueLabel(format: xAxisLabelFormat); AxisGridLine(stroke: StrokeStyle(lineWidth: 0.2)) } }
            .chartYAxis { AxisMarks { _ in AxisValueLabel(); AxisGridLine(stroke: StrokeStyle(lineWidth: 0.2, dash: [4])) } }
            .frame(height: 150)
            trendCaption(trend)
        }
        .padding(16).background(Color.cardBg, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.pillBorder, lineWidth: 0.5))
    }

    private var toiletCountChart: some View {
        let pts = chartPoints
        let unit = chartUnit
        let trend = StatsTrend.trend(pts) { $0.avgVisits }
        let trendPts = trend?.points ?? []
        return VStack(alignment: .leading, spacing: 8) {
            chartTitle(String(localized: "visits_per_day"))
            Chart {
                ForEach(pts) { p in
                    // Nebeneinander statt gestapelt — die Stapelung mischte
                    // Urin- und Stuhl-Gänge und widersprach der Tagesübersicht.
                    BarMark(x: .value("Tag", p.start, unit: unit), y: .value("Anzahl", p.avgVisits))
                        .foregroundStyle(Color.accent.gradient).cornerRadius(2)
                        .position(by: .value("Art", "gesamt"))
                        .accessibilityLabel(Text(verbatim: "\(p.start.formatted(xAxisSpokenFormat)), \(String(localized: "Gänge gesamt"))"))
                        .accessibilityValue(Text(verbatim: p.avgVisits.formatted(.number.precision(.fractionLength(0...1)))))
                    if p.avgBowel > 0 {
                        BarMark(x: .value("Tag", p.start, unit: unit), y: .value("Anzahl", p.avgBowel))
                            .foregroundStyle(Color.bowel.gradient).cornerRadius(2)
                            .position(by: .value("Art", "stuhl"))
                            .accessibilityLabel(Text(verbatim: "\(p.start.formatted(xAxisSpokenFormat)), \(String(localized: "davon mit Stuhl"))"))
                            .accessibilityValue(Text(verbatim: p.avgBowel.formatted(.number.precision(.fractionLength(0...1)))))
                    }
                }
                ForEach(trendPts) { t in
                    LineMark(x: .value("Tag", t.date), y: .value("Anzahl", t.value), series: .value("Reihe", "Trend"))
                        .foregroundStyle(Color.primary.opacity(0.65))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
                        .accessibilityHidden(true)
                }
            }
            .chartXAxis { AxisMarks(values: xAxisValues) { _ in AxisValueLabel(format: xAxisLabelFormat); AxisGridLine(stroke: StrokeStyle(lineWidth: 0.2)) } }
            .chartYAxis { AxisMarks { _ in AxisValueLabel(); AxisGridLine(stroke: StrokeStyle(lineWidth: 0.2, dash: [4])) } }
            .frame(height: 150)
            trendCaption(trend)
            HStack(spacing: 14) {
                HStack(spacing: 4) { Circle().fill(Color.accent).frame(width: 6, height: 6); Text(String(localized: "Gänge gesamt")).font(.caption2).foregroundStyle(Color.subtleText) }
                HStack(spacing: 4) { Circle().fill(Color.bowel).frame(width: 6, height: 6); Text(String(localized: "davon mit Stuhl")).font(.caption2).foregroundStyle(Color.subtleText) }
            }.frame(maxWidth: .infinity)
        }
        .padding(16).background(Color.cardBg, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.pillBorder, lineWidth: 0.5))
    }

    @ViewBuilder
    private var overviewTable: some View {
        if granularity == .day { dailyTable } else { bucketTable }
    }

    /// Wochen-/Monatsübersicht ab 3 Monaten: Durchschnitt pro Tag mit Einträgen.
    private var bucketTable: some View {
        let weekly = granularity == .week
        let rows = chartPoints.filter { $0.activeDays > 0 }
        let title = weekly ? String(localized: "Wochenübersicht (Ø pro Tag)") : String(localized: "Monatsübersicht (Ø pro Tag)")
        let head = weekly ? String(localized: "Woche ab") : String(localized: "Monat")
        return VStack(alignment: .leading, spacing: 8) {
            Text(verbatim: title).font(.caption.weight(.bold)).foregroundStyle(Color.subtleText)
            VStack(spacing: 0) {
                HStack {
                    Text(verbatim: head).frame(maxWidth: .infinity, alignment: .leading)
                    Text(String(localized: "urine")).frame(width: 64, alignment: .trailing)
                    Text("Gänge").frame(width: 46, alignment: .trailing)
                    Text(String(localized: "stool")).frame(width: 42, alignment: .trailing)
                }.font(.caption2.weight(.bold)).foregroundStyle(Color.subtleText).padding(.bottom, 6)
                Divider()
                ForEach(rows) { p in
                    HStack {
                        Text(verbatim: weekly
                             ? p.start.formatted(.dateTime.day(.twoDigits).month(.twoDigits))
                             : p.start.formatted(.dateTime.month(.abbreviated).year(.twoDigits)))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(Int(p.avgMl.rounded())) ml").foregroundStyle(Color.accent).fontWeight(.semibold).frame(width: 64, alignment: .trailing)
                        Text(verbatim: p.avgVisits.formatted(.number.precision(.fractionLength(1)))).fontWeight(.semibold).frame(width: 46, alignment: .trailing)
                        Text(verbatim: p.avgBowel.formatted(.number.precision(.fractionLength(1)))).foregroundStyle(Color.bowel).fontWeight(.semibold).frame(width: 42, alignment: .trailing)
                    }.font(.caption).monospacedDigit().padding(.vertical, 5)
                    Divider()
                }
            }
        }
        .padding(16).background(Color.cardBg, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.pillBorder, lineWidth: 0.5))
    }

    private var dailyTable: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(String(localized: "daily_overview")).font(.caption.weight(.bold)).foregroundStyle(Color.subtleText)
            VStack(spacing: 0) {
                HStack {
                    Text("Tag").frame(maxWidth: .infinity, alignment: .leading)
                    Text(String(localized: "urine")).frame(width: 60, alignment: .trailing)
                    Text("Gänge").frame(width: 42, alignment: .trailing)
                    Text(String(localized: "stool")).frame(width: 42, alignment: .trailing)
                }.font(.caption2.weight(.bold)).foregroundStyle(Color.subtleText).padding(.bottom, 6)
                Divider()
                ForEach(activeDays) { day in
                    HStack {
                        Text(day.date.formatted(.dateTime.day(.twoDigits).month(.twoDigits))).frame(maxWidth: .infinity, alignment: .leading)
                        Text("\(day.totalMl) ml").foregroundStyle(Color.accent).fontWeight(.semibold).frame(width: 60, alignment: .trailing)
                        Text("\(day.visitCount)").fontWeight(.semibold).frame(width: 42, alignment: .trailing)
                        Text("\(day.bowelCount)").foregroundStyle(Color.bowel).fontWeight(.semibold).frame(width: 42, alignment: .trailing)
                    }.font(.caption).monospacedDigit().padding(.vertical, 5)
                    Divider()
                }
            }
        }
        .padding(16).background(Color.cardBg, in: .rect(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.pillBorder, lineWidth: 0.5))
    }

    private var exportButton: some View {
        HStack(spacing: 10) {
            Button(action: exportStats) {
                HStack {
                    Image(systemName: "tablecells")
                    Text("CSV")
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Color.accent, in: .rect(cornerRadius: 8))
                .foregroundStyle(Color.pillActiveText)
            }
            Button(action: exportPDF) {
                HStack {
                    Image(systemName: "doc.richtext")
                    Text("PDF")
                }
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Color.accent, in: .rect(cornerRadius: 8))
                .foregroundStyle(Color.pillActiveText)
            }
        }
    }

    private func exportPDF() {
        let df = DateFormatter()
        df.dateFormat = "dd.MM.yyyy"
        let tf = DateFormatter()
        tf.dateFormat = "dd.MM.yyyy HH:mm"

        let pw: CGFloat = 595  // A4 width
        let ph: CGFloat = 842  // A4 height
        let m: CGFloat = 40    // margin
        let cw = pw - 2 * m    // content width
        // PDF ist immer "hell" — KEINE dynamischen Systemfarben (.label, .systemGray6,
        // .separator) verwenden: die lösen im Dunkelmodus der App zu Weiß/Dunkelgrau
        // auf und machen das Protokoll unlesbar. Nur feste Farben.
        let inkColor = UIColor(white: 0.12, alpha: 1)      // statt .label
        let stripeColor = UIColor(white: 0.94, alpha: 1)   // statt .systemGray6
        let ruleColor = UIColor(white: 0.78, alpha: 1)     // statt .separator
        let orange = UIColor(red: 0.91, green: 0.57, blue: 0.23, alpha: 1)
        let purple = UIColor(red: 0.61, green: 0.49, blue: 0.78, alpha: 1)

        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: pw, height: ph))

        let data = renderer.pdfData { ctx in
            func newPage() -> CGFloat { ctx.beginPage(); drawFooter(); return m }

            func drawFooter() {
                let f: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 8), .foregroundColor: UIColor.gray]
                "Blase & Darm Manager — blaseunddarm.de — Erstellt am \(df.string(from: .now))".draw(at: CGPoint(x: m, y: ph - 30), withAttributes: f)
            }

            func drawLine(at y: CGFloat, color: UIColor? = nil) {
                let p = UIBezierPath()
                p.move(to: CGPoint(x: m, y: y))
                p.addLine(to: CGPoint(x: pw - m, y: y))
                (color ?? ruleColor).setStroke()
                p.lineWidth = 0.5
                p.stroke()
            }

            func drawRect(x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat, color: UIColor) {
                let r = UIBezierPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: 4)
                color.setFill()
                r.fill()
            }

            // Page 1
            var y = newPage()

            // Header bar
            drawRect(x: 0, y: 0, w: pw, h: 80, color: orange)
            let logoAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 22), .foregroundColor: UIColor.white]
            "Blase & Darm Manager".draw(at: CGPoint(x: m, y: 28), withAttributes: logoAttrs)
            let headerSub: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.white.withAlphaComponent(0.8)]
            "Toiletten-Protokoll — Statistik-Report".draw(at: CGPoint(x: m, y: 55), withAttributes: headerSub)
            y = 100

            // Report info
            let infoAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.darkGray]
            let boldInfoAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 11), .foregroundColor: UIColor.darkGray]
            "Zeitraum:".draw(at: CGPoint(x: m, y: y), withAttributes: boldInfoAttrs)
            range.rawValue.draw(at: CGPoint(x: m + 70, y: y), withAttributes: infoAttrs)
            "Tage mit Daten:".draw(at: CGPoint(x: 300, y: y), withAttributes: boldInfoAttrs)
            "\(activeDays.count)".draw(at: CGPoint(x: 410, y: y), withAttributes: infoAttrs)
            y += 18
            "Erstellt:".draw(at: CGPoint(x: m, y: y), withAttributes: boldInfoAttrs)
            df.string(from: .now).draw(at: CGPoint(x: m + 70, y: y), withAttributes: infoAttrs)
            "Einträge gesamt:".draw(at: CGPoint(x: 300, y: y), withAttributes: boldInfoAttrs)
            "\(summaries.reduce(0) { $0 + $1.visitCount })".draw(at: CGPoint(x: 410, y: y), withAttributes: infoAttrs)
            y += 30

            drawLine(at: y)
            y += 15

            // Averages boxes
            let boxW = (cw - 20) / 3
            let boxH: CGFloat = 55

            // Urin box
            drawRect(x: m, y: y, w: boxW, h: boxH, color: orange.withAlphaComponent(0.1))
            let boxLabel: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.gray]
            let boxValue: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 22), .foregroundColor: orange]
            "⌀ Urin / Tag".draw(at: CGPoint(x: m + 10, y: y + 8), withAttributes: boxLabel)
            "\(avgMl) ml".draw(at: CGPoint(x: m + 10, y: y + 25), withAttributes: boxValue)

            // Gänge box
            let bx2 = m + boxW + 10
            drawRect(x: bx2, y: y, w: boxW, h: boxH, color: stripeColor)
            let boxValue2: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 22), .foregroundColor: inkColor]
            "⌀ Gänge / Tag".draw(at: CGPoint(x: bx2 + 10, y: y + 8), withAttributes: boxLabel)
            String(format: "%.1f", avgCount).draw(at: CGPoint(x: bx2 + 10, y: y + 25), withAttributes: boxValue2)

            // Stuhl box
            let bx3 = m + 2 * (boxW + 10)
            drawRect(x: bx3, y: y, w: boxW, h: boxH, color: purple.withAlphaComponent(0.1))
            let boxValue3: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 22), .foregroundColor: purple]
            "⌀ Stuhl / Tag".draw(at: CGPoint(x: bx3 + 10, y: y + 8), withAttributes: boxLabel)
            String(format: "%.1f", avgBowel).draw(at: CGPoint(x: bx3 + 10, y: y + 25), withAttributes: boxValue3)

            y += boxH + 25

            // Auffälligkeiten (HWI-Frühwarnung) — nur wenn im Zeitraum vorhanden
            // Dauermedikation (4.12): aktive Medikamentenliste im Berichtskopf —
            // PDF bleibt bewusst deutsch (Datenformat-Regel wie CSV).
            let medSettings = MedicationSettings.load()
            if medSettings.enabled && !medSettings.medications.isEmpty {
                let medTitle: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 14), .foregroundColor: inkColor]
                "Medikation".draw(at: CGPoint(x: m, y: y), withAttributes: medTitle)
                y += 20
                let medLine: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 10), .foregroundColor: UIColor.darkGray]
                for med in medSettings.medications where !med.name.trimmingCharacters(in: .whitespaces).isEmpty {
                    let times = med.times.sorted().map { String(format: "%02d:%02d", $0 / 60, $0 % 60) }.joined(separator: ", ")
                    let line = med.times.isEmpty ? "\(med.name) — bei Bedarf" : "\(med.name) — \(times) Uhr"
                    line.draw(at: CGPoint(x: m + 4, y: y), withAttributes: medLine)
                    y += 14
                }
                y += 10
            }

            let rangeStart = Calendar.current.date(byAdding: .day, value: -range.days, to: .now) ?? .distantPast
            let symptomEntries = store.entries
                .filter { $0.timestamp >= rangeStart && !($0.symptoms ?? []).isEmpty }
                .sorted { $0.timestamp < $1.timestamp }
            if !symptomEntries.isEmpty {
                let red = UIColor(red: 0.78, green: 0.29, blue: 0.24, alpha: 1)
                let warnTitle: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 14), .foregroundColor: red]
                "Auffälligkeiten im Zeitraum".draw(at: CGPoint(x: m, y: y), withAttributes: warnTitle)
                y += 20
                let warnLine: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 10), .foregroundColor: UIColor.darkGray]
                for e in symptomEntries.prefix(8) {
                    let syms = (e.symptoms ?? []).map(\.rawValue).joined(separator: ", ")
                    "\(tf.string(from: e.timestamp)) — \(syms)".draw(at: CGPoint(x: m + 4, y: y), withAttributes: warnLine)
                    y += 14
                }
                if symptomEntries.count > 8 {
                    "… und \(symptomEntries.count - 8) weitere".draw(at: CGPoint(x: m + 4, y: y), withAttributes: warnLine)
                    y += 14
                }
                y += 10
            }

            // Section: Daily overview
            let sectionAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 14), .foregroundColor: orange]
            "Tagesübersicht".draw(at: CGPoint(x: m, y: y), withAttributes: sectionAttrs)
            y += 25

            // Table header
            let thAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 10), .foregroundColor: UIColor.white]
            drawRect(x: m, y: y, w: cw, h: 22, color: UIColor.darkGray)
            "Datum".draw(at: CGPoint(x: m + 8, y: y + 5), withAttributes: thAttrs)
            "Urin (ml)".draw(at: CGPoint(x: 180, y: y + 5), withAttributes: thAttrs)
            "Gänge".draw(at: CGPoint(x: 280, y: y + 5), withAttributes: thAttrs)
            "Stuhl".draw(at: CGPoint(x: 360, y: y + 5), withAttributes: thAttrs)
            "Urinfarben".draw(at: CGPoint(x: 430, y: y + 5), withAttributes: thAttrs)
            y += 24

            // Table rows
            let tdAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .regular), .foregroundColor: inkColor]
            let tdBold: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold), .foregroundColor: orange]
            let tdPurple: [NSAttributedString.Key: Any] = [.font: UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold), .foregroundColor: purple]
            let tdSmall: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 8), .foregroundColor: UIColor.gray]

            for (i, day) in activeDays.enumerated() {
                if y > ph - 60 { y = newPage() }

                // Alternating row background
                if i % 2 == 0 {
                    drawRect(x: m, y: y - 2, w: cw, h: 18, color: stripeColor.withAlphaComponent(0.5))
                }

                df.string(from: day.date).draw(at: CGPoint(x: m + 8, y: y), withAttributes: tdAttrs)
                "\(day.totalMl)".draw(at: CGPoint(x: 180, y: y), withAttributes: tdBold)
                "\(day.visitCount)".draw(at: CGPoint(x: 280, y: y), withAttributes: tdAttrs)
                "\(day.bowelCount)".draw(at: CGPoint(x: 360, y: y), withAttributes: tdPurple)

                // Color summary
                let dayEntries = summaries.first { $0.date == day.date }?.entries ?? []
                let colors = dayEntries.compactMap { $0.urineColor != .none ? $0.urineColor.localizedName : nil }
                if !colors.isEmpty {
                    let colorStr = Array(Set(colors)).joined(separator: ", ")
                    colorStr.draw(at: CGPoint(x: 430, y: y), withAttributes: tdSmall)
                }

                y += 18
            }

            y += 20
            if y > ph - 150 { y = newPage() }

            // Section: Detailed entries
            drawLine(at: y)
            y += 15
            "Einzeleinträge".draw(at: CGPoint(x: m, y: y), withAttributes: sectionAttrs)
            y += 25

            // Detail table header
            drawRect(x: m, y: y, w: cw, h: 22, color: UIColor.darkGray)
            "Datum & Uhrzeit".draw(at: CGPoint(x: m + 8, y: y + 5), withAttributes: thAttrs)
            "ml".draw(at: CGPoint(x: 200, y: y + 5), withAttributes: thAttrs)
            "Farbe".draw(at: CGPoint(x: 260, y: y + 5), withAttributes: thAttrs)
            "Stuhl".draw(at: CGPoint(x: 340, y: y + 5), withAttributes: thAttrs)
            "Bristol".draw(at: CGPoint(x: 400, y: y + 5), withAttributes: thAttrs)
            "Notiz".draw(at: CGPoint(x: 460, y: y + 5), withAttributes: thAttrs)
            y += 24

            let allEntries = summaries.flatMap(\.entries).sorted { $0.timestamp > $1.timestamp }
            for (i, entry) in allEntries.enumerated() {
                if y > ph - 60 { y = newPage() }

                if i % 2 == 0 {
                    drawRect(x: m, y: y - 2, w: cw, h: 16, color: stripeColor.withAlphaComponent(0.5))
                }

                tf.string(from: entry.timestamp).draw(at: CGPoint(x: m + 8, y: y), withAttributes: tdAttrs)
                if entry.urineMl > 0 {
                    "\(entry.urineMl)".draw(at: CGPoint(x: 200, y: y), withAttributes: tdBold)
                }
                if entry.urineColor != .none {
                    entry.urineColor.localizedName.draw(at: CGPoint(x: 260, y: y), withAttributes: tdSmall)
                }
                if entry.bowel {
                    "Ja".draw(at: CGPoint(x: 340, y: y), withAttributes: tdPurple)
                }
                if entry.bristolType != .none {
                    entry.bristolType.label.draw(at: CGPoint(x: 400, y: y), withAttributes: tdSmall)
                }
                if !entry.note.isEmpty {
                    let note = String(entry.note.prefix(15))
                    note.draw(at: CGPoint(x: 460, y: y), withAttributes: tdSmall)
                }
                y += 16
            }

            // Disclaimer
            y += 20
            if y > ph - 60 { y = newPage() }
            drawLine(at: y)
            y += 10
            let disclaimerAttrs: [NSAttributedString.Key: Any] = [.font: UIFont.italicSystemFont(ofSize: 8), .foregroundColor: UIColor.gray]
            "Diese Daten dienen der Selbstbeobachtung und ersetzen keine ärztliche Beratung.".draw(at: CGPoint(x: m, y: y), withAttributes: disclaimerAttrs)
        }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Blase_Darm_Statistik_\(df.string(from: .now)).pdf")
        try? data.write(to: url)
        shareFile(url)
    }

    private func exportStats() {
        let df = DateFormatter()
        df.dateFormat = "dd.MM.yyyy"
        let tf = DateFormatter()
        tf.dateFormat = "dd.MM.yyyy;HH:mm"

        var csv = "Datum;Uhrzeit;Urin_ml;Urinfarbe;Stuhlgang;Bristol;Notiz;Medikamente\n"

        // Individual entries (not just daily summaries)
        let allEntries = summaries.flatMap(\.entries).sorted { $0.timestamp > $1.timestamp }
        for entry in allEntries {
            let dateTime = tf.string(from: entry.timestamp)
            let color = entry.urineColor != .none ? entry.urineColor.localizedName : ""
            let bowelStr = entry.bowel ? "Ja" : "Nein"
            let bristol = entry.bristolType != .none ? entry.bristolType.label : ""
            let note = entry.note.replacingOccurrences(of: ";", with: ",")
            let meds = (entry.medications ?? []).joined(separator: ", ").replacingOccurrences(of: ";", with: ",")
            csv += "\(dateTime);\(entry.urineMl);\(color);\(bowelStr);\(bristol);\(note);\(meds)\n"
        }

        // Add summary section
        csv += "\n\nZusammenfassung;\(range.rawValue)\n"
        csv += "Tage mit Daten;\(activeDays.count)\n"
        csv += "Durchschnitt Urin/Tag;\(avgMl) ml\n"
        csv += "Durchschnitt Gänge/Tag;\(String(format: "%.1f", avgCount))\n"
        csv += "Durchschnitt Stuhl/Tag;\(String(format: "%.1f", avgBowel))\n"
        csv += "\nTagesübersicht\n"
        csv += "Datum;Urin_ml;Gänge;Stuhlgang\n"
        for day in activeDays {
            csv += "\(df.string(from: day.date));\(day.totalMl);\(day.visitCount);\(day.bowelCount)\n"
        }

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Blase_Darm_Export_\(df.string(from: .now)).csv")
        try? csv.write(to: url, atomically: true, encoding: .utf8)
        shareFile(url)
    }

    private func shareFile(_ url: URL) {
        let av = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
           let root = scene.windows.first?.rootViewController {
            if let popover = av.popoverPresentationController {
                popover.sourceView = root.view
                popover.sourceRect = CGRect(x: root.view.bounds.midX, y: root.view.bounds.midY, width: 0, height: 0)
            }
            root.present(av, animated: true)
        }
    }
}

#Preview { StatsView().environment(DataStore()) }

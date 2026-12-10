import SwiftUI

// MARK: - Accessibility Helpers

extension View {
    /// Ensures minimum tap target of 44x44 points (Apple HIG)
    func accessibleTapTarget() -> some View {
        self.frame(minWidth: 44, minHeight: 44)
    }

    /// Adds accessibility label and hint for buttons
    func accessibleButton(label: String, hint: String? = nil) -> some View {
        self
            .accessibilityLabel(label)
            .accessibilityHint(hint ?? "")
            .accessibilityAddTraits(.isButton)
    }

    /// Groups child elements for VoiceOver
    func accessibleGroup(label: String) -> some View {
        self
            .accessibilityElement(children: .combine)
            .accessibilityLabel(label)
    }
}

// MARK: - Large Button Style (for motor impairments)

struct LargeButtonStyle: ButtonStyle {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(configuration.isPressed ? color.opacity(0.8) : color, in: .rect(cornerRadius: 12))
            .foregroundStyle(Color.pillActiveText)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.1), value: configuration.isPressed)
    }
}

// MARK: - Accessible Quick Value Button

struct AccessibleQuickValueButton: View {
    let value: Int
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("\(value)")
                .font(.body.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(isSelected ? Color.pillActiveBg : Color.clear, in: .capsule)
                .foregroundStyle(isSelected ? Color.pillActiveText : .primary)
                .overlay(Capsule().stroke(isSelected ? Color.clear : Color.pillBorder, lineWidth: 1))
        }
        .accessibilityLabel("\(value) Milliliter")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Accessible Color Picker

struct AccessibleColorButton: View {
    let color: UrineColor
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(color.emoji).font(.title3)
                Text(color.localizedName).scaledFont(9, relativeTo: .caption2).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(isSelected ? Color.pillActiveBg : Color.clear, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(isSelected ? Color.clear : Color.pillBorder, lineWidth: 1))
            .foregroundStyle(isSelected ? Color.pillActiveText : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Urinfarbe \(color.localizedName)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Accessible Bristol Button

struct AccessibleBristolButton: View {
    let type: BristolType
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(type.emoji).font(.title3)
                Text(type.label).scaledFont(9, relativeTo: .caption2).lineLimit(1).minimumScaleFactor(0.7)
                Text(type.shortDesc).scaledFont(9, relativeTo: .caption2).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(isSelected ? Color.bowel.opacity(0.15) : Color.clear, in: .rect(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(isSelected ? Color.bowel.opacity(0.4) : Color.pillBorder, lineWidth: 1))
            .foregroundStyle(isSelected ? Color.bowel : .primary)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: "\(type.label): \(type.shortDesc). \(type.category)"))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - Summary Accessibility

extension View {
    func accessibleSummary(ml: Int, bowel: Int, count: Int, drink: Int? = nil) -> some View {
        self.accessibilityElement(children: .ignore)
            .accessibilityLabel(drink.map { d in
                Text("Tagesübersicht: \(ml) Milliliter Urin, \(bowel) mal Stuhlgang, \(d) Milliliter getrunken, \(count) Einträge")
            } ?? Text("Tagesübersicht: \(ml) Milliliter Urin, \(bowel) mal Stuhlgang, \(count) Einträge"))
    }
}

// MARK: - Skalierende Schrift (4.26)

/// Feste Punktgröße, die trotzdem mit der Textgröße aus den iOS-Einstellungen
/// mitwächst. Ersatz für `.font(.system(size:))`, das nicht skaliert.
private struct ScaledFont: ViewModifier {
    @ScaledMetric private var size: CGFloat
    let weight: Font.Weight
    let design: Font.Design

    init(size: CGFloat, weight: Font.Weight, design: Font.Design, relativeTo style: Font.TextStyle) {
        _size = ScaledMetric(wrappedValue: size, relativeTo: style)
        self.weight = weight
        self.design = design
    }

    func body(content: Content) -> some View {
        content.font(.system(size: size, weight: weight, design: design))
    }
}

extension View {
    func scaledFont(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default,
                    relativeTo style: Font.TextStyle = .body) -> some View {
        modifier(ScaledFont(size: size, weight: weight, design: design, relativeTo: style))
    }

    /// Kacheln in festen Rastern (Bristol, Urinfarbe) wachsen bis zur ersten
    /// Bedienungshilfen-Größe mit — darüber würden sie das Raster sprengen.
    func tileTypeLimit() -> some View {
        dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// Auswahl-Kachel für VoiceOver: eigenes Label statt Emoji-Vorlesen,
    /// Ausgewählt-Status als Trait.
    func selectionTile(_ label: Text, selected: Bool) -> some View {
        accessibilityLabel(label)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Warnzeile: rot UND mit Warnsymbol — die Information hängt nicht allein an der Farbe.
    func warnStatus(_ warn: Bool) -> some View {
        modifier(WarnStatus(warn: warn))
    }
}

private struct WarnStatus: ViewModifier {
    let warn: Bool
    func body(content: Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if warn {
                Image(systemName: "exclamationmark.triangle.fill")
                    .imageScale(.small)
                    .accessibilityLabel(Text("Achtung"))
            }
            content
        }
        .foregroundStyle(warn ? Color.red : Color.secondary)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Vorlesbare Dauer (4.26)

enum SpokenTime {
    /// "1 Stunde, 23 Minuten" statt "1:23" — VoiceOver liest Uhrzeit-Formate falsch.
    static func duration(_ seconds: TimeInterval) -> String {
        let s = max(0, seconds.rounded())
        let allowed: Set<Duration.UnitsFormatStyle.Unit> = s >= 3600 ? [.hours, .minutes] : (s >= 60 ? [.minutes] : [.seconds])
        return Duration.seconds(s).formatted(.units(allowed: allowed, width: .wide))
    }
}

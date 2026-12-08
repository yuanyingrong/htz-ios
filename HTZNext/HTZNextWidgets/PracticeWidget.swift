import QuickNotesCore
import SwiftUI
import WidgetKit

struct PracticeEntryValue: TimelineEntry {
    let date: Date
    /// `nil` when nobody is signed in.
    let today: PracticeToday?
}

struct PracticeProvider: TimelineProvider {
    func placeholder(in context: Context) -> PracticeEntryValue {
        PracticeEntryValue(date: Date(), today: PracticeToday(score: 72, points: [
            .sleep: 18, .zuo: 14, .zhan: 9, .emotion: 12, .classic: 6, .diet: 8, .move: 3,
        ]))
    }

    func getSnapshot(in context: Context, completion: @escaping (PracticeEntryValue) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PracticeEntryValue>) -> Void) {
        // Today's score starts again at midnight, so ask for a new entry then. The app also reloads
        // the widget whenever a day is saved or a 宽两秒 is added or removed.
        completion(Timeline(entries: [current()], policy: .after(NoteCalendar.endOfDay(Date()))))
    }

    private func current() -> PracticeEntryValue {
        PracticeEntryValue(date: Date(), today: PracticeReader.today())
    }
}

private let accent = Color(red: 0.42, green: 0.58, blue: 0.47)

struct PracticeWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: PracticeEntryValue

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular
            case .systemMedium: medium
            default: small
            }
        }
        // Tapping anywhere opens the 养气功课 page.
        .widgetURL(QuickNotesLink.practice.url)
    }

    // MARK: Home screen

    private var small: some View {
        VStack(spacing: 6) {
            Text(QuickNotesWidgetCopy.practiceTitle)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            if let today = entry.today {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(today.score)")
                        .font(.system(size: 44, weight: .light))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text(QuickNotesWidgetCopy.practiceUnit)
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                Text(today.phrase)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Seals(today: today, size: 16, spacing: 2)
            } else {
                signedOut
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private var medium: some View {
        HStack(alignment: .center, spacing: 18) {
            if let today = entry.today {
                VStack(alignment: .leading, spacing: 4) {
                    Text(QuickNotesWidgetCopy.practiceTitle)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text("\(today.score)")
                            .font(.system(size: 50, weight: .light))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text(QuickNotesWidgetCopy.practiceUnit)
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                    }
                    Text(today.phrase)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // Seven items in two columns. Each bar only shows how far that item has come.
                let kinds = PracticeKind.allCases
                HStack(alignment: .top, spacing: 14) {
                    column(Array(kinds.prefix(4)), today)
                    column(Array(kinds.dropFirst(4)), today)
                }
                .frame(maxWidth: .infinity)
            } else {
                signedOut
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private func column(_ kinds: [PracticeKind], _ today: PracticeToday) -> some View {
        VStack(spacing: 8) {
            ForEach(kinds) { kind in
                HStack(spacing: 6) {
                    Seal(kind: kind, lit: today.isLit(kind), size: 18)
                    Bar(fraction: today.fraction(for: kind))
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var signedOut: some View {
        VStack {
            Spacer()
            Text(QuickNotesWidgetCopy.signedOut)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Lock screen

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let today = entry.today {
                Gauge(value: Double(min(max(today.score, 0), 100)) / 100) {
                    Text(QuickNotesWidgetCopy.practiceUnit)
                } currentValueLabel: {
                    Text("\(today.score)")
                        .font(.system(size: 18, weight: .medium))
                        .monospacedDigit()
                }
                .gaugeStyle(.accessoryCircularCapacity)
            } else {
                Image(systemName: "person.crop.circle.badge.questionmark")
            }
        }
        .containerBackground(.clear, for: .widget)
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(QuickNotesWidgetCopy.practiceTitle)
                .font(.system(size: 14, weight: .semibold))
                .widgetAccentable()
            if let today = entry.today {
                Text("\(QuickNotesWidgetCopy.practiceLine(score: today.score)) · \(today.phrase)")
                    .font(.system(size: 12))
                    .monospacedDigit()
                Gauge(value: Double(min(max(today.score, 0), 100)) / 100) { EmptyView() }
                    .gaugeStyle(.accessoryLinearCapacity)
            } else {
                Text(QuickNotesWidgetCopy.signedOutShort)
                    .font(.system(size: 12))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(.clear, for: .widget)
    }
}

/// A thin bar showing how far one item has come. Drawn by hand so it looks the same everywhere.
private struct Bar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.18))
                Capsule()
                    .fill(accent)
                    .frame(width: proxy.size.width * min(max(fraction, 0), 1))
            }
        }
        .frame(height: 5)
    }
}

/// One 印章 for one item: lit once the item has any points, otherwise a quiet outline.
private struct Seal: View {
    let kind: PracticeKind
    let lit: Bool
    let size: CGFloat

    var body: some View {
        Text(kind.sealCharacter)
            .font(.system(size: size * 0.62, weight: .medium))
            .foregroundStyle(lit ? Color.white : Color.secondary)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(lit ? accent : Color.secondary.opacity(0.15))
            )
    }
}

/// The seven seals in a row.
private struct Seals: View {
    let today: PracticeToday
    let size: CGFloat
    let spacing: CGFloat

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(PracticeKind.allCases) { kind in
                Seal(kind: kind, lit: today.isLit(kind), size: size)
            }
        }
    }
}

struct PracticeWidget: Widget {
    static let kind = "cn.org.htz.next.practice"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: PracticeProvider()) { entry in
            PracticeWidgetView(entry: entry)
        }
        .configurationDisplayName("养气功课")
        .description("看今天的功课得了多少分，点一下打开养气功课。")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

import QuickNotesCore
import SwiftUI
import WidgetKit

struct DeedEntryValue: TimelineEntry {
    let date: Date
    /// `nil` when nobody is signed in.
    let stats: NoteStats?
}

struct DeedProvider: TimelineProvider {
    func placeholder(in context: Context) -> DeedEntryValue {
        DeedEntryValue(date: Date(), stats: NoteStats(today: 3, total: 120))
    }

    func getSnapshot(in context: Context, completion: @escaping (DeedEntryValue) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : current())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<DeedEntryValue>) -> Void) {
        // Today's count starts again at midnight, so ask for a new entry then. The app also reloads
        // the widget whenever a deed is added, changed or deleted.
        completion(Timeline(entries: [current()], policy: .after(NoteCalendar.endOfDay(Date()))))
    }

    private func current() -> DeedEntryValue {
        DeedEntryValue(date: Date(), stats: DeedCounter.stats())
    }
}

private let accent = Color(red: 0.74, green: 0.30, blue: 0.25)

struct DeedWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: DeedEntryValue

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular
            default: small
            }
        }
        // 善本要输入文字，小组件里做不了，所以点一下打开善本页（编辑器就在页面顶部）。
        .widgetURL(QuickNotesLink.deed.url)
    }

    private var small: some View {
        VStack(spacing: 6) {
            Text(QuickNotesWidgetCopy.deedTitle)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            if let stats = entry.stats {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(stats.today)")
                        .font(.system(size: 44, weight: .light))
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(stats.today > 0 ? accent : Color.primary)
                        .contentTransition(.numericText())
                    Text(QuickNotesWidgetCopy.deedUnit)
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                Text(QuickNotesWidgetCopy.deedTodayLabel)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text(QuickNotesWidgetCopy.deedTotal(stats.total))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                Spacer()
                Text(QuickNotesWidgetCopy.signedOut)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Spacer()
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let stats = entry.stats {
                VStack(spacing: 0) {
                    Text("\(stats.today)")
                        .font(.system(size: 22, weight: .medium))
                        .monospacedDigit()
                    Text(QuickNotesWidgetCopy.deedTitle)
                        .font(.system(size: 10))
                }
            } else {
                Image(systemName: "person.crop.circle.badge.questionmark")
            }
        }
        .containerBackground(.clear, for: .widget)
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(QuickNotesWidgetCopy.deedTitle)
                .font(.system(size: 14, weight: .semibold))
                .widgetAccentable()
            if let stats = entry.stats {
                Text(QuickNotesWidgetCopy.deedLine(today: stats.today))
                    .font(.system(size: 12))
                    .monospacedDigit()
                Text(QuickNotesWidgetCopy.deedTotal(stats.total))
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            } else {
                Text(QuickNotesWidgetCopy.signedOutShort)
                    .font(.system(size: 12))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .containerBackground(.clear, for: .widget)
    }
}

struct DeedWidget: Widget {
    static let kind = "cn.org.htz.next.deed"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: DeedProvider()) { entry in
            DeedWidgetView(entry: entry)
        }
        .configurationDisplayName("善本")
        .description("看今天记了几条、一共记了多少，点一下去记。")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

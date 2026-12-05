import QuickNotesCore
import SwiftUI
import WidgetKit
import AppIntents

struct WaitWidgetConfigIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource = "宽两秒小组件"
    static var description = IntentDescription("可自定义小组件顶部标题；留空时自动显示当前阶段（宽两秒 / 成人成己 / 大小先后）。")

    @Parameter(title: "自定义标题", default: "")
    var customTitle: String
}

struct WaitEntryValue: TimelineEntry {
    let date: Date
    let title: String
    /// `nil` when nobody is signed in.
    let progress: WaitProgress?
    let total: Int
}

struct WaitProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> WaitEntryValue {
        WaitEntryValue(date: Date(), title: WaitStage.wide.title, progress: WaitProgress(today: 7, goal: 20), total: 120)
    }

    func snapshot(for configuration: WaitWidgetConfigIntent, in context: Context) async -> WaitEntryValue {
        context.isPreview ? placeholder(in: context) : current(for: configuration)
    }

    func timeline(for configuration: WaitWidgetConfigIntent, in context: Context) async -> Timeline<WaitEntryValue> {
        // Today's count starts again at midnight, so ask for a new entry then.
        let midnight = NoteCalendar.endOfDay(Date())
        return Timeline(entries: [current(for: configuration)], policy: .after(midnight))
    }

    private func current(for configuration: WaitWidgetConfigIntent) -> WaitEntryValue {
        let custom = configuration.customTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let stage = QuickNotesShared.stage(for: QuickNotesShared.account) ?? .wide
        return WaitEntryValue(
            date: Date(),
            title: custom.isEmpty ? stage.title : custom,
            progress: WaitCounter.progress(),
            total: WaitCounter.stats()?.total ?? 0
        )
    }
}

private let accent = Color(red: 0.75, green: 0.54, blue: 0.29)

struct WaitWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: WaitEntryValue

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular: circular
            case .accessoryRectangular: rectangular
            default: small
            }
        }
        // Tapping anywhere except the +1 button opens the 宽两秒 page. The +1 button keeps recording
        // one tap without opening the app.
        .widgetURL(QuickNotesLink.wait.url)
    }

    private var small: some View {
        VStack(spacing: 6) {
            Text(entry.title)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if let progress = entry.progress {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(progress.today)")
                        .font(.system(size: 40, weight: .light))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                    Text("/ \(progress.goal)")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                ProgressView(value: progress.fraction)
                    .tint(accent)
                Text("总 \(entry.total) 次")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Button(intent: AddWaitIntent()) {
                    Text("+1")
                        .font(.system(size: 15, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 28)
                }
                .buttonStyle(.borderedProminent)
                .tint(accent)
            } else {
                Spacer()
                Text("请先在黄庭书院登录")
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
            if let progress = entry.progress {
                Button(intent: AddWaitIntent()) {
                    Gauge(value: progress.fraction) {
                        Text("+1")
                    } currentValueLabel: {
                        Text("\(progress.today)")
                            .font(.system(size: 18, weight: .medium))
                            .monospacedDigit()
                    }
                    .gaugeStyle(.accessoryCircularCapacity)
                }
                .buttonStyle(.plain)
            } else {
                Image(systemName: "person.crop.circle.badge.questionmark")
            }
        }
        .containerBackground(.clear, for: .widget)
    }

    private var rectangular: some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.title)
                    .font(.system(size: 14, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .widgetAccentable()
                if let progress = entry.progress {
                    Text("今日 \(progress.today) / \(progress.goal) 次")
                        .font(.system(size: 12))
                        .monospacedDigit()
                    Text("总 \(entry.total) 次")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Gauge(value: progress.fraction) { EmptyView() }
                        .gaugeStyle(.accessoryLinearCapacity)
                } else {
                    Text("请先登录")
                        .font(.system(size: 12))
                }
            }
            Spacer(minLength: 4)
            if entry.progress != nil {
                Button(intent: AddWaitIntent()) {
                    Text("+1")
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: 40, height: 40)
                        .background(Circle().strokeBorder(.primary, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
        }
        .containerBackground(.clear, for: .widget)
    }
}

struct WaitWidget: Widget {
    static let kind = "cn.org.htz.next.wait"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: WaitWidgetConfigIntent.self, provider: WaitProvider()) { entry in
            WaitWidgetView(entry: entry)
        }
        .configurationDisplayName("宽两秒")
        .description("看今天几次、离每天的目标多远，点一下记一次。")
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}

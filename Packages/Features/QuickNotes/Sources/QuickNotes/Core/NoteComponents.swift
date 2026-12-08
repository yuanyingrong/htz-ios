import DesignSystem
import SwiftUI
import QuickNotesCore

/// "今日 N · 累计 M" header shared by the three modules.
struct StatsCard: View {
    let unit: String
    let todayTitle: String
    let stats: NoteStats

    var body: some View {
        HStack(spacing: 0) {
            stat(todayTitle, stats.today)
            Rectangle().fill(HTZColor.divider).frame(width: 0.5, height: 36)
            stat("累计", stats.total)
        }
        .padding(.vertical, 16)
        .background(HTZColor.card)
        .clipShape(RoundedRectangle(cornerRadius: HTZRadius.md, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func stat(_ title: String, _ value: Int) -> some View {
        VStack(spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text("\(value)")
                    .font(.system(size: 30, weight: .medium))
                    .foregroundColor(HTZColor.navTitle)
                    .monospacedDigit()
                Text(unit)
                    .font(.system(size: 13))
                    .foregroundColor(HTZColor.hint)
            }
            Text(title)
                .font(.system(size: 13))
                .foregroundColor(HTZColor.hint)
        }
        .frame(maxWidth: .infinity)
    }
}

struct FieldTitle: View {
    let title: String
    var range: String?

    init(_ title: String, range: String? = nil) {
        self.title = title
        self.range = range
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(HTZColor.title)
            if let range {
                Text(range)
                    .font(.system(size: 12))
                    .foregroundColor(HTZColor.hint)
            }
        }
    }
}

/// A row of tappable choices where nothing is selected until the user picks one.
struct OptionPills: View {
    struct Option: Identifiable, Equatable {
        let value: Int
        let title: String
        var subtitle: String?
        var id: Int { value }
    }

    let options: [Option]
    let columns: Int
    @Binding var selection: Int?

    var body: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(), spacing: columns > 6 ? 4 : 8), count: columns),
            spacing: columns > 6 ? 4 : 8
        ) {
            ForEach(options) { option in
                let isSelected = selection == option.value
                Button {
                    selection = isSelected ? nil : option.value
                } label: {
                    VStack(spacing: 2) {
                        Text(option.title)
                            .font(.system(size: columns > 6 ? 14 : 15, weight: isSelected ? .semibold : .regular))
                        if let subtitle = option.subtitle {
                            Text(subtitle)
                                .font(.system(size: 12))
                        }
                    }
                    .foregroundColor(isSelected ? .white : HTZColor.title)
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: option.subtitle == nil ? 34 : 50)
                    .background(
                        RoundedRectangle(cornerRadius: HTZRadius.sm, style: .continuous)
                            .fill(isSelected ? HTZColor.statsAccent : HTZColor.page)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

/// "时间 · 补填其他时间" row: shows the date picker once the user chooses to backfill.
struct BackfillRow: View {
    let date: Date?
    var allowsReset = true
    let onToggle: () -> Void
    let onChange: (Date) -> Void

    var body: some View {
        HStack {
            Text("时间")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(HTZColor.title)
            Spacer()
            if date != nil {
                DatePicker(
                    "",
                    selection: Binding(get: { date ?? Date() }, set: onChange),
                    in: ...Date(),
                    displayedComponents: [.date, .hourAndMinute]
                )
                .labelsHidden()
            }
            if date == nil || allowsReset {
                Button(date == nil ? "补记其他时间" : "改回现在", action: onToggle)
                    .font(.system(size: 13))
                    .foregroundColor(HTZColor.statsAccent)
                    .buttonStyle(.plain)
            }
        }
    }
}

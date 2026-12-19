import ComposableArchitecture
import Foundation
import NetworkKit
import QuickNotesCore

/// The words on screen. Kept in one place so they can be reviewed together: the practice is
/// 宽两秒, never described as managing, calming or fixing emotions.
public enum WaitContent {
    /// 一句话，三个阶段同一个写法：心情来的时候，宽两秒，再 + 第四步。
    public static func tagline(_ stage: WaitStage) -> String {
        switch stage {
        case .wide: return "心情来的时候，宽两秒，再继续说话做事。"
        case .chengRen: return "心情来的时候，宽两秒，再做成人成己的事。"
        case .daXiao: return "心情来的时候，宽两秒，做事情时要分大小先后。"
        }
    }

    public typealias Step = (title: String, note: String?)

    /// 前三步：三个阶段完全相同。
    public static let sharedSteps: [Step] = [
        ("觉知心情来了", nil),
        ("用手按着内心", "内心的位置"),
        ("感受能量自由", "两秒钟"),
    ]

    /// 第四步：各阶段不同。
    public static func lastStep(_ stage: WaitStage) -> Step {
        switch stage {
        case .wide: return ("继续说话动作", nil)
        case .chengRen: return ("做成人成己的事", nil)
        case .daXiao: return ("做事情要大小先后", nil)
        }
    }

    /// 四步（取自课程示意图）。
    public static func steps(for stage: WaitStage) -> [Step] {
        sharedSteps + [lastStep(stage)]
    }

    public static let plusTitle = "次数 +1"

    /// 每天练习多少次：宽两秒 20、成人成己 30、大小先后 40。
    public static func goalText(_ stage: WaitStage) -> String { "每天练习 \(stage.dailyGoal) 次" }
    public static func goalShort(_ stage: WaitStage) -> String { "每天 \(stage.dailyGoal) 次" }

    /// Said once the day's goal is reached. Calm: no counting down, no "still missing".
    public static let goalDone = "今日目标已完成"
    public static let goalLabel = "今日目标"
    /// Shown under the running total while today is still short of the goal and yesterday's count remains.
    public static let carryHint = "今天达标才累计，否则归零"

    /// Everything the student can read on these pages, for the wording check in tests.
    static var allText: [String] {
        var text = [plusTitle, goalDone, goalLabel, carryHint] + WaitReminderCopy.allText
        text += WaitStage.allCases.flatMap { stage in
            steps(for: stage).flatMap { [$0.title, $0.note ?? ""] } + [stage.title, tagline(stage), goalText(stage), goalShort(stage)]
        }
        return text
    }
}

public struct WaitStoreClient: Sendable {
    public var all: @Sendable () -> [WaitEntry]
    public var add: @Sendable (WaitEntry) -> Void
    public var remove: @Sendable (UUID) -> Void
    /// `nil` until the student has picked a stage.
    public var stage: @Sendable () -> WaitStage?
    public var saveStage: @Sendable (WaitStage) -> Void
    /// 某一天的心得体会（没写过是空串）。
    public var note: @Sendable (Date) -> String
    public var saveNote: @Sendable (_ text: String, _ day: Date) -> Void

    public init(
        all: @escaping @Sendable () -> [WaitEntry],
        add: @escaping @Sendable (WaitEntry) -> Void,
        remove: @escaping @Sendable (UUID) -> Void,
        stage: @escaping @Sendable () -> WaitStage?,
        saveStage: @escaping @Sendable (WaitStage) -> Void,
        note: @escaping @Sendable (Date) -> String = { _ in "" },
        saveNote: @escaping @Sendable (_ text: String, _ day: Date) -> Void = { _, _ in }
    ) {
        self.all = all
        self.add = add
        self.remove = remove
        self.stage = stage
        self.saveStage = saveStage
        self.note = note
        self.saveNote = saveNote
    }
}

extension WaitStoreClient: DependencyKey {
    public static let liveValue: WaitStoreClient = {
        let store = RecordStore<WaitEntry>(name: "wait", account: { AuthManager.shared.unionid })
        let noteStore = RecordStore<WaitNote>(name: WaitNotes.storeName, account: { AuthManager.shared.unionid })
        return WaitStoreClient(
            all: { store.all() },
            add: {
                store.add($0)
                QuickNotesShared.reloadWidgets()
                CheckInSyncCenter.shared.kick(day: $0.occurredAt, fields: [.wait, .growth])
                refreshReminders()
            },
            remove: { id in
                guard let account = AuthManager.shared.unionid else { return }
                let owned = RecordStore<WaitEntry>(name: "wait", account: { account })
                guard let entry = owned.all().first(where: { $0.id == id }) else { return }
                owned.remove(id: id)
                if !owned.all().contains(where: { NoteCalendar.isSameDay($0.occurredAt, entry.occurredAt) }) {
                    CheckInSync.markWaitUndo(day: entry.occurredAt, account: account)
                }
                guard AuthManager.shared.unionid == account else { return }
                QuickNotesShared.reloadWidgets()
                CheckInSyncCenter.shared.kick(day: entry.occurredAt, fields: [.wait, .growth])
                refreshReminders()
            },
            stage: { QuickNotesShared.stage(for: AuthManager.shared.unionid) },
            saveStage: {
                QuickNotesShared.setStage($0, for: AuthManager.shared.unionid)
                CheckInSyncCenter.shared.kick(fields: [.wait, .growth])
                // 目标随阶段变，提醒要跟着重算。
                refreshReminders()
            },
            note: { WaitNotes.text(on: $0, in: noteStore) ?? "" },
            saveNote: { text, day in
                WaitNotes.save(text, on: day, in: noteStore)
                CheckInSyncCenter.shared.kick(day: day, fields: [.share])
            }
        )
    }()

    /// 次数或阶段变了：重排归零提醒（练到目标就撤掉今天剩下的）。
    private static func refreshReminders() {
        Task { await WaitReminderNotifier.shared.reschedule() }
    }

    /// A fresh in-memory store per test.
    public static var testValue: WaitStoreClient {
        let store = RecordStore<WaitEntry>(name: "wait", directory: nil, account: { "test" })
        let stage = LockIsolated<WaitStage?>(nil)
        let noteStore = RecordStore<WaitNote>(name: WaitNotes.storeName, directory: nil, account: { "test" })
        return WaitStoreClient(
            all: { store.all() },
            add: { store.add($0) },
            remove: { store.remove(id: $0) },
            stage: { stage.value },
            saveStage: { stage.setValue($0) },
            note: { WaitNotes.text(on: $0, in: noteStore) ?? "" },
            saveNote: { text, day in WaitNotes.save(text, on: day, in: noteStore) }
        )
    }
}

extension DependencyValues {
    public var waitStore: WaitStoreClient {
        get { self[WaitStoreClient.self] }
        set { self[WaitStoreClient.self] = newValue }
    }
}

import Foundation

/// 标记编辑的业务字段，实际 valueN 在提交前按当天模板解析。
public enum CheckInField: String, Codable, CaseIterable, Sendable {
    case sleep, wake, sitting, standing, reading, readTitle, study, diet, exercise
    case wait, deeds, share, note, growth, backfill

    public static func changes(from old: PracticeDay?, to day: PracticeDay) -> Set<Self> {
        let prior = old ?? PracticeDay(dayStart: day.dayStart)
        var result = Set<Self>()
        if prior.sleepAt != day.sleepAt { result.insert(.sleep) }
        if prior.wakeAt != day.wakeAt { result.insert(.wake) }
        if prior.zuoFirstMinutes != day.zuoFirstMinutes || prior.zuoSecondMinutes != day.zuoSecondMinutes
            || prior.hasTouched(.zuo) != day.hasTouched(.zuo) { result.insert(.sitting) }
        if prior.zhanFirstMinutes != day.zhanFirstMinutes || prior.zhanSecondMinutes != day.zhanSecondMinutes
            || prior.hasTouched(.zhan) != day.hasTouched(.zhan) { result.insert(.standing) }
        if prior.classicMinutes != day.classicMinutes || prior.hasTouched(.classic) != day.hasTouched(.classic) {
            result.insert(.reading)
        }
        if prior.classicReadTitle != day.classicReadTitle { result.insert(.readTitle) }
        if prior.classicStudyMinutes != day.classicStudyMinutes || prior.classicStudyAlbumNames != day.classicStudyAlbumNames {
            result.insert(.study)
        }
        if prior.moveMinutes != day.moveMinutes || prior.hasTouched(.move) != day.hasTouched(.move) { result.insert(.exercise) }
        if prior.breakfast != day.breakfast || prior.lunch != day.lunch || prior.dinner != day.dinner { result.insert(.diet) }
        if !result.subtracting([.readTitle]).isEmpty || prior.noSnacks != day.noSnacks || prior.noAdditives != day.noAdditives {
            result.insert(.growth)
        }
        if prior.reflection != day.reflection { result.insert(.note) }
        return result
    }

    static func slot(_ title: String) -> Self? {
        switch title.trimmingCharacters(in: .whitespacesAndNewlines) {
        case "静坐", "禅坐", "打坐": return .sitting
        case "站桩": return .standing
        case "宽两秒", "成人成己", "大小先后": return .wait
        case "诵读经典", "读经典": return .reading
        case "经典学习": return .study
        case "早睡": return .sleep
        case "早起": return .wake
        case "运动": return .exercise
        case "善本": return .deeds
        case let title where title.hasPrefix("七分饱"): return .diet
        default: return nil
        }
    }

    var columns: [String] {
        switch self {
        case .wait: return ["kuanLiangMiao", "kuanLiangMiaoCount"]
        case .share: return ["share"]
        case .note: return ["note"]
        case .growth: return ["state"]
        case .sleep: return ["zaoShuiTime", "zaoShuiTimeVisible"]
        case .wake: return ["zaoQiTime", "zaoQiTimeVisible"]
        case .readTitle: return ["sutraRead"]
        case .study: return ["sutraStudy"]
        default: return []
        }
    }
}

/// App 与小组件共用同一份受文件协调保护的队列。只确认发出时读到的字段版本。
struct PendingCheckIn: Codable, Identifiable, Sendable {
    let id: String
    var revisions: [String: UUID] = [:]
    var fields: Set<CheckInField> { Set(revisions.keys.compactMap(CheckInField.init(rawValue:))) }

    static func store(_ account: String) -> RecordStore<Self> {
        RecordStore(name: "checkin-pending", account: { account })
    }

    static func enqueue(_ key: String, _ fields: Set<CheckInField>, account: String) {
        guard !fields.isEmpty else { return }
        store(account).mutate { items in
            var entry = items.first { $0.id == key } ?? Self(id: key)
            for field in fields { entry.revisions[field.rawValue] = UUID() }
            items.removeAll { $0.id == key }
            items.append(entry)
        }
    }

    func acknowledge(_ fields: Set<CheckInField>, account: String) {
        Self.store(account).mutate { items in
            guard let i = items.firstIndex(where: { $0.id == id }) else { return }
            for field in fields where items[i].revisions[field.rawValue] == revisions[field.rawValue] {
                items[i].revisions[field.rawValue] = nil
            }
            if items[i].revisions.isEmpty { items.remove(at: i) }
        }
    }
}

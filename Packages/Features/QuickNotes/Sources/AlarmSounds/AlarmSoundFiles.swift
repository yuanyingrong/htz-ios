import Foundation

/// 独立资源包让新增的多声铃随 QuickNotes 一起嵌入，供试听和本地通知共用。
package enum AlarmSoundFiles {
    package static let all: [URL] = Bundle.module.urls(
        forResourcesWithExtension: "caf", subdirectory: "Tones"
    ) ?? []
}

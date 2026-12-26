import ComposableArchitecture
import Foundation

@DependencyClient
public struct AcademyLibraryClient: Sendable {
    public var checkInStartMonth: @Sendable (_ userId: String) async -> String? = { _ in nil }
    public var checkInDates: @Sendable (_ userId: String, _ month: String) async -> [String] = { _, _ in [] }
    public var checkInAllDates: @Sendable (_ userId: String) async -> [String]? = { _ in nil }
    public var checkInAllRecords: @Sendable (_ userId: String) async -> [CheckInRecord]? = { _ in nil }
    public var groupsDailyStatus: @Sendable (_ userId: String) async -> [GroupDailyStatus]? = { _ in nil }
    public var shanbenCirclePreviews: @Sendable (_ force: Bool) async -> [CirclePreview]? = { _ in nil }
    public var checkInCirclePreviews: @Sendable (_ force: Bool) async -> [CirclePreview]? = { _ in nil }
}

extension AcademyLibraryClient: DependencyKey {
    public static let liveValue = AcademyLibraryClient(
        checkInStartMonth: { await AcademyLibraryAPI.checkInStartMonth(userId: $0) },
        checkInDates: { await AcademyLibraryAPI.checkInDates(userId: $0, month: $1) },
        checkInAllDates: { await AcademyLibraryAPI.checkInAllDates(userId: $0) },
        checkInAllRecords: { await AcademyLibraryAPI.checkInAllRecords(userId: $0) },
        groupsDailyStatus: { await AcademyLibraryAPI.groupsDailyStatus(userId: $0) },
        shanbenCirclePreviews: { await AcademyLibraryAPI.shanbenCirclePreviews(force: $0) },
        checkInCirclePreviews: { await AcademyLibraryAPI.checkInCirclePreviews(force: $0) }
    )

    public static let testValue = AcademyLibraryClient()
}

public extension DependencyValues {
    var academy: AcademyLibraryClient {
        get { self[AcademyLibraryClient.self] }
        set { self[AcademyLibraryClient.self] = newValue }
    }
}

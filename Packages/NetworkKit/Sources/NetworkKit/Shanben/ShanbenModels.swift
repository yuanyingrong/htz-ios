import Foundation

// 善本的服务端模型。接口说明见 openspec/changes/shanben-circle/design.md。
// 解码统一用 convertFromSnakeCase；服务端偶尔把空数组写成 null，所以数组字段都容忍缺失。

public struct ShanbenCategory: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var parentId: String
    public var name: String
    public var description: String
    public var examples: [String]
    public var sort: Int
    public var children: [ShanbenCategory]

    public init(
        id: String, parentId: String = "", name: String, description: String = "",
        examples: [String] = [], sort: Int = 0, children: [ShanbenCategory] = []
    ) {
        self.id = id
        self.parentId = parentId
        self.name = name
        self.description = description
        self.examples = examples
        self.sort = sort
        self.children = children
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        parentId = (try? c.decodeIfPresent(String.self, forKey: .parentId)) ?? ""
        name = try c.decode(String.self, forKey: .name)
        description = (try? c.decodeIfPresent(String.self, forKey: .description)) ?? ""
        examples = (try? c.decodeIfPresent([String].self, forKey: .examples)) ?? []
        sort = (try? c.decodeIfPresent(Int.self, forKey: .sort)) ?? 0
        children = (try? c.decodeIfPresent([ShanbenCategory].self, forKey: .children)) ?? []
    }
}

public struct ShanbenTag: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    /// scene 场景 / beneficiary 受益对象 / relation 关系圈（由近及远）
    public var group: String
    public var name: String
    public var sort: Int

    public init(id: String, group: String, name: String, sort: Int = 0) {
        self.id = id
        self.group = group
        self.name = name
        self.sort = sort
    }
}

/// 服务端上的一条善本（我自己的）。
public struct ShanbenRemoteDeed: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var clientId: String
    public var content: String
    public var categoryIds: [String]
    public var tagIds: [String]
    /// yyyy-MM-dd，东八区
    public var occurredDate: String
    public var occurredAt: Int
    public var visibility: String
    public var photos: [String]
    public var source: String
    public var createdAt: Int
    public var updatedAt: Int

    public init(
        id: String, clientId: String = "", content: String, categoryIds: [String] = [], tagIds: [String] = [],
        occurredDate: String, occurredAt: Int = 0, visibility: String = "shared", photos: [String] = [],
        source: String = "app", createdAt: Int = 0, updatedAt: Int = 0
    ) {
        self.id = id
        self.clientId = clientId
        self.content = content
        self.categoryIds = categoryIds
        self.tagIds = tagIds
        self.occurredDate = occurredDate
        self.occurredAt = occurredAt
        self.visibility = visibility
        self.photos = photos
        self.source = source
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        clientId = (try? c.decodeIfPresent(String.self, forKey: .clientId)) ?? ""
        content = try c.decode(String.self, forKey: .content)
        categoryIds = (try? c.decodeIfPresent([String].self, forKey: .categoryIds)) ?? []
        tagIds = (try? c.decodeIfPresent([String].self, forKey: .tagIds)) ?? []
        occurredDate = (try? c.decodeIfPresent(String.self, forKey: .occurredDate)) ?? ""
        occurredAt = (try? c.decodeIfPresent(Int.self, forKey: .occurredAt)) ?? 0
        visibility = (try? c.decodeIfPresent(String.self, forKey: .visibility)) ?? "shared"
        photos = (try? c.decodeIfPresent([String].self, forKey: .photos)) ?? []
        source = (try? c.decodeIfPresent(String.self, forKey: .source)) ?? "app"
        createdAt = (try? c.decodeIfPresent(Int.self, forKey: .createdAt)) ?? 0
        updatedAt = (try? c.decodeIfPresent(Int.self, forKey: .updatedAt)) ?? 0
    }
}

/// 要发给服务端的一条善本。
public struct ShanbenDeedDraft: Equatable, Sendable {
    public var clientId: String
    public var content: String
    public var categoryIds: [String]
    public var tagIds: [String]
    public var occurredDate: String
    public var visibility: String
    public var photos: [String]
    /// app（App 里记的）/ import（本机旧记录导入）
    public var source: String

    public init(
        clientId: String, content: String, categoryIds: [String] = [], tagIds: [String] = [],
        occurredDate: String, visibility: String, photos: [String] = [], source: String = "app"
    ) {
        self.clientId = clientId
        self.content = content
        self.categoryIds = categoryIds
        self.tagIds = tagIds
        self.occurredDate = occurredDate
        self.visibility = visibility
        self.photos = photos
        self.source = source
    }

    var parameters: [String: Any] {
        [
            "client_id": clientId,
            "content": content,
            "category_ids": categoryIds,
            "tag_ids": tagIds,
            "occurred_date": occurredDate,
            "visibility": visibility,
            "photos": photos,
            "source": source,
        ]
    }
}

/// 批量导入时每一条的结果。
public struct ShanbenImportResult: Codable, Equatable, Sendable {
    public var clientId: String
    public var id: String?
    public var created: Bool
    public var error: String?

    public init(clientId: String, id: String? = nil, created: Bool = false, error: String? = nil) {
        self.clientId = clientId
        self.id = id
        self.created = created
        self.error = error
    }

    public var succeeded: Bool { id != nil && (error ?? "").isEmpty }
}

/// 请求失败的几种情况。调用方据此决定「以后再试」还是「别再试了」。
public enum ShanbenError: Error, Equatable, Sendable {
    /// 没连上网络或请求超时：过一会儿再试。
    case offline
    /// token 无效或过期：重新登录之前别再试。
    case unauthorized
    /// 服务端出错（5xx）：过一会儿再试。
    case server(status: Int)
    /// 服务端明确拒绝（内容、日期、分类等不合要求）：重试没有用，要改了内容才行。
    case rejected(code: Int)
    /// 返回的东西读不懂。
    case malformed

    /// 以后再试有意义吗。
    public var isRetryable: Bool {
        switch self {
        case .offline, .unauthorized, .server: return true
        case .rejected, .malformed: return false
        }
    }
}

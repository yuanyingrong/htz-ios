import ComposableArchitecture
import Foundation
import NetworkKit

/// 记善本时可选的分类和标签。运营在后台配置，这里从服务端取，取回来的存在本机，下次断网也有。
/// 第一次就没网时用内置的四施和改过（id 和服务端的默认分类一致），保证随时能记。
public struct DeedCatalog: Codable, Equatable, Sendable {
    public var categories: [ShanbenCategory]
    public var tags: [ShanbenTag]

    public init(categories: [ShanbenCategory], tags: [ShanbenTag] = []) {
        self.categories = categories
        self.tags = tags
    }

    /// 没网又没缓存时用的：四施和改过，名字、id 和服务端默认分类对得上。
    public static let builtIn = DeedCatalog(
        categories: DeedKind.allCases.enumerated().map { index, kind in
            ShanbenCategory(id: kind.categoryID, name: kind.title, sort: (index + 1) * 10)
        }
    )

    /// 一级分类。
    public var topLevel: [ShanbenCategory] {
        categories.sorted { ($0.sort, $0.id) < ($1.sort, $1.id) }
    }

    /// 某个一级分类下面的细化方向。
    public func children(of id: String) -> [ShanbenCategory] {
        (categories.first { $0.id == id }?.children ?? []).sorted { ($0.sort, $0.id) < ($1.sort, $1.id) }
    }

    /// id → 名字（含细化方向和标签），列表里显示分类用。
    public var names: [String: String] {
        var map: [String: String] = [:]
        func walk(_ nodes: [ShanbenCategory]) {
            for node in nodes {
                map[node.id] = node.name
                walk(node.children)
            }
        }
        walk(categories)
        for tag in tags { map[tag.id] = tag.name }
        return map
    }

    /// 标签按分组排好：场景、受益对象、关系圈。
    public var tagGroups: [(key: String, title: String, tags: [ShanbenTag])] {
        [("scene", "场景"), ("beneficiary", "受益对象"), ("relation", "关系圈")].compactMap { key, title in
            let list = tags.filter { $0.group == key }.sorted { ($0.sort, $0.id) < ($1.sort, $1.id) }
            return list.isEmpty ? nil : (key, title, list)
        }
    }
}

public struct DeedCatalogClient: Sendable {
    /// 本机上次存的，没有就是内置的。马上能用，不等网络。
    public var cached: @Sendable () -> DeedCatalog
    /// 去服务端取最新的，成功就存到本机并返回；失败返回 nil（继续用 cached）。
    public var refresh: @Sendable () async -> DeedCatalog?

    public init(cached: @escaping @Sendable () -> DeedCatalog, refresh: @escaping @Sendable () async -> DeedCatalog?) {
        self.cached = cached
        self.refresh = refresh
    }
}

extension DeedCatalogClient: DependencyKey {
    private static let cacheKey = "shanben.catalog.v1"

    public static let liveValue = DeedCatalogClient(
        cached: {
            guard let data = UserDefaults.standard.data(forKey: cacheKey),
                  let catalog = try? JSONDecoder().decode(DeedCatalog.self, from: data),
                  !catalog.categories.isEmpty
            else { return .builtIn }
            return catalog
        },
        refresh: {
            let client = ShanbenClient.liveValue
            do {
                async let categories = client.categories()
                async let tags = client.tags()
                let catalog = DeedCatalog(categories: try await categories, tags: try await tags)
                // 服务端一个分类都没有（后台还没配置）时，别把能用的内置分类盖掉
                guard !catalog.categories.isEmpty else { return nil }
                if let data = try? JSONEncoder().encode(catalog) { UserDefaults.standard.set(data, forKey: cacheKey) }
                return catalog
            } catch {
                return nil
            }
        }
    )

    public static let testValue = DeedCatalogClient(cached: { .builtIn }, refresh: { nil })
}

public extension DependencyValues {
    var deedCatalog: DeedCatalogClient {
        get { self[DeedCatalogClient.self] }
        set { self[DeedCatalogClient.self] = newValue }
    }
}

import Foundation

public struct Album: Codable, Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let imageUrl: String?
    public let description: String?
    public let isPaid: Bool
    /// Server value in fen (分), e.g. 9900 = ¥99.00.
    public let price: Double
    public var priceInYuan: Double { price / 100 }
    public let isPurchased: Bool
    public let paidUrl: String?
    /// Server: at least one episode has `is_trial=1`. Used so unpaid paid albums can still appear as teasers.
    public let hasTrial: Bool

    /// Free, already purchased, or unpaid paid with trial episodes (teaser).
    public var isLibraryVisible: Bool { !isPaid || isPurchased || hasTrial }

    /// Free / purchased albums expose every episode; teaser albums only expose trials.
    public var showsAllEpisodes: Bool { !isPaid || isPurchased }

    public enum CodingKeys: String, CodingKey {
        case id
        case albumId
        case name
        case albumName
        case cover
        case imageUrl
        case description
        case isPaid
        case price
        case isPurchased
        case paidUrl
        case hasTrial
    }

    public init(
        id: String,
        name: String,
        imageUrl: String?,
        description: String? = nil,
        isPaid: Bool = false,
        price: Double = 0,
        isPurchased: Bool = false,
        paidUrl: String? = nil,
        hasTrial: Bool = false
    ) {
        self.id = id
        self.name = name
        self.imageUrl = imageUrl
        self.description = description
        self.isPaid = isPaid
        self.price = price
        self.isPurchased = isPurchased
        self.paidUrl = paidUrl
        self.hasTrial = hasTrial
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = Self.string(container, .id, .albumId) ?? UUID().uuidString
        name = Self.string(container, .name, .albumName) ?? ""
        imageUrl = Self.string(container, .cover, .imageUrl)
        description = Self.string(container, .description)
        isPaid = Self.bool(container, .isPaid)
        price = Self.double(container, .price)
        isPurchased = Self.bool(container, .isPurchased)
        paidUrl = Self.string(container, .paidUrl)
        hasTrial = Self.bool(container, .hasTrial)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(imageUrl, forKey: .cover)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encode(isPaid, forKey: .isPaid)
        try container.encode(price, forKey: .price)
        try container.encode(isPurchased, forKey: .isPurchased)
        try container.encodeIfPresent(paidUrl, forKey: .paidUrl)
        try container.encode(hasTrial, forKey: .hasTrial)
    }

    public func replacingImageUrl(_ imageUrl: String?) -> Album {
        Album(
            id: id,
            name: name,
            imageUrl: imageUrl,
            description: description,
            isPaid: isPaid,
            price: price,
            isPurchased: isPurchased,
            paidUrl: paidUrl,
            hasTrial: hasTrial
        )
    }

    private static func string(_ container: KeyedDecodingContainer<CodingKeys>, _ keys: CodingKeys...) -> String? {
        for key in keys {
            if let value = try? container.decode(String.self, forKey: key), !value.isEmpty {
                return value
            }
        }
        return nil
    }

    private static func bool(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Bool {
        if let value = try? container.decode(Bool.self, forKey: key) { return value }
        if let value = try? container.decode(Int.self, forKey: key) { return value != 0 }
        if let value = try? container.decode(String.self, forKey: key) {
            return value == "1" || value.lowercased() == "true"
        }
        return false
    }

    private static func double(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Double {
        if let value = try? container.decode(Double.self, forKey: key) { return value }
        if let value = try? container.decode(Int.self, forKey: key) { return Double(value) }
        if let value = try? container.decode(String.self, forKey: key), let number = Double(value) { return number }
        return 0
    }
}

extension Sequence where Element == Album {
    /// Free, purchased, and unpaid teasers that have trial episodes.
    public var libraryVisible: [Album] { filter(\.isLibraryVisible) }

    public var libraryVisibleIDs: Set<String> { Set(libraryVisible.map(\.id)) }
}

/// Episode-level access for history / favorites / downloads / search once albums are known.
public struct LibraryEpisodeGate: Equatable, Sendable {
    public let albumsByID: [String: Album]
    /// Item ids that may appear for teaser (unpaid paid) albums.
    public let trialItemIDs: Set<String>

    public init(albums: [Album], trialItemIDs: Set<String> = []) {
        self.albumsByID = Dictionary(uniqueKeysWithValues: albums.map { ($0.id, $0) })
        self.trialItemIDs = trialItemIDs
    }

    public func allowsAlbum(_ sutraId: String) -> Bool {
        albumsByID[sutraId]?.isLibraryVisible == true
    }

    public func allowsEpisode(sutraId: String, itemId: String) -> Bool {
        guard let album = albumsByID[sutraId], album.isLibraryVisible else { return false }
        if album.showsAllEpisodes { return true }
        return trialItemIDs.contains(itemId)
    }

    /// Visible album ids (for download album-level filter).
    public var visibleAlbumIDs: Set<String> { Set(albumsByID.values.filter(\.isLibraryVisible).map(\.id)) }

    /// Unpaid paid albums that only expose trials.
    public var teaserAlbumIDs: Set<String> {
        Set(albumsByID.values.filter { $0.isPaid && !$0.isPurchased && $0.hasTrial }.map(\.id))
    }
}

public enum LibraryVisibility {
    /// Build a gate: load chapter lists for teaser albums so non-trial rows can be dropped.
    public static func gate(
        albums: [Album],
        loadItems: @escaping @Sendable (String) async -> [SutraItem]
    ) async -> LibraryEpisodeGate {
        let teasers = albums.filter { $0.isPaid && !$0.isPurchased && $0.hasTrial }
        var trialIDs = Set<String>()
        await withTaskGroup(of: Set<String>.self) { group in
            for album in teasers {
                group.addTask {
                    let items = await loadItems(album.id)
                    return Set(items.filter(\.isTrialItem).map(\.id))
                }
            }
            for await ids in group {
                trialIDs.formUnion(ids)
            }
        }
        return LibraryEpisodeGate(albums: albums, trialItemIDs: trialIDs)
    }
}

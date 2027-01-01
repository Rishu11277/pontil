import Foundation

/// Tabs of one Space that belong together, with a name and a color.
public struct TabGroup: Codable, Identifiable, Sendable, Hashable {
    public var id: UUID
    public var spaceID: UUID
    public var name: String
    public var tint: Space.Tint
    /// A folded group only shows its name.
    public var isFolded: Bool

    public init(spaceID: UUID, name: String, tint: Space.Tint, isFolded: Bool = false) {
        id = UUID()
        (self.spaceID, self.name, self.tint, self.isFolded) = (spaceID, name, tint, isFolded)
    }

    /// Puts the members of each group next to each other, where the first of them is. Everything else keeps its order.
    public static func gathered<Item>(_ items: [Item], group: (Item) -> UUID?) -> [Item] {
        var members: [UUID: [Item]] = [:]
        for item in items { if let id = group(item) { members[id, default: []].append(item) } }
        var done: Set<UUID> = []
        return items.flatMap { item -> [Item] in
            guard let id = group(item) else { return [item] }
            return done.insert(id).inserted ? members[id] ?? [] : []
        }
    }

    /// Puts items in the order of a list. Those that aren't in it go to the end and keep their own order.
    public static func ordered<Item>(_ items: [Item], by ids: [UUID], id: (Item) -> UUID) -> [Item] {
        var places: [UUID: Int] = [:]
        for (place, id) in ids.enumerated() where places[id] == nil { places[id] = place }
        var ranked: [(rank: Int, item: Item)] = []
        for (offset, item) in items.enumerated() { ranked.append((places[id(item)] ?? ids.count + offset, item)) }
        ranked.sort { $0.rank < $1.rank }
        return ranked.map(\.item)
    }

    /// The color that the fewest groups have, so that new ones stand out.
    public static func freshTint(among groups: [TabGroup]) -> Space.Tint {
        let used = Dictionary(grouping: groups, by: \.tint).mapValues(\.count)
        return [Space.Tint.cobalt, .moss, .amber, .iris, .rose, .lagoon, .ember, .smoke].min { used[$0, default: 0] < used[$1, default: 0] } ?? .cobalt
    }
}

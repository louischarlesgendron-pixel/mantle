import Foundation

/// A color picked from the screen.
public struct PickedColor: Codable, Hashable, Identifiable, Sendable {
    public var id: UUID
    public var color: RGBA
    public var date: Date

    public init(id: UUID = UUID(), color: RGBA, date: Date = Date()) {
        self.id = id; self.color = color; self.date = date
    }

    public func string(_ format: ColorFormat) -> String {
        format.string(red: color.red, green: color.green, blue: color.blue)
    }
}

/// Recently picked colors, newest first. Picking a color that's already there moves it to the front.
public struct ColorHistory: Codable, Equatable, Sendable {
    public static let maxCount = 30
    public private(set) var items: [PickedColor] = []

    public init(items: [PickedColor] = []) { self.items = Array(items.prefix(Self.maxCount)) }

    public var latest: PickedColor? { items.first }

    @discardableResult
    public mutating func add(_ color: RGBA, date: Date = Date()) -> PickedColor {
        let hex = color.hexString
        items.removeAll { $0.color.hexString == hex }
        let picked = PickedColor(color: color, date: date)
        items.insert(picked, at: 0)
        if items.count > Self.maxCount { items.removeLast(items.count - Self.maxCount) }
        return picked
    }

    public mutating func remove(_ id: UUID) { items.removeAll { $0.id == id } }
    public mutating func clear() { items.removeAll() }
}

import Foundation

/// One limit row of an account: a window and the id that stays with it from one reading to the next.
public struct UsageRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let window: UsageWindow
}

/// A limit row is the same row when its number or reset changes: that lets the view move its bar
/// to the new reading instead of replacing the row. The window's own value can't be the id, since
/// the value is what changes.
public enum UsageRowIdentity {
    /// `shown` in order, each window with the id it has among the account's `windows`: its kind
    /// and scope, and a running number where several windows share both. Two windows that are
    /// equal in every field still get an id each, by their place in the account.
    public static func rows(_ shown: [UsageWindow], among windows: [UsageWindow]) -> [UsageRow] {
        let ids = ids(of: windows)
        let placed = shown.enumerated().reduce(into: (rows: [UsageRow](), taken: Set<Int>())) { result, item in
            // The first place in the account that holds this window and isn't spoken for.
            let place = windows.indices.first { !result.taken.contains($0) && windows[$0] == item.element }
            guard let place else {
                // Not one of the account's windows: an id of its own, by where it is shown.
                result.rows.append(UsageRow(id: "\(key(item.element))~\(item.offset)", window: item.element))
                return
            }
            result.taken.insert(place)
            result.rows.append(UsageRow(id: ids[place], window: item.element))
        }
        return placed.rows
    }

    /// One id per window of the account, in order.
    private static func ids(of windows: [UsageWindow]) -> [String] {
        let shared = Dictionary(grouping: windows, by: key).filter { $0.value.count > 1 }
        let numbered = windows.reduce(into: (ids: [String](), seen: [String: Int]())) { result, window in
            let key = key(window)
            guard shared[key] != nil else {
                result.ids.append(key)
                return
            }
            let number = result.seen[key, default: 0]
            result.seen[key] = number + 1
            result.ids.append("\(key)#\(number)")
        }
        return numbered.ids
    }

    private static func key(_ window: UsageWindow) -> String {
        "\(window.kind.rawValue)/\(window.scope ?? "")"
    }
}

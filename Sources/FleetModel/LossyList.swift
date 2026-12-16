import Foundation

/// Lists from the board where one bad record must not lose the rest: a card, a Quest log item,
/// a waiting item or a chat message that fails to decode is left out, and what was wrong is
/// kept in words for the status, such as "Couldn't read waiting item 8 (Robin): missing person".
public enum LossyList {
    /// Decodes the list at `key`, leaving out the records that fail. Nil when the key is absent.
    /// `label` names a record by its place (1-based) and, when it has one, its id or title.
    static func decode<T: Decodable, K: CodingKey>(_ type: T.Type, from container: KeyedDecodingContainer<K>, forKey key: K,
                                                   label: String, skipped: inout [String]) throws -> [T]? {
        guard let items = try container.decodeIfPresent([Element<T>].self, forKey: key) else { return nil }
        var kept: [T] = []
        for (i, item) in items.enumerated() {
            if let value = item.value { kept.append(value); continue }
            let name = item.name.map { " (\($0))" } ?? ""
            skipped.append("Couldn't read \(label) \(i + 1)\(name): \(item.problem ?? "unknown problem")")
        }
        return kept
    }

    /// One record of a list, or why it could not be read.
    struct Element<T: Decodable>: Decodable {
        var value: T?
        var problem: String?
        var name: String?

        init(from decoder: any Decoder) throws {
            do {
                value = try T(from: decoder)
            } catch {
                problem = LossyList.reason(error, below: decoder.codingPath.count)
                if case .object(let fields)? = try? JSONValue(from: decoder) {
                    for key in ["id", "title", "person", "who", "card"] {
                        if case .string(let s)? = fields[key], !s.isEmpty { name = s; break }
                    }
                }
            }
        }
    }

    /// A decoding error in a few words, with the field's path inside the record.
    public static func reason(_ error: any Error, below depth: Int = 0) -> String {
        func path(_ keys: [any CodingKey]) -> String {
            keys.dropFirst(depth).map { $0.intValue.map(String.init) ?? $0.stringValue }.joined(separator: ".")
        }
        func at(_ keys: [any CodingKey]) -> String { let p = path(keys); return p.isEmpty ? "" : "\(p) " }
        switch error as? DecodingError {
        case .keyNotFound(let key, let context)?: return "missing \(at(context.codingPath))\(key.stringValue)"
        case .typeMismatch(_, let context)?: return "\(at(context.codingPath))has the wrong type"
        case .valueNotFound(_, let context)?: return "\(at(context.codingPath))is empty"
        case .dataCorrupted(let context)?: return path(context.codingPath).isEmpty ? context.debugDescription : "\(path(context.codingPath)) is not valid"
        default: return "\(error)"
        }
    }
}

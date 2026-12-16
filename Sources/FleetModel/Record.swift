/// The known fields of one JSON object. Each type lists its JSON keys in `CodingKeys`.
public protocol RecordFields: Codable, Sendable, Equatable {
    associatedtype CodingKeys: CodingKey & CaseIterable
}

/// A JSON object decoded into known fields, with every other key kept in `unknownFields`.
/// Encoding writes both back, so nothing the server sends is dropped.
@dynamicMemberLookup
public struct Record<Fields: RecordFields>: Codable, Sendable, Equatable {
    public var fields: Fields
    public var unknownFields: [String: JSONValue]

    public subscript<T>(dynamicMember keyPath: WritableKeyPath<Fields, T>) -> T {
        get { fields[keyPath: keyPath] }
        set { fields[keyPath: keyPath] = newValue }
    }

    public init(from decoder: any Decoder) throws {
        fields = try Fields(from: decoder)
        let known = Set(Fields.CodingKeys.allCases.map(\.stringValue))
        let all = try decoder.container(keyedBy: AnyKey.self)
        var unknown: [String: JSONValue] = [:]
        for key in all.allKeys where !known.contains(key.stringValue) {
            unknown[key.stringValue] = try all.decode(JSONValue.self, forKey: key)
        }
        unknownFields = unknown
    }

    public func encode(to encoder: any Encoder) throws {
        try fields.encode(to: encoder)
        var all = encoder.container(keyedBy: AnyKey.self)
        for (key, value) in unknownFields {
            try all.encode(value, forKey: AnyKey(key))
        }
    }
}

struct AnyKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init(_ string: String) { stringValue = string }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

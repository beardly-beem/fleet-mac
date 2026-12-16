/// Lists what a decoded value holds that the app does not know: unknown JSON fields and
/// unknown enum values, each with its path. Decoding never fails on these, this reports them.
public enum ContractReport {
    public static func unknowns(in value: Any, at path: String = "") -> [String] {
        var found: [String] = []
        walk(value, path: path, into: &found)
        return found
    }

    private static func walk(_ value: Any, path: String, into found: inout [String]) {
        let mirror = Mirror(reflecting: value)
        // Unwrap optionals first: `as?` below would also see through them and report twice.
        if mirror.displayStyle == .optional {
            mirror.children.first.map { walk($0.value, path: path, into: &found) }
            return
        }
        if let carrier = value as? any UnknownCarrier {
            found += carrier.unknownNotes.map { "\(path): \($0)" }
        }
        if value is JSONValue { return }
        switch mirror.displayStyle {
        case .collection:
            for (i, child) in mirror.children.enumerated() {
                walk(child.value, path: "\(path)[\(i)]", into: &found)
            }
        case .dictionary:
            for child in mirror.children {
                let pair = Mirror(reflecting: child.value).children.map(\.value)
                if pair.count == 2 { walk(pair[1], path: "\(path)[\(pair[0])]", into: &found) }
            }
        default:
            for child in mirror.children {
                guard let label = child.label, label != "unknownFields" else { continue }
                // A record's known fields sit one level down; keep the path flat.
                let next = value is any UnknownCarrier && label == "fields" ? path : join(path, label)
                walk(child.value, path: next, into: &found)
            }
        }
    }

    private static func join(_ path: String, _ label: String) -> String {
        path.isEmpty ? label : "\(path).\(label)"
    }
}

protocol UnknownCarrier {
    var unknownNotes: [String] { get }
}

extension Record: UnknownCarrier {
    var unknownNotes: [String] { unknownFields.keys.sorted().map { "unknown field '\($0)'" } }
}

extension OpenEnum: UnknownCarrier {
    var unknownNotes: [String] {
        if case .unknown(let raw) = self { ["unknown value '\(raw)'"] } else { [] }
    }
}

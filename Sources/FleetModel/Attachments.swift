import Foundation

/// A file going with a message to the agent.
public struct Attachment: Hashable, Sendable {
    public var name: String
    public var data: Data

    public init(name: String, data: Data) {
        self.name = name
        self.data = data
    }

    public var isImage: Bool { Attachments.imageExtensions.contains(Attachments.ext(name)) }

    /// As the page posts it: the name and the bytes in base64.
    var json: JSONValue {
        .object(["name": .string(name), "data": .string(data.base64EncodedString())])
    }
}

/// The board's limits on attachments, with the web board's messages.
public enum Attachments {
    public static let maxCount = 6
    public static let maxBytes = 10_000_000
    /// The types the server takes: images, pdf, txt, md, csv, json, log, xlsx, xls, docx and pptx.
    public static let allowedExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "pdf", "txt", "md", "csv",
                                                        "json", "log", "xlsx", "xls", "docx", "pptx"]
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic"]

    /// Adds files in order and stops at the limit. Returns the new list and the last message,
    /// as the page shows one line under the box.
    public static func add(_ files: [Attachment], to list: [Attachment]) -> (list: [Attachment], message: String?) {
        var list = list
        var message: String?
        for f in files {
            if list.count >= maxCount { message = "At most \(maxCount) files."; break }
            if f.data.count > maxBytes { message = "\(f.name.isEmpty ? "That file" : f.name) is over 10 MB."; continue }
            if !allowedExtensions.contains(ext(f.name)) { message = "\(f.name): that file type is not allowed"; continue }
            list.append(f)
        }
        return (list, message)
    }

    /// A pasted image's name, from the time in UTC as the page writes it: pasted-2026-12-07-19-55-03.png.
    public static func pastedName(ext: String = "png", at date: Date = .now) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd-HH-mm-ss"
        return "pasted-\(f.string(from: date)).\(ext)"
    }

    static func ext(_ name: String) -> String {
        (name as NSString).pathExtension.lowercased()
    }
}

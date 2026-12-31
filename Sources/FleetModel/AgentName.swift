import Foundation

/// The name the person gave their agent at setup, for every text that means the agent. The app
/// itself is Fleet. The setup answers are read once, so a new name shows after a relaunch.
public enum AgentName {
    /// The name where a text or a sentence starts: "Your agent" when none was chosen.
    public static let current = chosen ?? "Your agent"
    /// The name inside a sentence: "your agent" when none was chosen.
    public static let midSentence = chosen ?? "your agent"

    private static let chosen = read(from: FileManager.default.homeDirectoryForCurrentUser
        .appending(path: ".config/fleet/onboarding.json"))

    /// `agent_name` in the setup answers, or nil when the file or the key is missing, blank or
    /// over 80 characters.
    static func read(from answers: URL) -> String? {
        struct Answers: Decodable { let agent_name: String }
        guard let data = try? Data(contentsOf: answers),
              let name = try? JSONDecoder().decode(Answers.self, from: data).agent_name
                  .trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
        return (1...80).contains(name.count) ? name : nil
    }
}

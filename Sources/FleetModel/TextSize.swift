/// The app's text size: a step from the default, which the Settings slider and Cmd+=, Cmd+- and
/// Cmd+0 set. Every text style scales from the card text's size at that step.
public enum TextSize {
    /// Card text at the default step, in points. The web board's body is 14 px.
    public static let cardText: Double = 15
    /// From 12 to 21 point card text.
    public static let steps = -3...6

    public static func clamp(_ step: Int) -> Int { min(max(step, steps.lowerBound), steps.upperBound) }

    /// Card text in points at a step.
    public static func points(_ step: Int) -> Double { cardText + Double(clamp(step)) }

    /// How much every text style grows at a step, against the default.
    public static func scale(_ step: Int) -> Double { points(step) / cardText }

    /// "15 pt (default)".
    public static func label(_ step: Int) -> String {
        "\(Int(points(step))) pt" + (clamp(step) == 0 ? " (default)" : "")
    }
}

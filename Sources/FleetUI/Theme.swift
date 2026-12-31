import FleetModel
import SwiftUI

/// The app's colors. Everything that is not a status color is a system color or material, so
/// the window, sidebar and panels look like the rest of macOS. The app is always dark.
public enum Palette {
    /// A chip's fill and text for each tone: a tint of the system color, as Mail and Reminders tag things.
    public static func chip(_ tone: Chip.Tone) -> (fill: Color, text: Color) {
        switch tone {
        case .plain: (Color.primary.opacity(0.08), .secondary)
        case .blue: (Color.blue.opacity(0.22), Color(nsColor: .systemBlue))
        case .green: (Color.green.opacity(0.22), Color(nsColor: .systemGreen))
        case .red: (Color.red.opacity(0.22), Color(nsColor: .systemRed))
        case .orange: (Color.orange.opacity(0.22), Color(nsColor: .systemOrange))
        }
    }

    /// A cleared Quest log item's check.
    public static let questCleared = Color(nsColor: .systemGreen)
    /// A late or new count in the sidebar.
    public static let late = Color(nsColor: .systemOrange)
    public static let new = Color(nsColor: .systemRed)
    public static let done = Color(nsColor: .systemGreen)
    /// An error line under the part of a card it is about.
    public static let error = Color(nsColor: .systemRed)
    /// The one edge color for panels, boxes and rules: low contrast on the dark window.
    public static let border = Color.white.opacity(0.05)

    /// Quick work in yellow and focus work in purple: the sidebar's Quick and Focus icons and the
    /// line along the top of a quick or focus card outside the Quest log.
    public static let quick = Color(nsColor: .systemYellow)
    public static let focus = Color(nsColor: .systemPurple)

    /// The line along the top of the focused pane: the card's effort color, else the accent.
    public static func edge(_ effort: Effort?) -> Color {
        switch effort {
        case .quick: quick
        case .focus: focus
        case nil: .accentColor
        }
    }

    /// The line in a view: in the Quest log it is the Quest log icon's color, whatever the effort.
    public static func edge(_ effort: Effort?, in view: BoardView) -> Color {
        view == .quest ? symbol(.quest) : edge(effort)
    }

    /// How strongly the detail draws a card's line while another pane has the keyboard.
    public static let edgeDimmed = 0.6

    /// A view's icon in the sidebar: Quick and Focus in their effort colors, the rest in the accent.
    public static func symbol(_ view: BoardView) -> Color {
        switch view {
        case .quick: edge(.quick)
        case .focus: edge(.focus)
        default: edge(nil)
        }
    }
}

/// The text size step the whole app draws at. Views read it through `Fonts`, so a change
/// redraws every text.
@MainActor @Observable
public final class TextScale {
    public static let shared = TextScale()
    public var step = 0 {
        didSet { if TextSize.clamp(step) != step { step = TextSize.clamp(step) } }
    }
    public var factor: CGFloat { CGFloat(TextSize.scale(step)) }
}

/// SF Pro for each role, all scaled from the card text's size (`TextSize`), so nothing stays
/// fixed when the user zooms. Sizes at the default step: card text 15, list titles 14, secondary
/// text 13, meta 12.
@MainActor
public enum Fonts {
    /// A size in points at the default step, scaled to the current one.
    public static func size(_ points: CGFloat) -> CGFloat { (points * TextScale.shared.factor).rounded() }

    /// Card text.
    public static var body: Font { .system(size: size(15)) }
    /// A row's title in the list.
    public static var listTitle: Font { .system(size: size(14), weight: .medium) }
    public static var listTitleStrong: Font { .system(size: size(14), weight: .semibold) }
    /// Secondary text: a row's why, notes, labels.
    public static var small: Font { .system(size: size(13)) }
    /// Meta: ages, times, counts.
    public static var caption: Font { .system(size: size(12)) }
    public static var chip: Font { .system(size: size(12), weight: .medium) }
    public static var title: Font { .system(size: size(21), weight: .semibold) }
    /// A card's headings and its section titles (Activity, the Tell panel).
    public static var heading: Font { .system(size: size(17), weight: .semibold) }
    public static var section: Font { .system(size: size(13), weight: .semibold) }
    public static var code: Font { .system(size: size(13), design: .monospaced) }
    public static var inlineCode: Font { .system(size: size(15), design: .monospaced) }
    /// The card id under a card's title.
    public static var cardID: Font { .system(size: size(12), design: .monospaced) }
    /// The search field.
    public static var searchField: Font { .system(size: size(19)) }
}

/// The SF Symbol for an item that needs the user, in the bell and the menu bar menu.
public extension Unseen.Entry {
    var symbol: String {
        switch target {
        case .chat: "bubble.left"
        case .card: "rectangle.on.rectangle"
        case nil: "exclamationmark.triangle"
        }
    }
}

/// The SF Symbol for each view.
public extension BoardView {
    var symbol: String {
        switch self {
        case .quest: "exclamationmark.circle"
        case .quick: "bolt"
        case .focus: "scope"
        case .everything: "tray.full"
        case .snoozed: "moon"
        case .waiting: "clock"
        case .closed: "checkmark.circle"
        case .chat: "bubble.left"
        case .projects: "folder"
        }
    }
}

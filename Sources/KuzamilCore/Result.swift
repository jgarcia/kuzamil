/// An item shown in the Launcher for a query, contributed by a Plugin.
///
/// Codable and shaped like an Alfred item, so an adapter Plugin that runs an executable and
/// decodes its JSON can be added later without changing the model (ADR 0001).
public struct Result: Codable, Hashable, Sendable {
    /// Stable, and unique within its Plugin (an app's bundle id, a file's path).
    public var id: String
    public var title: String
    public var subtitle: String?
    public var icon: Icon?
    /// Other text the Result can be matched on besides its title (such as a Rex tab's session label).
    public var extraMatchFields: [String]
    public var badge: StateBadge?
    public var actions: Actions

    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        icon: Icon? = nil,
        extraMatchFields: [String] = [],
        badge: StateBadge? = nil,
        actions: Actions
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.extraMatchFields = extraMatchFields
        self.badge = badge
        self.actions = actions
    }

    /// True for a Result that only tells the user something: it has no Actions and can't be selected.
    public var isInformational: Bool {
        if case .informational = actions { return true }
        return false
    }

    /// The Action ↩ runs with `modifier` held (nil for a plain ↩), if there is one.
    public func action(for modifier: Modifier?) -> Action? {
        guard case let .available(primary, secondary) = actions else { return nil }
        guard let modifier else { return primary }
        return secondary[modifier]
    }
}

/// What picking a Result can do: a primary Action plus secondary Actions keyed by modifier,
/// or nothing at all for an informational Result.
public enum Actions: Codable, Hashable, Sendable {
    case available(primary: Action, secondary: [Modifier: Action] = [:])
    case informational
}

/// One thing picking a Result does. The Plugin that made the Result interprets `id` in `perform`.
public struct Action: Codable, Hashable, Sendable {
    public var id: String
    /// What the Launcher shows for it ("Reveal in Finder").
    public var label: String
    /// The id of the other Plugin whose Scope this Action enters, if it hands off to one. The Launcher
    /// doesn't offer it while that Plugin is missing or turned off.
    public var handsOffTo: String?

    public init(id: String, label: String, handsOffTo: String? = nil) {
        self.id = id
        self.label = label
        self.handsOffTo = handsOffTo
    }
}

/// A modifier key that selects a secondary Action when held with ↩.
public enum Modifier: String, Codable, CodingKeyRepresentable, CaseIterable, Hashable, Sendable {
    case command, option, control, shift
}

public enum Icon: Codable, Hashable, Sendable {
    /// The icon Finder shows for the file or bundle at this path.
    case fileIcon(path: String)
    /// An image file.
    case image(path: String)
    /// An SF Symbol name.
    case symbol(name: String)
}

/// A small coloured label on a Result (such as Claude's state on a Rex tab).
public struct StateBadge: Codable, Hashable, Sendable {
    public enum Tone: String, Codable, Hashable, Sendable {
        case neutral, working, blocked, done
    }

    public var label: String
    public var tone: Tone

    public init(label: String, tone: Tone = .neutral) {
        self.label = label
        self.tone = tone
    }
}

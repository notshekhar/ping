import AppKit
import Observation

/// One app icon the user can pick: a finished 1024px tile.
struct AppIconChoice: Identifiable, Equatable {
    static let customID = "custom"

    let id: String
    let image: NSImage

    /// "green-cat" → "Green Cat".
    var name: String { id.split(separator: "-").map(\.capitalized).joined(separator: " ") }
}

/// The user's app icon choice — a bundled tile (Contents/Resources/AppIcons) or their own upload.
/// Persisted in the store, shown in the Dock while running, and written onto the bundle so Finder and
/// the Dock show it after quitting too.
@Observable
final class AppIconManager {
    static let shared = AppIconManager()
    private static let storeKey = "appIcon"

    private(set) var choices: [AppIconChoice]
    let defaultID: String
    var selectedID: String { didSet { Store.shared.set(Self.storeKey, selectedID); apply() } }

    private init() {
        defaultID = Bundle.main.object(forInfoDictionaryKey: "PingDefaultIcon") as? String ?? ""
        choices = Self.bundledChoices(defaultFirst: defaultID) + Self.customChoice()
        selectedID = Store.shared.string(Self.storeKey) ?? defaultID
    }

    /// Re-applies the stored choice; call at launch, since a reinstall replaces the bundle's icon.
    func apply() {
        let custom = selectedID == defaultID ? nil : choices.first { $0.id == selectedID }?.image
        NSApp.applicationIconImage = custom // nil restores the bundle's own icon
        // Fails quietly when the app sits somewhere it can't write; the Dock icon above still changes.
        NSWorkspace.shared.setIcon(custom, forFile: Bundle.main.bundlePath, options: [])
    }

    /// Cuts the picture into an icon tile, keeps it, and switches to it.
    func upload(_ art: NSImage) throws {
        try CustomIcons.save(IconTile.render(art, px: 1024), as: .app)
        choices = choices.filter { $0.id != AppIconChoice.customID } + Self.customChoice()
        selectedID = AppIconChoice.customID // didSet re-applies even when custom was already selected
    }

    private static func customChoice() -> [AppIconChoice] {
        CustomIcons.load(.app).map { [AppIconChoice(id: AppIconChoice.customID, image: $0)] } ?? []
    }

    private static func bundledChoices(defaultFirst defaultID: String) -> [AppIconChoice] {
        let urls = Bundle.main.urls(forResourcesWithExtension: "png", subdirectory: "AppIcons") ?? []
        let choices = urls.compactMap { url in
            NSImage(contentsOf: url).map { AppIconChoice(id: url.deletingPathExtension().lastPathComponent, image: $0) }
        }
        return choices.sorted { ($0.id == defaultID ? 0 : 1, $0.id) < ($1.id == defaultID ? 0 : 1, $1.id) }
    }
}

import AppKit
import Observation

/// Which mark sits in the menu bar.
enum MenuIconStyle: String, CaseIterable, Identifiable {
    case kitten
    case sittingCat = "sitting-cat"
    case paddle
    case custom

    var id: String { rawValue }

    var name: String {
        switch self {
        case .kitten: "Kitten"
        case .sittingCat: "Sitting Cat"
        case .paddle: "Paddle"
        case .custom: "Custom"
        }
    }

    /// The vector mark; nil for `.custom`, which draws the uploaded mask instead.
    var mark: (any MenuMark.Type)? {
        switch self {
        case .kitten: KittenMark.self
        case .sittingCat: SittingCatMark.self
        case .paddle: PaddleMark.self
        case .custom: nil
        }
    }
}

/// The user's menu bar icon choice, persisted in the store, plus their uploaded mask if any.
@Observable
final class MenuIconSettings {
    static let shared = MenuIconSettings()
    private static let storeKey = "menuIcon"

    var style: MenuIconStyle { didSet { Store.shared.set(Self.storeKey, style.rawValue) } }
    private(set) var customMask: NSImage?

    /// Styles to offer: Custom only once something has been uploaded.
    var available: [MenuIconStyle] { MenuIconStyle.allCases.filter { $0 != .custom || customMask != nil } }

    private init() {
        let mask = CustomIcons.load(.menu)
        let stored = Store.shared.string(Self.storeKey).flatMap(MenuIconStyle.init) ?? .kitten
        style = stored == .custom && mask == nil ? .kitten : stored
        customMask = mask
    }

    /// Turns the picture into a one-colour mask, keeps it, and switches to it.
    func upload(_ picture: NSImage) throws {
        let mask = MenuMask.make(from: picture)
        try CustomIcons.save(mask, as: .menu)
        let image = NSImage(size: NSSize(width: MarkGrid.size, height: MarkGrid.size))
        image.addRepresentation(mask)
        customMask = image
        style = .custom
    }
}

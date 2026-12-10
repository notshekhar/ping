import AppKit
import SwiftUI

/// Settings › App Icon: the bundled icon tiles; the picked one gets the accent ring.
struct AppIconPicker: View {
    @Bindable private var icons = AppIconManager.shared

    var body: some View {
        if !icons.choices.isEmpty {
            ChoiceRow(title: "App Icon") {
                ForEach(icons.choices) { choice in
                    ChoiceTile(name: choice.name, selected: choice.id == icons.selectedID) {
                        Image(nsImage: choice.image).resizable().interpolation(.high)
                    }
                    .onTapGesture { icons.selectedID = choice.id }
                }
                UploadTile { try icons.upload($0) }
            }
        }
    }
}

/// Settings › Menu Bar Icon: each mark drawn as the menu bar would, on a menu-bar-like plate.
struct MenuIconPicker: View {
    @Bindable private var settings = MenuIconSettings.shared

    var body: some View {
        ChoiceRow(title: "Menu Bar Icon") {
            ForEach(settings.available) { style in
                ChoiceTile(name: style.name, selected: style == settings.style) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.ink.opacity(0.08))
                        Image(nsImage: MenuBarLogo.image(.idle, style: style))
                            .renderingMode(.template)
                            .resizable()
                            .foregroundStyle(Theme.ink)
                            .frame(width: 36, height: 36)
                    }
                }
                .onTapGesture { settings.style = style }
            }
            UploadTile { try settings.upload($0) }
        }
    }
}

/// "Upload…": picks an image and hands it over; shows why when it can't be used.
private struct UploadTile: View {
    let use: (NSImage) throws -> Void
    @ViewState private var problem: String?

    var body: some View {
        ChoiceTile(name: "Upload…", selected: false) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Theme.mutedInk.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .overlay(Image(systemName: "plus").font(.system(size: 20, weight: .medium)).foregroundStyle(Theme.mutedInk))
        }
        .onTapGesture(perform: pick)
        .help(problem ?? "Use your own image")
    }

    private func pick() {
        guard let image = CustomIcons.pickImage(title: "Choose an image") else { return }
        do { try use(image); problem = nil } catch { problem = "Couldn't use that image: \(error.localizedDescription)" }
    }
}

/// A titled row of choice tiles.
private struct ChoiceRow<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased()).font(Theme.rounded(10, .bold)).foregroundStyle(Theme.mutedInk)
            HStack(spacing: 14) { content }
        }
    }
}

/// A 72pt preview with a name under it; the selected one gets the accent ring and a check.
private struct ChoiceTile<Preview: View>: View {
    let name: String
    let selected: Bool
    @ViewBuilder let preview: Preview

    var body: some View {
        VStack(spacing: 6) {
            preview
                .frame(width: 72, height: 72)
                .padding(4)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(selected ? Theme.flame : Color.clear, lineWidth: 2))
            HStack(spacing: 5) {
                if selected { Image(systemName: "checkmark.circle.fill").font(.system(size: 10)).foregroundStyle(Theme.flame) }
                Text(name).font(Theme.rounded(12, selected ? .semibold : .regular))
            }
        }
        .contentShape(Rectangle())
        .pointer()
    }
}

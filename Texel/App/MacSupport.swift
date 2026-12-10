import SwiftUI

/// Texel on a Mac is the iPad build running on Apple silicon ("Designed for iPad").
enum MacSupport {
    /// True when the iPad build runs on a Mac.
    static let isMac = ProcessInfo.processInfo.isiOSAppOnMac
}

// MARK: - Environment for presented screens

/// The app's shared objects and its teal tint, handed to every presented screen explicitly (`.texelEnvironment()` on each
/// sheet and cover).
/// On a Mac, a sheet's root could be laid out without the app's environment and crash with "No Observable object of type
/// LibraryStore found": the game sheet as soon as a game started. RootView registers them as it draws.
/// On iPhone and iPad this passes the same objects a second time, so nothing changes there.
struct TexelObjects {
    let cloudSync: CloudSync, app: AppModel, library: LibraryStore, launcher: LauncherStore, pad: ControllerManager
    let controls: SystemControls, status: DeviceStatus, audio: MenuAudio, music: MusicLink
    let skins: SkinStore, mappings: MappingStore, touchLayouts: TouchLayoutStore

    @MainActor static var shared: TexelObjects?
}

private struct TexelEnvironment: ViewModifier {
    @MainActor func body(content: Content) -> some View {
        // Every presented screen also carries the app's teal outside its own NavigationStack, in SwiftUI and in UIKit,
        // so its rows, icons, toggles and buttons keep it (see WindowTint).
        if let o = TexelObjects.shared {
            content
                .environment(o.cloudSync).environment(o.app).environment(o.library).environment(o.launcher).environment(o.pad)
                .environment(o.controls).environment(o.status).environment(o.audio).environment(o.music)
                .environment(o.skins).environment(o.mappings).environment(o.touchLayouts)
                .keepsAppTint()
        } else {
            content.keepsAppTint()
        }
    }
}

extension View {
    /// See `TexelObjects`.
    func texelEnvironment() -> some View { modifier(TexelEnvironment()) }
}

// MARK: - Sheets that fill the window

/// Proposes the whole window to a sheet, so it opens as large as the Texel window instead of a small form sheet.
private struct FullWindowSizing: PresentationSizing {
    func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
        .infinity
    }
}

extension View {
    /// On a Mac, the sheet fills the Texel window (a sheet looked small there). Unchanged on iPhone and iPad.
    @ViewBuilder func fillsWindowOnMac() -> some View {
        if MacSupport.isMac { presentationSizing(FullWindowSizing()) } else { self }
    }
}

import SwiftUI

/// What changed in this version, shown once on the first launch after an update (not on a fresh install, where there
/// is nothing to compare with). Edit `items` and `version` for each release; the App Store notes in
/// `Config/AppStoreRelease.md` say the same in more words.
enum WhatsNew {
    struct Item: Identifiable {
        let symbol: String
        let title: String
        let detail: String
        var id: String { title }
    }

    static let version = "1.0.6"

    static let items: [Item] = [
        Item(symbol: "hand.tap.fill", title: "Hold buttons",
             detail: "Tap a touch button once to keep it pressed and again to let go. Choose which buttons hold in a game's settings, under Controller."),
        Item(symbol: "arrow.up.left.and.arrow.down.right", title: "Fit, Fill or Stretch with touch controls",
             detail: "Choose how the picture fills the screen while the touch controls show, for every game in Settings or for one game in its settings."),
        Item(symbol: "pencil", title: "Rename games",
             detail: "Give a game your own name from its page or by pressing and holding it. Search and sorting use it; cover art and manuals still find the game. Settings can also hide names in the grid for covers only."),
        Item(symbol: "speaker.wave.2.fill", title: "Game sound in Silent Mode",
             detail: "Turn it on in Settings to hear games with the Ring/Silent switch on silent. Music from other apps keeps playing."),
        Item(symbol: "gamecontroller.fill", title: "Better with controllers on iPad",
             detail: "Controller buttons no longer open the game menu by accident, and the d-pad moves through the game menu as it is laid out."),
        Item(symbol: "l.joystick.fill", title: "L3 and R3 on Switch touch controls",
             detail: "Click the sticks in Switch games from the touch controls. On iPhone Duo, skins use the whole cover screen when it is folded."),
        Item(symbol: "flask.fill", title: "New in Kestrel Labs",
             detail: "Export and import saves for Switch, Wii, Wii U, PSP and Vita games as a zip, and slide your finger from one button to the next."),
        Item(symbol: "wrench.and.screwdriver.fill", title: "Fixes",
             detail: "Dreamcast games such as Crazy Taxi run at the right speed, and a game's page fits an iPhone held sideways."),
    ]

    private static let key = "whatsNew.lastShownVersion"

    /// True once per version for players who already used Texel. A fresh install records the version silently.
    @MainActor
    static func shouldShow(hasGames: Bool, defaults: UserDefaults = .standard, arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        // Device and UI test launches go straight to their game or screen.
        let testHooks = ["-openGame", "-playPath", "-importInbox", "-installSystemFile", "-forceTouchPad", "-skipWhatsNew", "-showWhatsNew"]
        if arguments.contains("-showWhatsNew") { return true }
        if arguments.contains(where: testHooks.contains) { return false }
        let shown = defaults.string(forKey: key)
        if shown == version { return false }
        if shown == nil && !hasGames {
            defaults.set(version, forKey: key)
            return false
        }
        return true
    }

    static func markShown(defaults: UserDefaults = .standard) {
        defaults.set(version, forKey: key)
    }
}

struct WhatsNewSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(String(format: "What's new in Kestrel Lab %@".localized, WhatsNew.version))
                        .font(Theme.display(30))
                        .foregroundStyle(Theme.brand)
                    Text("Here's what changed in this update.")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                }
                .padding(.top, 28)

                VStack(alignment: .leading, spacing: 18) {
                    ForEach(WhatsNew.items) { item in
                        HStack(alignment: .top, spacing: 14) {
                            Image(systemName: item.symbol)
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(Theme.v)
                                .frame(width: 40, height: 40)
                                .background(Theme.v.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.title.localized)
                                    .font(.system(.headline, design: .rounded))
                                    .foregroundStyle(.white)
                                Text(item.detail.localized)
                                    .font(.subheadline)
                                    .foregroundStyle(.white.opacity(0.72))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(18)
                .glassCard(cornerRadius: 22)
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 12)
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        // The button sits in its own bar below the list, so the list scrolls up to it and never under it.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            Button {
                WhatsNew.markShown()
                dismiss()
            } label: {
                Text("Continue")
                    .font(.system(.headline, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: 420, minHeight: 52)
                    .background(Theme.brand, in: Capsule())
            }
            .accessibilityIdentifier("whatsNew.continue")
            .padding(.horizontal, 22)
            .padding(.top, 14)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity)
            .background(Theme.graphite)
            .overlay(alignment: .top) {
                LinearGradient(colors: [Theme.graphite.opacity(0), Theme.graphite], startPoint: .top, endPoint: .bottom)
                    .frame(height: 24)
                    .offset(y: -24)
                    .allowsHitTesting(false)
            }
        }
        .background(Theme.graphite.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onDisappear { WhatsNew.markShown() }
    }
}

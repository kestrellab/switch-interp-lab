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

    static let version = "1.0.5"

    static let items: [Item] = [
        Item(symbol: "gift.fill", title: "Every feature is free",
             detail: "Rewind, 4× fast forward, unlimited save states, higher resolutions, every skin, and controls and touch layouts for each game are on for everyone. There is nothing to buy."),
        Item(symbol: "macbook.and.iphone", title: "Kestrel Lab for Mac is coming",
             detail: "The Mac version is on the way, with your saves in sync between iPhone, iPad and Mac."),
        Item(symbol: "bolt.fill", title: "Faster Switch games",
             detail: "Zorro and other 3D games run faster, and TMNT: Shredder's Revenge no longer closes after its logos."),
        Item(symbol: "person.crop.circle", title: "Your name in Switch games",
             detail: "Choose the name Switch games greet you with in Settings, and see a game's installed updates and DLC on its page."),
        Item(symbol: "square.grid.2x2.fill", title: "Covers for iOS games",
             detail: "iOS games in grid view get cover art like console games, and switching between grid and list is smoother."),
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

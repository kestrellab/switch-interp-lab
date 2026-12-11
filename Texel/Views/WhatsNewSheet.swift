import SwiftUI

/// Everything Kestrel Lab adds on top of Texel (the list is in WhatsNewList.swift). Shown once on the first launch of
/// each new build for players who used the app before (not on a fresh install, which gets the welcome tour), and again
/// from Settings > What's New.
enum WhatsNew {
    /// The build last shown, from CFBundleVersion (each TestFlight build has a higher one).
    private static let buildKey = "kestrel.whatsNew.lastSeenBuild"
    /// Texel's own record (a version string). Onboarding and CloudSync read it to tell a returning player from a new
    /// one, so it is still written.
    private static let legacyKey = "whatsNew.lastShownVersion"

    static var build: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
    }

    static var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    }

    /// True once per build for players who already used the app. A fresh install records the build silently.
    /// Call `Onboarding.shouldShow` first: it reads the legacy record before this writes it.
    @MainActor
    static func shouldShow(hasGames: Bool, defaults: UserDefaults = .standard, arguments: [String] = ProcessInfo.processInfo.arguments) -> Bool {
        // Device and UI test launches go straight to their game or screen.
        let testHooks = ["-openGame", "-playPath", "-importInbox", "-installSystemFile", "-forceTouchPad", "-skipWhatsNew", "-showWhatsNew"]
        if arguments.contains("-showWhatsNew") { return true }
        if arguments.contains(where: testHooks.contains) { return false }
        let seen = defaults.string(forKey: buildKey)
        if seen == build { return false }
        if seen == nil {
            // Someone who used Texel or an earlier Kestrel Lab build: games, the welcome tour done, or Texel's record.
            let returning = hasGames || defaults.bool(forKey: "onboarding.done") || defaults.string(forKey: legacyKey) != nil
            if !returning {
                markShown(defaults: defaults)
                return false
            }
        }
        return true
    }

    static func markShown(defaults: UserDefaults = .standard) {
        defaults.set(build, forKey: buildKey)
        defaults.set(version, forKey: legacyKey)
    }
}

struct WhatsNewSheet: View {
    @Environment(\.dismiss) private var dismiss

    private var topics: [WhatsNew.Topic] { WhatsNew.orderedTopics }

    private var firstFocusID: String? {
        guard let topic = topics.first, !topic.items.isEmpty else { return nil }
        return Self.focusID(topic, 0)
    }

    private static func focusID(_ topic: WhatsNew.Topic, _ index: Int) -> String {
        "whatsNew.\(topic.id).\(index)"
    }

    private var subtitle: String {
        let build = WhatsNew.build
        let lead = "Everything Kestrel Lab adds on top of Texel. Lines marked New arrived in this build.".localized
        guard !build.isEmpty else { return lead }
        return lead + " " + String(format: "Version %@ (build %@).".localized, WhatsNew.version, build)
    }

    private func close() {
        WhatsNew.markShown()
        dismiss()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                ForEach(topics) { topic in
                    topicCard(topic)
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 12)
            .frame(maxWidth: 620, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padScrollTop()
            .padScrollsToTop(Set([firstFocusID].compactMap { $0 }))
        }
        // The button sits in its own bar below the list, so the list scrolls up to it and never under it.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            continueBar
        }
        .background(Theme.graphite.ignoresSafeArea())
        .preferredColorScheme(.dark)
        // Controller: the d-pad or stick moves line by line (the list scrolls along), A or B closes.
        .padFocusScope("whatsNew", initial: firstFocusID, back: { close() }, extra: { command in
            guard command == .confirm else { return false }
            close()
            return true
        })
        .onDisappear { WhatsNew.markShown() }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("What's new in Kestrel Lab")
                .font(Theme.display(30))
                .foregroundStyle(Theme.brand)
            Text(verbatim: subtitle)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 28)
    }

    private func topicCard(_ topic: WhatsNew.Topic) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: topic.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(Theme.v)
                    .frame(width: 34, height: 34)
                    .background(Theme.v.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(topic.title.localized)
                    .font(.system(.headline, design: .default))
                    .foregroundStyle(.white)
            }
            .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(topic.items.enumerated()), id: \.offset) { index, item in
                    itemRow(item)
                        .padFocusable(Self.focusID(topic, index), cornerRadius: 10) { close() }
                }
            }
        }
        .padding(18)
        .glassCard(cornerRadius: 22)
    }

    private func itemRow(_ item: WhatsNew.Item) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(Theme.v.opacity(0.8))
                .frame(width: 6, height: 6)
                .padding(.top, 7)
            VStack(alignment: .leading, spacing: 4) {
                if item.isNew {
                    Text("NEW")
                        .font(.system(size: 10, weight: .heavy, design: .default))
                        .foregroundStyle(Theme.graphite)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Theme.v, in: Capsule())
                }
                Text(item.text.localized)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 3)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    private var continueBar: some View {
        Button {
            close()
        } label: {
            Text("Continue")
                .font(.system(.headline, design: .default))
                .foregroundStyle(.white)
                .frame(maxWidth: 420, minHeight: 52)
                .background(Theme.brand, in: Capsule())
        }
        .accessibilityIdentifier("whatsNew.continue")
        .padFocusable("whatsNew.continue", cornerRadius: 26) { close() }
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
}

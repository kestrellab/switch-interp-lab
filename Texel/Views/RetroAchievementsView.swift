import SwiftUI

/// Settings › RetroAchievements: sign-in, the (unavailable) hardcore switch and the consoles that have achievements.
struct RetroAchievementsView: View {
    @State private var achievements = RetroAchievements.shared
    @State private var user = ""
    @State private var password = ""
    @State private var problem: String?
    @State private var confirmSignOut = false
    @AppStorage(RetroAchievementsView.showChallengeBadgesKey) private var showChallengeBadges = true
    @FocusState private var focus: Field?

    static let showChallengeBadgesKey = "retroAchievementsShowChallengeBadges"

    private enum Field { case user, password }

    var body: some View {
        Form {
            if let account = achievements.account {
                Section {
                    LabeledContent("Signed in as", value: account.displayName)
                    LabeledContent("Softcore points", value: account.softcorePoints.formatted())
                    Link("Open your profile", destination: URL(string: "https://retroachievements.org/user/\(account.user)")!)
                    Button("Sign out", role: .destructive) { confirmSignOut = true }
                } header: {
                    Text("Account")
                } footer: {
                    Text("Kestrel Lab keeps only a sign-in token in your Keychain, never your password.")
                }
            } else {
                Section {
                    TextField("User name", text: $user)
                        .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focus, equals: .user).submitLabel(.next)
                        .onSubmit { focus = .password }
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .focused($focus, equals: .password).submitLabel(.go)
                        .onSubmit(signIn)
                    if achievements.signingIn {
                        HStack { ProgressView(); Text("Signing in") }
                    } else {
                        Button("Sign in", action: signIn)
                            .disabled(user.trimmingCharacters(in: .whitespaces).isEmpty || password.isEmpty)
                    }
                } header: {
                    Text("Account")
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        if let problem { Text(problem.localized).foregroundStyle(.red) }
                        Text("Earn achievements in your games with a free RetroAchievements account. Kestrel Lab keeps only a sign-in token in your Keychain, never your password.")
                        Link("Create an account at retroachievements.org", destination: URL(string: "https://retroachievements.org/createaccount.php")!)
                    }
                }
            }
            Section {
                Toggle("Hardcore mode", isOn: .constant(false)).disabled(true)
            } footer: {
                Text("Hardcore unlocks need RetroAchievements to approve Kestrel Lab, which hasn't happened yet. Until then, achievements unlock in softcore and saves, rewind and cheats keep working.")
            }
            Section {
                Toggle("Show challenge badges", isOn: $showChallengeBadges)
            } footer: {
                Text("Badges for achievements the game is tracking right now, shown at the top of the screen until you earn or fail them.")
            }
            Section {
                Text(ListFormatter.localizedString(byJoining: RetroAchievements.supportedSystems.map(\.name)) + ".")
            } header: {
                Text("Consoles")
            } footer: {
                Text("Achievements load when a game starts and appear on each game's page.")
            }
        }
        .labelStyle(.tealIcon)
        .navigationTitle("RetroAchievements")
        .confirmationDialog("Sign out of RetroAchievements?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { achievements.signOut() }
        }
    }

    private func signIn() {
        let name = user.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !password.isEmpty, !achievements.signingIn else { return }
        problem = nil
        Task {
            problem = await achievements.signIn(user: name, password: password)
            if problem == nil { password = "" }
        }
    }
}

/// The unlock pop-up at the top of the game screen.
struct AchievementBanner: View {
    @State private var achievements = RetroAchievements.shared
    /// Settings › RetroAchievements › Show challenge badges. Off hides the badges only; challenges still unlock.
    @AppStorage(RetroAchievementsView.showChallengeBadgesKey) private var showChallengeBadges = true

    var body: some View {
        VStack(spacing: 8) {
            unlockBanner
            HStack(alignment: .top) {
                // Challenges in progress: their badges stay up until the achievement unlocks or the attempt fails.
                HStack(spacing: 6) {
                    ForEach(showChallengeBadges ? achievements.challenges : []) { challenge in
                        AsyncImage(url: challenge.badgeURL) { image in image.resizable() } placeholder: { Color.white.opacity(0.1) }
                            .frame(width: 32, height: 32)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.yellow.opacity(0.8), lineWidth: 1.5))
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                Spacer(minLength: 8)
                if let progress = achievements.progress {
                    HStack(spacing: 8) {
                        AsyncImage(url: progress.badgeURL) { image in image.resizable() } placeholder: { Color.white.opacity(0.1) }
                            .frame(width: 28, height: 28)
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                        Text(progress.text).font(.caption.weight(.semibold).monospacedDigit())
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).padding(.vertical, 6)
                    .background(.black.opacity(0.7), in: Capsule())
                    .transition(.opacity)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: "\(progress.title), \(progress.text)"))
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, achievements.banner == nil ? 12 : 0)
        }
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.25), value: achievements.challenges)
        .animation(.easeInOut(duration: 0.25), value: achievements.progress)
    }

    private var unlockBanner: some View {
        Group {
            if let unlock = achievements.banner {
                HStack(spacing: 12) {
                    if let url = unlock.badgeURL {
                        AsyncImage(url: url) { image in image.resizable() } placeholder: { Color.white.opacity(0.1) }
                            .frame(width: 44, height: 44)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    } else {
                        Image(systemName: "trophy.fill").font(.title2).foregroundStyle(.yellow).frame(width: 44, height: 44)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(unlock.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        if !unlock.detail.isEmpty { Text(unlock.detail).font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(2) }
                    }
                    if unlock.points > 0 {
                        Text("\(unlock.points)").font(.caption.weight(.bold)).padding(.horizontal, 8).padding(.vertical, 4)
                            .background(.yellow.opacity(0.85), in: Capsule()).foregroundStyle(.black)
                    }
                }
                .foregroundStyle(.white)
                .padding(10)
                .frame(maxWidth: 420)
                .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 16))
                .padding(.top, 12)
                .transition(.move(edge: .top).combined(with: .opacity))
                .task(id: unlock.id) {
                    try? await Task.sleep(for: .seconds(4))
                    withAnimation { if achievements.banner?.id == unlock.id { achievements.banner = nil } }
                }
                .allowsHitTesting(false)
                .accessibilityElement(children: .combine)
            }
        }
        .animation(.spring(duration: 0.35), value: achievements.banner)
    }
}

/// The achievements button on a game's page, from the last time it was played while signed in. Hidden until then.
struct GameAchievementsButton: View {
    let game: Game
    let height: CGFloat
    @State private var record: RetroAchievements.GameRecord?
    @State private var showList = false

    var body: some View {
        Group {
            if let record, !record.achievements.isEmpty {
                Button { showList = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "trophy")
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Achievements").lineLimit(1).minimumScaleFactor(0.8)
                            Text(verbatim: "\(record.achievements.filter(\.unlocked).count) / \(record.achievements.count)")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
                    .padding(.horizontal, 16)
                    .glassCard(cornerRadius: 18)
                }
                .padFocusable("achievements") { showList = true }
                .sheet(isPresented: $showList) {
                    NavigationStack { GameAchievementsList(record: record) }
                        .padFocusScope("achievements", back: { showList = false })
                        .texelEnvironment()
                }
            }
        }
        .onAppear { record = RetroAchievements.record(for: game.id) }
    }
}

private struct GameAchievementsList: View {
    let record: RetroAchievements.GameRecord

    var body: some View {
        List {
            Section {
                ForEach(record.achievements.sorted { ($0.unlocked ? 0 : 1, $0.id) < ($1.unlocked ? 0 : 1, $1.id) }) { item in
                    HStack(spacing: 12) {
                        AsyncImage(url: item.unlocked ? item.badgeURL : item.lockedBadgeURL) { image in image.resizable() }
                            placeholder: { Color.secondary.opacity(0.15) }
                            .frame(width: 48, height: 48)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.body.weight(.semibold))
                            Text(item.description).font(.footnote).foregroundStyle(.secondary)
                            if let date = item.unlockedAt {
                                Text(date, format: .dateTime.day().month().year()).font(.caption).foregroundStyle(.secondary)
                            } else if let progress = item.progress {
                                HStack(spacing: 8) {
                                    ProgressView(value: min(1, max(0, (item.progressPercent ?? 0) / 100)))
                                        .frame(maxWidth: 120)
                                    Text(progress).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Spacer()
                        Text("\(item.points)").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    }
                    .opacity(item.unlocked ? 1 : 0.6)
                }
            } footer: {
                Text("Softcore. Updated each time you play this game while signed in to RetroAchievements.")
            }
            if let leaderboards = record.leaderboards, !leaderboards.isEmpty {
                Section {
                    ForEach(leaderboards) { board in
                        NavigationLink { LeaderboardView(board: board) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(board.title).font(.body.weight(.semibold))
                                if !board.description.isEmpty {
                                    Text(board.description).font(.footnote).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Leaderboards")
                } footer: {
                    Text("RetroAchievements only records leaderboard scores in Hardcore, so scores from Kestrel Lab aren't sent. You can still see everyone's rankings.")
                }
            }
        }
        .labelStyle(.tealIcon)
        .navigationTitle(record.raTitle)
    }
}

/// One leaderboard's rankings from RetroAchievements: the top 50, or the entries around you.
private struct LeaderboardView: View {
    let board: RetroAchievements.Leaderboard
    @State private var aroundYou = false
    @State private var entries: [RetroAchievements.LeaderboardEntry] = []
    @State private var total = 0
    @State private var problem: String?
    @State private var loading = true

    var body: some View {
        List {
            if RetroAchievements.shared.account != nil {
                Picker("Show", selection: $aroundYou) {
                    Text("Top 50").tag(false)
                    Text("Around you").tag(true)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            Section {
                if loading {
                    HStack { Spacer(); ProgressView(); Spacer() }
                } else if let problem {
                    Text(problem).foregroundStyle(.secondary)
                } else if entries.isEmpty {
                    Text(aroundYou ? "You have no score on this leaderboard." : "No scores yet.").foregroundStyle(.secondary)
                } else {
                    ForEach(entries) { entry in
                        HStack(spacing: 12) {
                            Text(verbatim: "\(entry.rank)").font(.body.monospacedDigit().weight(.semibold))
                                .frame(minWidth: 36, alignment: .leading)
                            Text(verbatim: entry.user).fontWeight(entry.isYou ? .bold : .regular)
                            Spacer()
                            Text(verbatim: entry.score).font(.body.monospacedDigit())
                        }
                        .foregroundStyle(entry.isYou ? Theme.v : .primary)
                    }
                }
            } header: {
                if !board.description.isEmpty { Text(board.description) }
            } footer: {
                if total > 0 { Text(String(format: "%lld entries".localized, total)) }
            }
        }
        .labelStyle(.tealIcon)
        .navigationTitle(board.title)
        .navigationBarTitleDisplayMode(.inline)
        .task(id: aroundYou) {
            loading = true
            let result = await RetroAchievements.fetchLeaderboard(board.id, aroundYou: aroundYou)
            entries = result.entries
            total = result.total
            problem = result.problem
            loading = false
        }
    }
}

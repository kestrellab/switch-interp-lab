import SwiftUI

/// "How to play online": for each way of playing online, a short animation of the screens to go through, a finger
/// tapping what to tap, with the written steps beside it. It plays like a video (play, pause, back, next, tap a step to
/// jump to it) but it is drawn live, so it follows the app's theme and language.
struct OnlineTutorialView: View {
    @State var guide: OnlineGuide
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var step = 0
    @State private var playing = true
    /// Within a step: 0 the screen appears, 1 the finger moves to its target, 2 it presses, 3 the screen reacts.
    @State private var phase = 0
    @State private var run = UUID()

    private var steps: [TutorialStep] { guide.steps }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    guidePicker
                    stage
                    controls
                    stepList
                    if let note = guide.note {
                        Text(note.localized)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .navigationTitle("How to play online")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .task(id: run) { await play() }
        .onChange(of: guide) { restart(at: 0) }
    }

    // MARK: Guide chips

    private var guidePicker: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(OnlineGuide.allCases) { item in
                        Button {
                            withAnimation(.smooth) { guide = item }
                        } label: {
                            Label(item.title.localized, systemImage: item.symbol)
                                .font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 12)
                                .frame(height: 34)
                                .foregroundStyle(item == guide ? Color.white : Color.primary)
                                .background {
                                    if item == guide { Capsule().fill(Theme.brand) } else { Capsule().fill(.white.opacity(0.08)) }
                                }
                        }
                        .buttonStyle(.plain)
                        .id(item)
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            .onAppear { proxy.scrollTo(guide, anchor: .center) }
        }
    }

    // MARK: The animated screen

    private var stage: some View {
        let current = steps[step]
        return VStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 34, style: .continuous)
                    .fill(Color.black)
                    .overlay {
                        RoundedRectangle(cornerRadius: 34, style: .continuous)
                            .strokeBorder(.white.opacity(0.18), lineWidth: 1.5)
                    }
                MockScreenView(screen: current.screen, target: current.target, arrived: phase >= 1, pressed: phase >= 2, reacted: phase >= 3)
                    .padding(10)
                    .id("\(guide.rawValue)-\(step)")
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                            removal: .move(edge: .leading).combined(with: .opacity)))
                    .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            }
            .frame(width: 250, height: 420)
            .clipped()
            .accessibilityElement(children: .combine)
            .accessibilityLabel(current.caption.localized)

            Text(current.caption.localized)
                .font(.body.weight(.semibold))
                .multilineTextAlignment(.center)
                .frame(minHeight: 66, alignment: .top)
                .id("caption-\(guide.rawValue)-\(step)")
                .transition(.opacity)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Play, pause, back, next

    private var controls: some View {
        HStack(spacing: 22) {
            Button { restart(at: max(step - 1, 0)) } label: { Image(systemName: "backward.fill") }
                .disabled(step == 0)
                .accessibilityLabel("Previous step")
            Button {
                if !playing && step == steps.count - 1 && phase >= 3 { restart(at: 0); playing = true; return }
                playing.toggle()
                if playing { run = UUID() }
            } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.title2)
                    .frame(width: 54, height: 54)
                    .background(Theme.brand, in: Circle())
                    .foregroundStyle(.white)
            }
            .accessibilityLabel(playing ? "Pause" : "Play")
            Button { restart(at: min(step + 1, steps.count - 1)) } label: { Image(systemName: "forward.fill") }
                .disabled(step == steps.count - 1)
                .accessibilityLabel("Next step")
        }
        .font(.title3)
        .buttonStyle(.plain)
        .overlay(alignment: .bottom) {
            // Progress through the guide.
            HStack(spacing: 5) {
                ForEach(steps.indices, id: \.self) { index in
                    Capsule()
                        .fill(index == step ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(Color.white.opacity(index < step ? 0.55 : 0.2)))
                        .frame(width: index == step ? 18 : 6, height: 6)
                }
            }
            .offset(y: 22)
        }
        .padding(.bottom, 22)
    }

    // MARK: Written steps

    private var stepList: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, item in
                Button { restart(at: index) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Text("\(index + 1)")
                            .font(.subheadline.weight(.heavy))
                            .frame(width: 26, height: 26)
                            .background {
                                if index == step { Circle().fill(Theme.brand) } else { Circle().fill(.white.opacity(0.1)) }
                            }
                            .foregroundStyle(.white)
                        Text(item.caption.localized)
                            .font(.subheadline)
                            .foregroundStyle(index == step ? .primary : .secondary)
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.vertical, 9)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: Timing

    private func restart(at index: Int) {
        withAnimation(.smooth(duration: 0.35)) {
            step = index
            phase = 0
        }
        run = UUID()
    }

    /// One step: the screen settles, the finger travels to its target and presses, the screen reacts, then the next
    /// step. Paused, the step stays as it is; the reaction still shows so the step reads on its own.
    private func play() async {
        func wait(_ seconds: Double) async -> Bool {
            try? await Task.sleep(for: .seconds(seconds))
            return !Task.isCancelled
        }
        while !Task.isCancelled {
            guard playing else {
                withAnimation(.smooth(duration: 0.3)) { phase = 3 }
                return
            }
            if phase == 0 {
                guard await wait(0.7) else { return }
                withAnimation(reduceMotion ? .none : .easeInOut(duration: 0.8)) { phase = 1 }
                guard await wait(1.0) else { return }
                withAnimation(.easeOut(duration: 0.15)) { phase = 2 }
                guard await wait(0.25) else { return }
                withAnimation(.smooth(duration: 0.35)) { phase = 3 }
            }
            guard await wait(steps[step].hold), playing else { return }
            if step < steps.count - 1 {
                withAnimation(.smooth(duration: 0.45)) { step += 1; phase = 0 }
            } else {
                playing = false
                return
            }
        }
    }
}

// MARK: - Guides

enum OnlineGuide: String, CaseIterable, Identifiable {
    case friend, pc, dreamcast, psp, nintendoSwitch, gamecube, ds, wii

    var id: String { rawValue }

    /// The guide for a console's section in Settings › Online.
    init(_ console: OnlinePlay.Console) {
        switch console {
        case .dreamcast: self = .dreamcast
        case .psp: self = .psp
        case .nintendoSwitch: self = .nintendoSwitch
        case .gamecube: self = .gamecube
        case .nds: self = .ds
        case .wii: self = .wii
        }
    }

    var title: String {
        switch self {
        case .friend: "With a friend"
        case .pc: "With a PC"
        case .dreamcast: "Dreamcast"
        case .psp: "PSP"
        case .nintendoSwitch: "Switch"
        case .gamecube: "GameCube"
        case .ds: "DS"
        case .wii: "Wii"
        }
    }

    var symbol: String {
        switch self {
        case .friend: "person.2.fill"
        case .pc: "desktopcomputer"
        case .dreamcast: "phone.connection"
        case .psp: "wifi"
        case .nintendoSwitch: "antenna.radiowaves.left.and.right"
        case .gamecube: "cable.connector"
        case .ds, .wii: "globe"
        }
    }

    /// A line under the steps: what the guide is for, and what to know.
    var note: String? {
        switch self {
        case .friend: "For two players on older consoles and the GameCube. Both of you need Kestrel Lab with the same build and exactly the same game file. Only your buttons travel between the phones, through Game Center."
        case .pc: "For older consoles (NES, SNES, Genesis and others like them) when the phone and the PC run the same core. The room code only introduces the two; the game itself plays directly between them."
        case .dreamcast: "Works with Phantasy Star Online, Quake III Arena, ChuChu Rocket!, Alien Front Online, Daytona USA and about 60 more."
        case .psp: "For ad hoc games such as Monster Hunter Freedom Unite, Tekken 6 and Dissidia. Every player must pick the same server."
        case .nintendoSwitch: "For games' local wireless mode: Mario Kart 8 Deluxe, Super Smash Bros. Ultimate, Animal Crossing and others. Everyone needs the same game version. This is never Nintendo Switch Online."
        case .gamecube: "Built in is for Phantasy Star Online and Homeland. XLink Kai is for the LAN games (Mario Kart: Double Dash!!, Kirby Air Ride, 1080° Avalanche) and needs a computer on the same Wi-Fi running XLink Kai."
        case .ds: "For DS games that used Nintendo Wi-Fi Connection: Mario Kart DS, the Pokémon games, Animal Crossing: Wild World, Tetris DS and more."
        case .wii: "For Wii games that used Nintendo Wi-Fi Connection. With WiiLink WFC, Mario Kart Wii and about 300 other Wii discs work."
        }
    }

    var steps: [TutorialStep] {
        switch self {
        case .friend:
            [
                TutorialStep("Open the game's page and tap Play online with a friend.",
                             .page("Super Mario Bros.", rows: [.button("play.fill", "Play", prominent: true),
                                                               .button("person.2.fill", "Play online with a friend")]), target: 1),
                TutorialStep("Tap Invite a friend.",
                             .sheet("Play online", rows: [.info("arrow.uturn.backward.circle", "Rollback netplay: your buttons respond at once."),
                                                          .button("person.badge.plus", "Invite a friend"),
                                                          .button("person.2.wave.2", "Find a player with this game")]), target: 1),
                TutorialStep("Pick your friend from Game Center and send the invite.",
                             .sheet("Game Center", rows: [.person("Alex"), .person("Jordan"), .person("Riley"),
                                                          .button("paperplane.fill", "Send", prominent: true)]), target: 0, react: .check),
                TutorialStep("Your friend gets a notification and taps it. Kestrel Lab opens the same game for them.",
                             .notification(app: "Game Center", text: "Join Super Mario Bros. in Kestrel Lab?"), target: 0),
                TutorialStep("The game starts on both phones. Whoever invited is the host; their settings are used.",
                             .game(lines: ["CONNECTED", "Player 2 joined", "", "▶ 1 PLAYER GAME", "   2 PLAYER GAME"]), target: nil, hold: 2.6),
                TutorialStep("No friend online? Find a player with this game matches you with anyone playing it.",
                             .sheet("Play online", rows: [.info("arrow.uturn.backward.circle", "Rollback netplay: your buttons respond at once."),
                                                          .button("person.badge.plus", "Invite a friend"),
                                                          .button("person.2.wave.2", "Find a player with this game")]), target: 2),
            ]
        case .pc:
            [
                TutorialStep("On the PC, start the game in Kestrel Lab for Windows, pause it and choose Play online · friends join with a code.",
                             .pc(title: "Kestrel Lab for Windows", lines: ["Paused", "Play online · friends join with a code", "Settings"]),
                             target: nil, hold: 2.8),
                TutorialStep("The PC opens a room and shows its code (it's copied, and it stays in the pause menu).",
                             .pc(title: "Kestrel Lab for Windows", lines: ["Online · 1 playing", "Room code", "LJ32LB"]), target: nil, hold: 2.8),
                TutorialStep("On your phone, open the same game's page and tap Play online with a friend.",
                             .page("Super Mario Bros.", rows: [.button("play.fill", "Play", prominent: true),
                                                               .button("person.2.fill", "Play online with a friend")]), target: 1),
                TutorialStep("Under Play with a PC, tap Join with a code.",
                             .sheet("Play online", rows: [.button("person.badge.plus", "Invite a friend"),
                                                          .header("Play with a PC"),
                                                          .button("plus.circle", "Host"),
                                                          .button("number", "Join with a code")]), target: 3),
                TutorialStep("Type the room code from the PC and tap Join.",
                             .sheet("Join a PC", rows: [.field("Room code", typed: "LJ32LB"),
                                                        .button("arrow.right.circle.fill", "Join", prominent: true)]), target: 1, react: .typing),
                TutorialStep("The phone connects to the PC and the game starts on both. You can also host on the phone: on the PC, choose Settings › Playing › Online › Join a friend's game… and type the phone's code.",
                             .game(lines: ["CONNECTED TO PC", "2 players", "", "▶ START"]), target: nil, hold: 2.8),
            ]
        case .dreamcast:
            [
                TutorialStep("Open Settings › Playing, then Online.", .settings(rows: [.link("globe", "Online")]), target: 0),
                TutorialStep("Under Dreamcast, turn on Online play for every game.",
                             .sheet("Online", rows: [.header("Dreamcast"), .toggle("Online play", on: false),
                                                     .toggle("Broadband adapter instead of the modem", on: false)]), target: 1, react: .toggle),
                TutorialStep("Read the note about community servers and tap Turn on.",
                             .alert("Community servers", text: "Online play uses servers run by volunteers, never Sega's.", button: "Turn on"), target: 0),
                TutorialStep("Start the game and open its network or online menu. Any dial-up login works (DCNet suggests flycast1 / password).",
                             .game(lines: ["NETWORK SETTINGS", "User: flycast1", "Password: ********", "", "▶ CONNECT"]), target: nil, hold: 2.6),
                TutorialStep("The game dials out and Flycast's DCNet connects it to the community servers.",
                             .game(lines: ["DIALING…", "", "CONNECTED", "Welcome to the lobby"]), target: nil, hold: 2.6),
            ]
        case .psp:
            [
                TutorialStep("Open Settings › Playing, then Online.", .settings(rows: [.link("globe", "Online")]), target: 0),
                TutorialStep("Under PSP, turn on Online play.",
                             .sheet("Online", rows: [.header("PSP"), .toggle("Online play", on: false),
                                                     .value("Ad hoc server", "Socom Adhoc Server"), .field("Nickname", typed: "")]),
                             target: 1, react: .toggle),
                TutorialStep("Pick an ad hoc server. Everyone you play with must pick the same one.",
                             .sheet("Ad hoc server", rows: [.choice("Socom Adhoc Server", picked: true), .choice("Madness Gaming Network", picked: false),
                                                            .choice("Psi-Hate", picked: false)]), target: 0, react: .check),
                TutorialStep("Type a nickname of at least 3 letters or digits. Other players see it.",
                             .sheet("Online", rows: [.header("PSP"), .toggle("Online play", on: true),
                                                     .value("Ad hoc server", "Socom Adhoc Server"), .field("Nickname", typed: "Kestrel")]),
                             target: 3, react: .typing),
                TutorialStep("In the game, choose its ad hoc or multiplayer mode and make or join a room with your friends.",
                             .game(lines: ["MULTIPLAYER", "▶ AD HOC PARTY", "   CREATE ROOM", "   JOIN ROOM"]), target: nil, hold: 2.8),
            ]
        case .nintendoSwitch:
            [
                TutorialStep("Open Settings › Playing, then Online.", .settings(rows: [.link("globe", "Online")]), target: 0),
                TutorialStep("Under Nintendo Switch, turn on Online play.",
                             .sheet("Online", rows: [.header("Nintendo Switch"), .toggle("Online play", on: false),
                                                     .value("LDN server", "ldn.ryujinx.app"), .field("Passphrase (optional)", typed: "")]),
                             target: 1, react: .toggle),
                TutorialStep("To play only with friends, tap New for a passphrase and send it to them. Without one you join the public rooms for your game.",
                             .sheet("Online", rows: [.header("Nintendo Switch"), .toggle("Online play", on: true),
                                                     .value("LDN server", "ldn.ryujinx.app"), .field("Passphrase (optional)", typed: "Ryujinx-1a2b3c4d")]),
                             target: 3, react: .typing),
                TutorialStep("Set the player name others will see.",
                             .sheet("Online", rows: [.header("Nintendo Switch"), .value("LDN server", "ldn.ryujinx.app"),
                                                     .field("Player name", typed: "Kestrel")]), target: 2, react: .typing),
                TutorialStep("Start the game and choose its local wireless mode (Local Play, Wireless Play). Friends with the same passphrase and game version appear there.",
                             .game(lines: ["LOCAL PLAY", "▶ CREATE ROOM", "   JOIN ROOM", "", "Searching for players…"]), target: nil, hold: 2.8),
            ]
        case .gamecube:
            [
                TutorialStep("Open Settings › Playing, then Online.", .settings(rows: [.link("globe", "Online")]), target: 0),
                TutorialStep("Under GameCube, turn on the Broadband adapter.",
                             .sheet("Online", rows: [.header("GameCube"), .toggle("Broadband adapter", on: false),
                                                     .value("Adapter", "Built in"), .field("DNS server (3.18.217.27)", typed: "")]),
                             target: 1, react: .toggle),
                TutorialStep("For Phantasy Star Online or Homeland, keep Adapter on Built in and leave the DNS box empty: Schtserv's server is used.",
                             .sheet("Online", rows: [.header("GameCube"), .toggle("Broadband adapter", on: true),
                                                     .value("Adapter", "Built in"), .field("DNS server (3.18.217.27)", typed: "")]),
                             target: 2, react: .check),
                TutorialStep("Start the game and choose its online option. It connects to the community server.",
                             .game(lines: ["PHANTASY STAR ONLINE", "▶ ONLINE", "", "Connecting…"]), target: nil, hold: 2.6),
                TutorialStep("For LAN games (Mario Kart: Double Dash!!, Kirby Air Ride), run XLink Kai on a computer on the same Wi-Fi, set Adapter to XLink Kai and type that computer's address.",
                             .sheet("Online", rows: [.header("GameCube"), .toggle("Broadband adapter", on: true),
                                                     .value("Adapter", "XLink Kai"), .field("XLink Kai computer's address", typed: "192.168.1.20")]),
                             target: 3, react: .typing),
                TutorialStep("Then start the game's LAN mode. XLink Kai links it with players everywhere as if they were in the same room.",
                             .game(lines: ["LAN MODE", "▶ START", "", "Players: 2"]), target: nil, hold: 2.6),
            ]
        case .ds, .wii:
            [
                TutorialStep("Open Settings › Playing, then Online.", .settings(rows: [.link("globe", "Online")]), target: 0),
                TutorialStep(self == .ds ? "Under Nintendo Wi-Fi, turn on Nintendo DS." : "Under Nintendo Wi-Fi, turn on Wii.",
                             .sheet("Online", rows: [.header("Nintendo Wi-Fi (DS & Wii)"), .toggle(self == .ds ? "Nintendo DS" : "Wii", on: false),
                                                     .choice("Wiimmfi", picked: true), .choice("WiiLink WFC", picked: false)]),
                             target: 1, react: .toggle),
                TutorialStep(self == .ds ? "Pick a server. Everyone you play with must use the same one."
                             : "Pick a server. WiiLink WFC works with Mario Kart Wii and about 300 other discs.",
                             .sheet("Online", rows: [.header("Nintendo Wi-Fi (DS & Wii)"), .toggle(self == .ds ? "Nintendo DS" : "Wii", on: true),
                                                     .choice("Wiimmfi", picked: self == .ds), .choice("WiiLink WFC", picked: self == .wii)]),
                             target: self == .ds ? 2 : 3, react: .check),
                TutorialStep("Start the game and choose its Nintendo WFC option. The first time, the game makes a new login and friend code.",
                             .game(lines: [self == .ds ? "MARIO KART DS" : "MARIO KART WII", "▶ NINTENDO WFC", "   FRIEND ROSTER", "",
                                           "Connecting…"]), target: nil, hold: 2.6),
                TutorialStep("Race or trade with players worldwide, or add friends by their friend codes.",
                             .game(lines: ["WORLDWIDE", "Players found: 11", "", "▶ START"]), target: nil, hold: 2.6),
            ]
        }
    }
}

// MARK: - Steps and drawn screens

struct TutorialStep {
    enum Reaction { case none, toggle, check, typing }

    let caption: String
    let screen: MockScreen
    /// The row the finger taps; nil shows the screen alone.
    let target: Int?
    let react: Reaction
    /// How long the step stays after its tap.
    let hold: Double

    init(_ caption: String, _ screen: MockScreen, target: Int?, react: Reaction = .none, hold: Double = 1.9) {
        self.caption = caption
        self.screen = screen
        self.target = target
        self.react = react
        self.hold = hold
    }
}

enum MockRow {
    case button(String, String, prominent: Bool = false)
    case info(String, String)
    case header(String)
    case toggle(String, on: Bool)
    case value(String, String)
    case field(String, typed: String)
    case choice(String, picked: Bool)
    case person(String)
    case link(String, String)
}

enum MockScreen {
    /// A game's page: its title and buttons.
    case page(String, rows: [MockRow])
    /// A sheet or settings page: a title and grouped rows.
    case sheet(String, rows: [MockRow])
    /// Settings, with the rows to find.
    case settings(rows: [MockRow])
    case alert(String, text: String, button: String)
    case notification(app: String, text: String)
    /// The game itself, as menu lines.
    case game(lines: [String])
    /// The Windows app.
    case pc(title: String, lines: [String])
}

/// Draws a step's screen and the finger tapping its target.
private struct MockScreenView: View {
    let screen: MockScreen
    let target: Int?
    let arrived: Bool
    let pressed: Bool
    let reacted: Bool
    /// Where each row sits, to send the finger there.
    @State private var frames: [Int: CGRect] = [:]

    var body: some View {
        ZStack(alignment: .topLeading) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if let target, let frame = frames[target] {
                // In from the lower right, onto the row.
                finger
                    .position(x: arrived ? frame.midX + 28 : frame.midX + 110,
                              y: arrived ? frame.midY + 22 : frame.midY + 190)
                    .opacity(arrived ? 1 : 0)
            }
        }
        .coordinateSpace(name: "mock")
        .onPreferenceChange(RowFrames.self) { frames = $0 }
    }

    private var finger: some View {
        Image(systemName: "hand.point.up.left.fill")
            .font(.system(size: 34))
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.6), radius: 4, y: 2)
            .overlay(alignment: .topLeading) {
                Circle()
                    .stroke(.white.opacity(pressed ? 0 : 0.8), lineWidth: 2)
                    .frame(width: pressed ? 44 : 10, height: pressed ? 44 : 10)
                    .offset(x: -12, y: -14)
                    .animation(.easeOut(duration: 0.45), value: pressed)
            }
            .scaleEffect(pressed ? 0.86 : 1)
    }

    @ViewBuilder
    private var content: some View {
        switch screen {
        case let .page(title, rows):
            VStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 14).fill(Theme.brand)
                    .opacity(0.6)
                    .frame(height: 120)
                    .overlay(alignment: .bottomLeading) {
                        Text(title).font(.headline).foregroundStyle(.white).padding(10)
                    }
                rowList(rows, grouped: false)
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(Color(white: 0.09))
        case let .sheet(title, rows):
            VStack(spacing: 10) {
                Text(title).font(.subheadline.weight(.bold)).foregroundStyle(.white).padding(.top, 8)
                rowList(rows, grouped: true)
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(Color(white: 0.11))
        case let .settings(rows):
            VStack(alignment: .leading, spacing: 10) {
                Text("Settings").font(.title3.weight(.bold)).foregroundStyle(.white).padding(.top, 8)
                rowList([.link("display", "Display"), .link("gamecontroller", "Playing")] + rows + [.link("internaldrive", "Data")],
                        grouped: true, offset: -2)
                Spacer(minLength: 0)
            }
            .padding(10)
            .background(Color(white: 0.11))
        case let .alert(title, text, button):
            ZStack {
                Color(white: 0.08)
                VStack(spacing: 8) {
                    Text(title).font(.subheadline.weight(.bold))
                    Text(text).font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    Divider()
                    Text(button).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.v)
                        .padding(.vertical, 4).frame(maxWidth: .infinity)
                        .background(reacted ? Color.white.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 8))
                        .rowFrame(0)
                }
                .foregroundStyle(.white)
                .padding(14)
                .background(Color(white: 0.2), in: RoundedRectangle(cornerRadius: 16))
                .padding(18)
            }
        case let .notification(app, text):
            ZStack(alignment: .top) {
                LinearGradient(colors: [Color(white: 0.2), Color(white: 0.05)], startPoint: .top, endPoint: .bottom)
                Text("9:41").font(.system(size: 40, weight: .semibold)).foregroundStyle(.white.opacity(0.9)).padding(.top, 50)
                HStack(spacing: 10) {
                    Image(systemName: "gamecontroller.fill").foregroundStyle(.white)
                        .frame(width: 30, height: 30).background(Theme.brand, in: RoundedRectangle(cornerRadius: 7))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.uppercased()).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                        Text(text.localized).font(.caption.weight(.semibold)).foregroundStyle(.white)
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .background(.white.opacity(reacted ? 0.28 : 0.16), in: RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 8)
                .padding(.top, 120)
                .rowFrame(0)
            }
        case let .game(lines):
            ZStack {
                LinearGradient(colors: [Color(red: 0.1, green: 0.12, blue: 0.3), .black], startPoint: .top, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line.localized)
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundStyle(line.hasPrefix("▶") ? Color.yellow : .white)
                    }
                }
                .padding(16)
                .opacity(reacted ? 1 : 0.85)
            }
        case let .pc(title, lines):
            VStack(spacing: 0) {
                HStack {
                    Text(title).font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                    Spacer()
                    Image(systemName: "xmark").font(.caption2).foregroundStyle(.white.opacity(0.5))
                }
                .padding(8)
                .background(Color(white: 0.16))
                VStack(spacing: 12) {
                    Image(systemName: "desktopcomputer").font(.system(size: 44)).foregroundStyle(.white.opacity(0.85))
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        // A room code (six capitals and digits) is drawn large.
                        if line.count == 6, line == line.uppercased(), !line.contains(" ") {
                            Text(line)
                                .font(.system(size: 30, weight: .heavy, design: .monospaced))
                                .tracking(3)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14).padding(.vertical, 6)
                                .background(Theme.u.opacity(reacted ? 0.9 : 0.5), in: RoundedRectangle(cornerRadius: 10))
                        } else {
                            Text(line.localized).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(white: 0.1))
            }
        }
    }

    private func rowList(_ rows: [MockRow], grouped: Bool, offset: Int = 0) -> some View {
        VStack(spacing: grouped ? 0 : 8) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                let number = index + offset
                rowView(row, index: number)
                    .rowFrame(number)
            }
        }
        .background {
            if grouped { RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.17)) }
        }
    }

    @ViewBuilder
    private func rowView(_ row: MockRow, index: Int) -> some View {
        let tapped = reacted && index == target
        switch row {
        case let .button(symbol, title, prominent):
            Label(title.localized, systemImage: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(prominent ? .white : Theme.v)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background {
                    if prominent { RoundedRectangle(cornerRadius: 10).fill(Theme.brand) }
                    else { RoundedRectangle(cornerRadius: 10).fill(.white.opacity(tapped ? 0.2 : 0.08)) }
                }
                .padding(.horizontal, 4).padding(.vertical, 3)
                .scaleEffect(tapped ? 0.97 : 1)
        case let .info(symbol, text):
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(Theme.v)
                Text(text.localized).font(.caption2).foregroundStyle(.white)
                Spacer(minLength: 0)
            }
            .padding(10)
        case let .header(text):
            Text(text.localized.uppercased())
                .font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10).padding(.top, 8).padding(.bottom, 2)
        case let .toggle(title, on):
            HStack {
                Text(title.localized).font(.caption).foregroundStyle(.white).lineLimit(2)
                Spacer(minLength: 6)
                let isOn = on || tapped
                Capsule().fill(isOn ? Color.green : Color(white: 0.35))
                    .frame(width: 34, height: 20)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle().fill(.white).padding(2)
                    }
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
        case let .value(title, value):
            HStack {
                Text(title.localized).font(.caption).foregroundStyle(.white)
                Spacer(minLength: 6)
                Text(value.localized).font(.caption).foregroundStyle(Theme.v).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8)).foregroundStyle(Theme.v)
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .background(tapped ? Color.white.opacity(0.1) : .clear)
        case let .field(placeholder, typed):
            HStack {
                // The typed text appears once the field is tapped (or was filled in already).
                let shown = target == index ? (reacted ? typed : "") : typed
                Text(shown.isEmpty ? placeholder.localized : shown)
                    .font(.caption)
                    .foregroundStyle(shown.isEmpty ? Color.secondary : Color.white)
                Spacer(minLength: 0)
                if target == index && reacted {
                    Rectangle().fill(Theme.v).frame(width: 1.5, height: 14)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
        case let .choice(title, picked):
            HStack {
                Text(title.localized).font(.caption).foregroundStyle(.white)
                Spacer(minLength: 6)
                if picked || tapped { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(Theme.v) }
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
        case let .person(name):
            HStack(spacing: 8) {
                Image(systemName: "person.crop.circle.fill").font(.title3).foregroundStyle(.white.opacity(0.7))
                Text(name).font(.caption).foregroundStyle(.white)
                Spacer(minLength: 6)
                Image(systemName: tapped ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(tapped ? Theme.v : .secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
        case let .link(symbol, title):
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.caption).foregroundStyle(.white)
                    .frame(width: 22, height: 22).background(Theme.v.opacity(0.8), in: RoundedRectangle(cornerRadius: 6))
                Text(title.localized).font(.caption).foregroundStyle(.white)
                Spacer(minLength: 6)
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(tapped ? Color.white.opacity(0.1) : .clear)
        }
    }
}

private struct RowFrames: PreferenceKey {
    static let defaultValue: [Int: CGRect] = [:]
    static func reduce(value: inout [Int: CGRect], nextValue: () -> [Int: CGRect]) {
        value.merge(nextValue()) { $1 }
    }
}

private extension View {
    func rowFrame(_ index: Int) -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(key: RowFrames.self, value: [index: proxy.frame(in: .named("mock"))])
            }
        }
    }
}

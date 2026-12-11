import SwiftUI

/// The connected controllers, one piece each in player order. One controller shows its name and charge; with more,
/// each piece shrinks (2: player number and charge, 3-4: number and a battery icon) so four fit where one did.
/// Tapping it lists the controllers and makes any of them Player 1 without unplugging the others.
struct ControllerSeatsBadge: View {
    /// Leaves the single controller's name out where the bar is tight.
    var narrow = false
    /// Draws each piece on its own faint capsule (the home bar); off inside cards that have their own background.
    var capsules = true
    @Environment(ControllerManager.self) private var pad

    static let playerColors: [Color] = [Color(red: 0.36, green: 0.62, blue: 1), Color(red: 1, green: 0.38, blue: 0.38),
                                        Color(red: 0.36, green: 0.84, blue: 0.5), Color(red: 1, green: 0.8, blue: 0.3)]

    var body: some View {
        // Charge changes slowly; a minute is often enough to keep it current without observing every controller.
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            let seats = pad.seats
            if !seats.isEmpty {
                Menu {
                    Section("Player 1 drives the menus") {
                        ForEach(seats) { seat in
                            Button { pad.makePlayerOne(seat.id) } label: {
                                Label(seat.player == 1 ? LocalizedStringKey("\(seat.name) · Player 1")
                                        : LocalizedStringKey("Make \(seat.name) Player 1"),
                                      systemImage: seat.player == 1 ? "checkmark" : "\(seat.player).circle")
                            }
                            .disabled(seat.player == 1)
                        }
                    }
                } label: {
                    pieces(seats)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Self.accessibilityText(seats))
                .accessibilityHint(seats.count > 1 ? "Choose which controller is Player 1" : "")
            }
        }
    }

    @ViewBuilder
    private func pieces(_ seats: [ControllerManager.Seat]) -> some View {
        if seats.count == 1, let seat = seats.first {
            HStack(spacing: 6) {
                Image(systemName: "gamecontroller.fill")
                if !narrow { Text(seat.name).lineLimit(1) }
                if let battery = seat.battery { Text("\(Int(battery * 100))%").font(Theme.mono(11)) }
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, capsules ? 10 : 0).frame(height: 30)
            .background(capsules ? Color.white.opacity(0.1) : Color.clear, in: Capsule())
        } else {
            HStack(spacing: seats.count > 2 ? 4 : 6) {
                ForEach(seats) { seat in piece(seat, small: seats.count > 2) }
            }
        }
    }

    private func piece(_ seat: ControllerManager.Seat, small: Bool) -> some View {
        let color = Self.playerColors[(seat.player - 1) % Self.playerColors.count]
        return HStack(spacing: 4) {
            Text("P\(seat.player)")
                .font(Theme.mono(small ? 10 : 11, weight: .bold))
                .foregroundStyle(.black)
                .padding(.horizontal, 4).frame(height: small ? 16 : 18)
                .background(color, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            if let battery = seat.battery {
                if small {
                    Image(systemName: Self.batterySymbol(battery, charging: seat.charging))
                        .font(.system(size: 11, weight: .semibold))
                } else {
                    Text("\(Int(battery * 100))%").font(Theme.mono(11))
                }
            } else if !small {
                Image(systemName: "gamecontroller.fill").font(.system(size: 11, weight: .semibold))
            }
        }
        .padding(.horizontal, small ? 5 : 7).frame(height: small ? 24 : 28)
        .background(Color.white.opacity(capsules ? 0.1 : 0.06), in: Capsule())
        .overlay { if seat.player == 1 { Capsule().strokeBorder(color.opacity(0.7), lineWidth: 1) } }
    }

    private static func batterySymbol(_ level: Float, charging: Bool) -> String {
        if charging { return "battery.100.bolt" }
        return switch level {
        case ..<0.15: "battery.0"
        case ..<0.4: "battery.25"
        case ..<0.65: "battery.50"
        case ..<0.9: "battery.75"
        default: "battery.100"
        }
    }

    private static func accessibilityText(_ seats: [ControllerManager.Seat]) -> String {
        seats.map { seat in
            let charge = seat.battery.map { ", \(Int($0 * 100))%" } ?? ""
            return String(format: "Player %d: %@".localized, seat.player, seat.name) + charge
        }
        .joined(separator: "; ")
    }
}

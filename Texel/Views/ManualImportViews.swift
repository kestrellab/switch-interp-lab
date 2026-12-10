import SwiftUI

/// The manuals in Add games' review list: each with the game it was matched to, or a button to pick one.
struct ManualReviewSection: View {
    let session: ImportSession

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Manuals", systemImage: "book.closed")
                .font(Theme.display(16, weight: .semibold))
                .foregroundStyle(.white)
            if session.manualsNeedingGame > 0 {
                Text("Pick the game for each manual Kestrel Lab couldn't match by name.")
                    .font(.footnote).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 330), spacing: 12)], spacing: 12) {
                ForEach(session.manuals) { manual in
                    StagedManualRow(manual: manual, session: session)
                }
            }
        }
    }
}

private struct StagedManualRow: View {
    let manual: StagedManual
    let session: ImportSession
    @Environment(LibraryStore.self) private var library
    @State private var picking = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "book.closed.fill")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 62, height: 78)
                .background(.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(manual.name)
                    .font(Theme.display(15, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1).truncationMode(.middle)
                Text(manual.sizeText).font(.caption).foregroundStyle(.white.opacity(0.6))
                gameButton
            }
            Spacer(minLength: 0)
            Button {
                session.setManualInclude(!manual.include, for: manual.id)
            } label: {
                Image(systemName: manual.isReady ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 26))
                    .foregroundStyle(manual.isReady ? Theme.v : .white.opacity(0.4))
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .disabled(manual.target == nil)
            .accessibilityLabel(manual.include ? "Included" : "Not included")
        }
        .padding(10)
        .glassCard(cornerRadius: 20)
        .opacity(manual.include ? 1 : 0.6)
        .sheet(isPresented: $picking) { Group {
            ManualGamePicker(manual: manual, session: session) { target in
                session.setManualTarget(target, for: manual.id)
            }
        }.texelEnvironment() }
    }

    private var gameButton: some View {
        let label = manual.target.flatMap { session.manualTargetLabel($0, library: library) }
        return Button { picking = true } label: {
            HStack(spacing: 4) {
                if let label {
                    Image(systemName: manual.matchedByName ? "checkmark.seal.fill" : "arrow.right.circle.fill")
                    Text(verbatim: label.title).lineLimit(1)
                } else {
                    Image(systemName: "questionmark.circle.fill")
                    Text("Pick the game")
                }
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold))
            }
            .font(Theme.mono(11, weight: .semibold))
            .foregroundStyle(label == nil ? Color.orange : Color.white)
            .padding(.horizontal, 8).frame(height: 24)
            .background(.white.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label.map { String(format: "Manual for %@".localized, $0.title) } ?? "Pick the game for this manual".localized)
    }
}

/// Which game a manual goes with: the likeliest first, then every game in the library and in this import, with search.
struct ManualGamePicker: View {
    let manual: StagedManual
    let session: ImportSession
    let choose: (StagedManual.Target) -> Void
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private struct Row: Identifiable {
        let target: StagedManual.Target
        let title: String
        let detail: String
        var id: StagedManual.Target { target }
    }

    private var allRows: [Row] {
        let incoming = session.staged.filter(\.takesManual).map { game in
            Row(target: .staged(game.id), title: game.title, detail: game.system.name + " · " + "being added".localized)
        }
        let owned = library.games.filter { !$0.isDemo }
            .sorted { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending }
            .map { game in Row(target: .library(game.id), title: game.displayTitle, detail: game.system.name) }
        return incoming + owned
    }

    private var suggestedRows: [Row] {
        guard query.isEmpty else { return [] }
        let rows = allRows
        return manual.suggestions.compactMap { target in rows.first { $0.target == target } }
    }

    private var listedRows: [Row] {
        let rows = allRows
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return rows }
        return rows.filter { $0.title.localizedCaseInsensitiveContains(trimmed) || $0.detail.localizedCaseInsensitiveContains(trimmed) }
    }

    var body: some View {
        NavigationStack {
            List {
                let suggested = suggestedRows
                if !suggested.isEmpty {
                    Section("Likely") {
                        ForEach(suggested) { row in rowButton(row, prefix: "s") }
                    }
                }
                Section {
                    ForEach(listedRows) { row in rowButton(row, prefix: "a") }
                } header: {
                    Text("All games")
                } footer: {
                    Text(verbatim: manual.name)
                }
            }
            .searchable(text: $query, prompt: Text("Search games"))
            .navigationTitle("Manual for which game?")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .padFocusScope("manual-game", initial: firstRowID, back: { dismiss() })
        }
        .tint(Theme.v)
    }

    private var firstRowID: String? {
        if let first = suggestedRows.first { return rowID(first, prefix: "s") }
        return listedRows.first.map { rowID($0, prefix: "a") }
    }

    private func rowID(_ row: Row, prefix: String) -> String {
        switch row.target {
        case .library(let id): return prefix + "-l-" + id.uuidString
        case .staged(let id): return prefix + "-s-" + id.uuidString
        }
    }

    private func rowButton(_ row: Row, prefix: String) -> some View {
        Button { pick(row.target) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: row.title).foregroundStyle(.primary)
                    Text(verbatim: row.detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if manual.target == row.target { Image(systemName: "checkmark").foregroundStyle(Theme.v) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padRow(rowID(row, prefix: prefix)) { pick(row.target) }
    }

    private func pick(_ target: StagedManual.Target) {
        choose(target)
        dismiss()
    }
}

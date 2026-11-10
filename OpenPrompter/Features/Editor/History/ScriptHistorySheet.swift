//
//  ScriptHistorySheet.swift
//  OpenPrompter
//
//  Browse a script's saved versions and take text back from them.
//
//  The list shows each snapshot newest first: date, label, word count, and
//  what changed since the snapshot before it. Opening a snapshot shows the
//  paragraph diff between that snapshot and the editor's current text,
//  grouped by section heading. From there the user can restore the whole
//  version, one section, or one paragraph.
//
//  Every restore calls `onRestore` with the complete new script text and
//  then dismisses the sheet. The sheet never writes to disk or to the
//  store; the editor decides what to do with the text (for example, save a
//  snapshot of the current text first, then stage the restored text).
//

import SwiftUI

struct ScriptHistorySheet: View {
    let scriptKey: String
    let currentText: String
    let store: ScriptHistoryStore
    let onRestore: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var rows: [Row] = []
    @State private var loaded = false

    init(
        scriptKey: String,
        currentText: String,
        store: ScriptHistoryStore = .shared,
        onRestore: @escaping (String) -> Void
    ) {
        self.scriptKey = scriptKey
        self.currentText = currentText
        self.store = store
        self.onRestore = onRestore
    }

    fileprivate struct Row: Identifiable, Hashable {
        let snapshot: ScriptSnapshot
        let summary: String
        var id: Int64 { snapshot.id }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Theme.bg.ignoresSafeArea()
                if loaded && rows.isEmpty {
                    emptyState
                } else {
                    list
                }
            }
            .navigationTitle("history")
            .inlineNavigationTitle()
            .navigationDestination(for: Row.self) { row in
                ScriptHistoryDiffView(
                    snapshot: row.snapshot,
                    snapshotParagraphs: store.paragraphs(of: row.snapshot.id),
                    snapshotText: store.text(of: row.snapshot.id) ?? "",
                    currentText: currentText,
                    restore: restore)
            }
            .toolbar {
                ToolbarItem(placement: .leadingBar) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(Theme.fg)
                }
            }
        }
        .task { load() }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.s8) {
                ForEach(rows) { row in
                    NavigationLink(value: row) {
                        SnapshotRow(row: row)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(Theme.s16)
        }
    }

    private var emptyState: some View {
        VStack(spacing: Theme.s8) {
            Text("NO HISTORY YET")
                .typeRole(.uiLabel)
                .foregroundStyle(Theme.muted)
            Text("a version is saved each time you save the script.")
                .font(.system(size: 13))
                .foregroundStyle(Theme.ghost)
                .multilineTextAlignment(.center)
        }
        .padding(Theme.s24)
    }

    private func load() {
        guard !loaded else { return }
        let snapshots = store.snapshots(scriptKey: scriptKey)
        var paragraphsByID: [Int64: [ScriptParagraph]] = [:]
        for snapshot in snapshots {
            paragraphsByID[snapshot.id] = store.paragraphs(of: snapshot.id)
        }
        rows = snapshots.enumerated().map { offset, snapshot in
            let summary: String
            if offset + 1 < snapshots.count {
                let previous = snapshots[offset + 1]
                let changes = ParagraphDiff.diff(
                    old: paragraphsByID[previous.id] ?? [],
                    new: paragraphsByID[snapshot.id] ?? [])
                summary = ParagraphDiff.summary(of: changes).description
            } else {
                summary = "first version"
            }
            return Row(snapshot: snapshot, summary: summary)
        }
        loaded = true
    }

    private func restore(_ text: String) {
        onRestore(text)
        dismiss()
    }
}

// MARK: - Snapshot row

private struct SnapshotRow: View {
    let row: ScriptHistorySheet.Row

    var body: some View {
        HStack(alignment: .top, spacing: Theme.s12) {
            VStack(alignment: .leading, spacing: Theme.s4) {
                Text(row.snapshot.created.formatted(date: .abbreviated, time: .shortened))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.fg)
                if let label = row.snapshot.label, !label.isEmpty {
                    Text(label)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.muted)
                }
                Text("\(row.snapshot.wordCount) WORDS · \(row.summary.uppercased())")
                    .typeRole(.uiLabelTiny)
                    .foregroundStyle(Theme.ghost)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.ghost)
                .padding(.top, 4)
        }
        .padding(Theme.s12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusMd))
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusMd).stroke(Theme.border, lineWidth: 1))
        .contentShape(Rectangle())
    }
}

// MARK: - Diff of one snapshot against the current text

private struct ScriptHistoryDiffView: View {
    let snapshot: ScriptSnapshot
    let currentText: String
    let snapshotText: String
    let restore: (String) -> Void

    private let currentParagraphs: [ScriptParagraph]
    private let changes: [ParagraphChange]
    private let sections: [ParagraphDiffSection]
    private let summary: ParagraphDiffSummary

    @State private var showUnchanged = false
    @State private var confirmWhole = false

    init(snapshot: ScriptSnapshot, snapshotParagraphs: [ScriptParagraph], snapshotText: String,
         currentText: String, restore: @escaping (String) -> Void) {
        self.snapshot = snapshot
        self.currentText = currentText
        self.snapshotText = snapshotText
        self.restore = restore
        let current = ParagraphSplitter.split(currentText)
        self.currentParagraphs = current
        let changes = ParagraphDiff.diff(old: snapshotParagraphs, new: current)
        self.changes = changes
        self.sections = ParagraphDiff.sections(of: changes)
        self.summary = ParagraphDiff.summary(of: changes)
    }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Theme.s16) {
                header
                ForEach(visibleSections) { section in
                    sectionView(section)
                }
            }
            .padding(Theme.s16)
        }
        .background(Theme.bg.ignoresSafeArea())
        .navigationTitle(snapshot.created.formatted(date: .abbreviated, time: .shortened))
        .inlineNavigationTitle()
        .confirmationDialog("Restore this whole version?", isPresented: $confirmWhole, titleVisibility: .visible) {
            Button("Restore whole version") { restore(snapshotText) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The editor text is replaced with this version.")
        }
    }

    private var visibleSections: [ParagraphDiffSection] {
        showUnchanged ? sections : sections.filter(\.hasChanges)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Theme.s12) {
            Text("THIS VERSION → NOW: \(summary.description.uppercased())")
                .typeRole(.uiLabel)
                .foregroundStyle(Theme.muted)
            if let label = snapshot.label, !label.isEmpty {
                Text(label)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
            }
            HStack(spacing: Theme.s8) {
                Button {
                    confirmWhole = true
                } label: {
                    Text("Restore whole version")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, Theme.s16)
                        .frame(minHeight: Theme.hitMin)
                        .background(Theme.green, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(!summary.hasChanges)
                .opacity(summary.hasChanges ? 1 : 0.4)

                Toggle(isOn: $showUnchanged) {
                    Text("UNCHANGED")
                        .typeRole(.uiLabelTiny)
                        .foregroundStyle(Theme.ghost)
                }
                .toggleStyle(.button)
                .tint(Theme.muted)
            }
            if !summary.hasChanges {
                Text("this version matches the current text.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.ghost)
            }
        }
    }

    @ViewBuilder
    private func sectionView(_ section: ParagraphDiffSection) -> some View {
        VStack(alignment: .leading, spacing: Theme.s8) {
            HStack {
                Text((section.title?.isEmpty == false ? section.title! : "untitled").uppercased())
                    .typeRole(.uiLabel)
                    .foregroundStyle(Theme.fg)
                    .lineLimit(1)
                Spacer()
                if section.restorableIndices.count > 1 {
                    smallButton("Restore section") {
                        restore(ParagraphRestore.apply(section: section, of: changes, currentText: currentText))
                    }
                }
            }
            ForEach(Array(zip(section.changeIndices, section.changes)), id: \.0) { index, change in
                if showUnchanged || change.isChange {
                    changeView(change, index: index)
                }
            }
        }
    }

    @ViewBuilder
    private func changeView(_ change: ParagraphChange, index: Int) -> some View {
        VStack(alignment: .leading, spacing: Theme.s8) {
            HStack {
                Text(tag(for: change))
                    .typeRole(.uiLabelTiny)
                    .foregroundStyle(color(for: change))
                Spacer()
                if change.isRestorable {
                    smallButton("Restore this") {
                        restore(ParagraphRestore.apply(selected: [index], of: changes, current: currentParagraphs))
                    }
                }
            }
            switch change {
            case .unchanged(let p):
                paragraphText(p.text, color: Theme.ghost)
            case .added(let p):
                paragraphText(p.text, color: Theme.fg)
            case .removed(let p):
                paragraphText(p.text, color: Theme.muted, strike: true)
            case .edited(let old, let new):
                Text("THEN").typeRole(.uiLabelTiny).foregroundStyle(Theme.ghost)
                paragraphText(old.text, color: Theme.muted)
                Text("NOW").typeRole(.uiLabelTiny).foregroundStyle(Theme.ghost)
                paragraphText(new.text, color: Theme.fg)
            }
        }
        .padding(Theme.s12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.radiusMd))
        .overlay(alignment: .leading) {
            Rectangle().fill(color(for: change)).frame(width: 3)
                .clipShape(RoundedRectangle(cornerRadius: 1.5))
        }
        .overlay(RoundedRectangle(cornerRadius: Theme.radiusMd).stroke(Theme.border, lineWidth: 1))
    }

    private func paragraphText(_ text: String, color: Color, strike: Bool = false) -> some View {
        Text(text)
            .font(.system(size: 14, design: .monospaced))
            .foregroundStyle(color)
            .strikethrough(strike, color: Theme.ghost)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func smallButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title.uppercased())
                .typeRole(.uiLabelTiny)
                .foregroundStyle(Theme.green)
                .padding(.horizontal, Theme.s8)
                .frame(minHeight: 28)
                .overlay(Capsule().stroke(Theme.green.opacity(0.5), lineWidth: 1))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func tag(for change: ParagraphChange) -> String {
        switch change {
        case .unchanged: return "UNCHANGED"
        case .added: return "ADDED SINCE"
        case .removed: return "REMOVED SINCE"
        case .edited: return "EDITED SINCE"
        }
    }

    private func color(for change: ParagraphChange) -> Color {
        switch change {
        case .unchanged: return Theme.border
        case .added: return Theme.green
        case .removed: return Theme.red
        case .edited: return Theme.amber
        }
    }
}

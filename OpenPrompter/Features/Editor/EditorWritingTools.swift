//
//  EditorWritingTools.swift
//  OpenPrompter
//
//  The writing tools around the script editor: the bar above the keyboard
//  (outline, preview, templates, stage-direction snippets, read time), the
//  drag-to-reorder section outline, and the live prompter preview.
//

import SwiftUI

// MARK: - Tools bar

struct EditorToolsBar: View {
    let text: String
    @Binding var showPreview: Bool
    let onOutline: () -> Void
    let onTemplate: (ScriptTemplate) -> Void
    let onSnippet: (EditorSnippet) -> Void

    var body: some View {
        let outline = ScriptOutline(source: text)
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    toolButton("Outline", systemImage: "list.bullet.indent", action: onOutline)
                    toolButton(
                        showPreview ? "Hide preview" : "Preview",
                        systemImage: showPreview ? "eye.slash" : "eye",
                        tint: showPreview ? Theme.green : Theme.fg
                    ) { showPreview.toggle() }
                    Menu {
                        ForEach(ScriptTemplate.all) { template in
                            Button {
                                onTemplate(template)
                            } label: {
                                Text(template.name)
                                Text(template.summary)
                            }
                        }
                    } label: {
                        toolLabel("Templates", systemImage: "doc.on.doc", tint: Theme.fg)
                    }
                    .menuIndicator(.hidden)

                    Rectangle().fill(Theme.border).frame(width: 1, height: 20).padding(.horizontal, 4)

                    ForEach(EditorSnippet.all) { snippet in
                        toolButton(snippet.label, systemImage: snippet.systemImage, tint: Theme.amber) {
                            onSnippet(snippet)
                        }
                    }
                }
                .padding(.horizontal, 8)
            }
            Text(statsLine(outline))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .fixedSize()
                .padding(.trailing, 12)
                .accessibilityLabel(statsAccessibility(outline))
        }
        .frame(height: 44)
        .background(Theme.surface)
        .overlay(alignment: .top) { Rectangle().fill(Theme.border).frame(height: 1) }
    }

    private func statsLine(_ outline: ScriptOutline) -> String {
        let words = outline.totalWordCount
        let seconds = Int((Double(words) / ScriptOutline.defaultWordsPerMinute * 60).rounded())
        return "\(words) w · \(ScriptOutline.formatDuration(seconds: seconds))"
    }

    private func statsAccessibility(_ outline: ScriptOutline) -> String {
        let words = outline.totalWordCount
        let seconds = Int((Double(words) / ScriptOutline.defaultWordsPerMinute * 60).rounded())
        return "\(words) words, about \(seconds / 60) minutes \(seconds % 60) seconds to read"
    }

    private func toolButton(
        _ title: String,
        systemImage: String,
        tint: Color = Theme.fg,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            toolLabel(title, systemImage: systemImage, tint: tint)
        }
        .buttonStyle(.plain)
        .help(title)
    }

    private func toolLabel(_ title: String, systemImage: String, tint: Color) -> some View {
        Image(systemName: systemImage)
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 38, height: 34)
            .contentShape(Rectangle())
            .accessibilityLabel(title)
    }
}

// MARK: - Outline

/// Sections of the script as a table of contents. Drag to reorder whole
/// sections; tap one to put the cursor at its heading.
struct ScriptOutlineSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var text: String
    let onJump: (Int) -> Void

    var body: some View {
        let outline = ScriptOutline(source: text)
        NavigationStack {
            Group {
                if outline.sections.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "list.bullet.indent")
                            .font(.system(size: 32))
                            .foregroundStyle(Theme.muted)
                        Text("No sections yet")
                            .font(.system(size: 16, weight: .bold))
                        Text("Start a line with ## to make a section.\nSections show up here and can be reordered.")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.muted)
                            .multilineTextAlignment(.center)
                    }
                    .foregroundStyle(Theme.fg)
                    .padding(24)
                } else {
                    List {
                        Section {
                            ForEach(outline.sections) { section in
                                Button {
                                    onJump(section.offset)
                                    dismiss()
                                } label: {
                                    row(section)
                                }
                                .buttonStyle(.plain)
                            }
                            .onMove { from, to in
                                text = outline.moving(fromOffsets: from, toOffset: to)
                            }
                        } footer: {
                            Text(footer(outline))
                                .font(.system(size: 11, design: .monospaced))
                        }
                    }
                    #if os(iOS)
                    .environment(\.editMode, .constant(.active))
                    #endif
                }
            }
            .navigationTitle("Outline")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 420)
        #endif
    }

    private func row(_ section: ScriptOutline.Section) -> some View {
        HStack(spacing: 8) {
            Text(section.title)
                .font(.system(size: section.level <= 1 ? 16 : 15, weight: section.level <= 2 ? .semibold : .regular))
                .foregroundStyle(Theme.fg)
                .lineLimit(2)
                .padding(.leading, CGFloat(max(0, section.level - 1)) * 14)
            Spacer(minLength: 8)
            Text("\(section.wordCount) w · \(ScriptOutline.formatDuration(seconds: section.readSeconds(wordsPerMinute: ScriptOutline.defaultWordsPerMinute)))")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(Theme.muted)
        }
        .contentShape(Rectangle())
    }

    private func footer(_ outline: ScriptOutline) -> String {
        let seconds = Int((Double(outline.totalWordCount) / ScriptOutline.defaultWordsPerMinute * 60).rounded())
        return "Drag to reorder. Read times assume \(Int(ScriptOutline.defaultWordsPerMinute)) words a minute. Total \(ScriptOutline.formatDuration(seconds: seconds))."
    }
}

// MARK: - Live preview

/// The script as the prompter will show it, with the current display
/// settings, scrolled to the section the cursor is in. Line breaks here
/// match the prompter's, which is what sets the reader's cadence.
struct EditorPreviewPane: View {
    let text: String
    let cursorOffset: Int

    @AppStorage(PrefKey.headingStyle.rawValue) private var headingStyleRaw = "title"
    @AppStorage(PrefKey.textAlignment.rawValue) private var textAlignmentRaw = "center"
    @State private var parsed: ParsedScript?

    /// Smaller than the prompter's reading size so a useful amount fits
    /// beside the editor; line shapes scale with it.
    private let fontSize: CGFloat = 26

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: fontSize * 0.6) {
                    if let parsed {
                        ForEach(Array(parsed.blocks.enumerated()), id: \.offset) { index, block in
                            EditorPreviewBlock(
                                block: block,
                                fontSize: fontSize,
                                headingStyleRaw: headingStyleRaw,
                                textAlignmentRaw: textAlignmentRaw
                            )
                            .id(index)
                        }
                    }
                }
                .padding(20)
            }
            .background(Color.black)
            .task(id: text) {
                // Debounce: parse once typing pauses.
                try? await Task.sleep(nanoseconds: 150_000_000)
                guard !Task.isCancelled else { return }
                let source = text
                let rules: StrippingRules = .resolved(
                    aggressive: Prefs.aggressiveStripping,
                    stageDirections: Prefs.stageDirectionStyle
                )
                parsed = await Task.detached(priority: .userInitiated) {
                    MarkdownCleaner.clean(text: source, rules: rules)
                }.value
            }
            .onChange(of: currentHeadingBlock) { _, index in
                guard let index else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    proxy.scrollTo(index, anchor: .top)
                }
            }
        }
    }

    /// The prompter block for the heading of the section the cursor is in:
    /// the n-th heading in the source is the n-th heading block.
    private var currentHeadingBlock: Int? {
        let outline = ScriptOutline(source: text)
        guard let section = outline.section(containing: cursorOffset), let parsed else { return nil }
        var seen = -1
        for (index, block) in parsed.blocks.enumerated() {
            if case .heading = block {
                seen += 1
                if seen == section.id { return index }
            }
        }
        return nil
    }
}

/// Stand-in until the prompter's own block view is shared; same shapes,
/// system font.
private struct EditorPreviewBlock: View {
    let block: ScriptBlock
    let fontSize: CGFloat
    let headingStyleRaw: String
    let textAlignmentRaw: String

    private var alignment: TextAlignment { textAlignmentRaw == "leading" ? .leading : .center }
    private var frame: Alignment { textAlignmentRaw == "leading" ? .leading : .center }

    var body: some View {
        switch block {
        case .heading(_, let text):
            Text(text)
                .font(.system(size: headingStyleRaw == "label" ? max(fontSize * 0.42, 12) : fontSize * 1.25,
                              weight: .heavy, design: .monospaced))
                .foregroundStyle(headingStyleRaw == "label" ? Theme.green : Theme.fg)
                .multilineTextAlignment(alignment)
                .frame(maxWidth: .infinity, alignment: frame)
        case .cue(let text):
            Text(verbatim: text)
                .font(.system(size: max(fontSize * 0.6, 12)).italic())
                .foregroundStyle(Theme.amber)
                .frame(maxWidth: .infinity, alignment: frame)
        case .paragraph(let styled), .bullet(let styled), .numbered(_, let styled):
            styled.runs.reduce(Text(verbatim: "")) { result, run in
                let font = Font.system(size: run.cue ? fontSize * 0.8 : fontSize, weight: run.bold ? .bold : .regular)
                return result + Text(verbatim: run.text)
                    .font((run.italic || run.cue) ? font.italic() : font)
                    .foregroundStyle(run.cue ? Theme.amber : Theme.fg)
            }
            .multilineTextAlignment(alignment)
            .frame(maxWidth: .infinity, alignment: frame)
        }
    }
}

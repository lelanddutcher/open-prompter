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
    let onHistory: () -> Void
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
                    toolButton("History", systemImage: "clock.arrow.circlepath", action: onHistory)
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
            // The buttons scroll under a hard edge, so the stats never sit
            // on top of a half-visible button on a narrow phone.
            .clipped()
            Rectangle().fill(Theme.border).frame(width: 1, height: 20)
            Text(statsLine(outline))
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 10)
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

/// The prompter's text column at the moment the editor opened.
struct PrompterPreviewLayout: Equatable {
    var columnWidth: CGFloat
    var fontSize: CGFloat

    static let typical = PrompterPreviewLayout(columnWidth: 560, fontSize: 48)
}

/// The script as the prompter will show it, with the current display
/// settings, scrolled to the section the cursor is in.
///
/// Every size in `PrompterBlockView` is proportional to the font size, so
/// rendering at `fontSize × k` in a column `columnWidth × k` wide breaks
/// lines in the same places as the prompter. That is what sets the
/// reader's cadence, so it is the point of the preview.
struct EditorPreviewPane: View {
    let text: String
    let cursorOffset: Int
    let layout: PrompterPreviewLayout

    @AppStorage(PrefKey.headingStyle.rawValue) private var headingStyleRaw = "title"
    @AppStorage(PrefKey.textAlignment.rawValue) private var textAlignmentRaw = "center"
    @AppStorage(PrefKey.prompterFont.rawValue) private var prompterFontRaw = PrompterFont.default.rawValue
    @State private var parsed: ParsedScript?

    var body: some View {
        GeometryReader { geo in
            let available = max(1, geo.size.width - 32)
            let scale = min(1, available / max(1, layout.columnWidth))
            let fontSize = layout.fontSize * scale
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .center, spacing: fontSize * 0.45) {
                        if let parsed {
                            ForEach(Array(parsed.blocks.enumerated()), id: \.offset) { index, block in
                                PrompterBlockView(
                                    block: block,
                                    fontSize: fontSize,
                                    headingStyle: PrompterBlockView.HeadingStyle(prefValue: headingStyleRaw),
                                    textAlignment: PrompterBlockView.textAlignment(prefValue: textAlignmentRaw),
                                    prompterFont: PrompterFont(rawValue: prompterFontRaw) ?? .default,
                                    availableWidth: layout.columnWidth * scale
                                )
                                .id(index)
                            }
                        }
                    }
                    .frame(width: layout.columnWidth * scale)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                }
                .onChange(of: currentHeadingBlock) { _, index in
                    guard let index else { return }
                    withAnimation(.easeInOut(duration: 0.2)) {
                        proxy.scrollTo(index, anchor: .top)
                    }
                }
            }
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


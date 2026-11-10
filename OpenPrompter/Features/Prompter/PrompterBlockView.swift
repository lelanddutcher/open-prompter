//
//  PrompterBlockView.swift
//  OpenPrompter
//
//  One rendered script block: a heading, paragraph, cue line, or list row.
//  Extracted from `TeleprompterView` so other surfaces (the editor preview,
//  snapshot tests) render a script exactly as the prompter does. It holds no
//  view-model state; everything it reads is passed in.
//

import SwiftUI

struct PrompterBlockView: View {
    /// The Reading-settings heading look. Raw values match the
    /// `PrefKey.headingStyle` strings ("title" / "label").
    enum HeadingStyle: String, CaseIterable, Sendable {
        /// Large heavy monospace heading.
        case title
        /// Small green monospace section slug.
        case label

        /// Resolve the stored pref string. Unknown values fall back to
        /// `.title`, matching the prompter's historical behavior (anything
        /// other than "label" rendered as a title).
        init(prefValue: String) {
            self = prefValue == "label" ? .label : .title
        }
    }

    let block: ScriptBlock
    let fontSize: CGFloat
    let headingStyle: HeadingStyle
    let textAlignment: TextAlignment
    var prompterFont: PrompterFont = .default

    init(
        block: ScriptBlock,
        fontSize: CGFloat,
        headingStyle: HeadingStyle,
        textAlignment: TextAlignment,
        prompterFont: PrompterFont = .default
    ) {
        self.block = block
        self.fontSize = fontSize
        self.headingStyle = headingStyle
        self.textAlignment = textAlignment
        self.prompterFont = prompterFont
    }

    /// Resolve the stored `PrefKey.textAlignment` string ("center" /
    /// "leading"). Unknown values fall back to `.center`.
    static func textAlignment(prefValue: String) -> TextAlignment {
        prefValue == "leading" ? .leading : .center
    }

    var body: some View {
        switch block {
        case .heading(let level, let text):
            if headingStyle == .label {
                // Script-slug look: a small green monospace label that
                // marks the section without competing with the lines.
                Text(text)
                    .font(.system(size: max(fontSize * 0.42, 14), weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.green)
                    .multilineTextAlignment(textAlignment)
                    .frame(maxWidth: .infinity, alignment: frameAlignment)
                    .padding(.top, fontSize * 0.3)
            } else {
                // Headings stay in the brand monospace so they still feel
                // like script section markers, regardless of which body font
                // the user has picked.
                Text(text)
                    .font(.system(size: headingSize(level: level), weight: .heavy, design: .monospaced))
                    .tracking(-fontSize * 0.02)
                    .foregroundStyle(Theme.fg)
                    .multilineTextAlignment(textAlignment)
                    .lineSpacing(fontSize * 0.2)
                    .frame(maxWidth: .infinity, alignment: frameAlignment)
            }

        case .paragraph(let styled):
            styledBodyText(styled)
                .tracking(bodyTracking)
                .foregroundStyle(Theme.fg)
                .multilineTextAlignment(textAlignment)
                .lineSpacing(fontSize * 0.45)
                .frame(maxWidth: .infinity, alignment: frameAlignment)

        case .cue(let text):
            cueRow(text)

        case .bullet(let styled):
            listRow(marker: "▸", text: styled)

        case .numbered(let index, let styled):
            listRow(marker: "\(index).", text: styled)
        }
    }

    /// A stage-direction line: amber italic behind an amber rule, smaller
    /// than the spoken lines so the eye reads it as an instruction, not a
    /// line to say.
    private func cueRow(_ text: String) -> some View {
        HStack(alignment: .center, spacing: fontSize * 0.25) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(Theme.amber.opacity(0.85))
                .frame(width: 3)
            Text(verbatim: text)
                .font(prompterFont.swiftUIFont(size: cueFontSize, weight: .regular, italic: true))
                .foregroundStyle(Theme.amber)
                .multilineTextAlignment(.leading)
                .lineSpacing(fontSize * 0.2)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, fontSize * 0.1)
        .frame(maxWidth: .infinity, alignment: frameAlignment)
    }

    private var cueFontSize: CGFloat { max(fontSize * 0.6, 14) }

    private var frameAlignment: Alignment {
        textAlignment == .leading ? .leading : .center
    }

    @ViewBuilder
    private func listRow(marker: String, text: StyledText) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: fontSize * 0.35) {
            // Bullet markers stay monospace so numbers / arrows line up
            // regardless of the body font. It's a structural element,
            // not part of the reading line.
            Text(marker)
                .font(.system(size: fontSize, weight: .bold, design: .monospaced))
                .foregroundStyle(Theme.green)
            styledBodyText(text)
                .tracking(bodyTracking)
                .foregroundStyle(Theme.fg)
                .multilineTextAlignment(.leading)
                .lineSpacing(fontSize * 0.4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, fontSize * 0.25)
    }

    /// Compose a `Text` from a block's styled runs, applying the body font at
    /// the per-run weight / slant so `**bold**` and `*italic*` render with the
    /// markers gone but the emphasis intact (GitHub #3). Inline-code runs use
    /// the body font too — current behavior — so only weight and slant vary.
    /// A single unstyled run renders identically to the pre-#3 `Text(plain)`.
    private func styledBodyText(_ styled: StyledText) -> Text {
        guard !styled.runs.isEmpty else { return Text(verbatim: styled.plain) }
        var result = Text(verbatim: "")
        for run in styled.runs {
            if run.cue {
                // Inline stage direction, e.g. "(beat)": amber italic, a
                // step smaller, so it reads as an instruction mid-line.
                let font = prompterFont.swiftUIFont(size: fontSize * 0.8, weight: .regular, italic: true)
                result = result + Text(verbatim: run.text).font(font).foregroundStyle(Theme.amber)
                continue
            }
            let font = prompterFont.swiftUIFont(
                size: fontSize,
                weight: run.bold ? .bold : .regular,
                italic: run.italic
            )
            result = result + Text(verbatim: run.text).font(font)
        }
        return result
    }

    /// Negative tracking works for monospace (tightens the loose default
    /// spacing). Proportional body fonts already sit at their designed
    /// spacing, so zero out tracking for anything other than Brand Mono.
    private var bodyTracking: CGFloat {
        switch prompterFont {
        case .brandMono: return -fontSize * 0.01
        default:         return 0
        }
    }

    private func headingSize(level: Int) -> CGFloat {
        let multiplier: CGFloat
        switch level {
        case 1: multiplier = 1.45
        case 2: multiplier = 1.25
        default: multiplier = 1.1
        }
        return min(fontSize * multiplier, 180)
    }
}

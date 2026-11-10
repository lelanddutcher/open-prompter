//
//  ScriptTemplates.swift
//  OpenPrompter
//
//  Starting shapes for a new script, and the snippets the editor's
//  formatting bar inserts. Templates are plain Markdown using the same
//  conventions the prompter renders: headings become sections, and
//  brackets, parentheses and `> [!cue]` callouts become stage directions.
//

import Foundation

struct ScriptTemplate: Identifiable, Equatable {
    let id: String
    let name: String
    let summary: String
    /// Body with `{{title}}` where the script's title goes.
    let body: String

    func render(title: String) -> String {
        body.replacingOccurrences(of: "{{title}}", with: title)
    }

    static let all: [ScriptTemplate] = [blank, hookBodyCTA, youtube, short, productDemo, update]

    static let blank = ScriptTemplate(
        id: "blank",
        name: "Blank",
        summary: "A title and a first line.",
        body: """
        # {{title}}

        Your first line goes here.

        """
    )

    static let hookBodyCTA = ScriptTemplate(
        id: "hook-body-cta",
        name: "Hook · Body · Call to action",
        summary: "The classic three-part talking-head shape.",
        body: """
        # {{title}}

        ## Hook

        One sentence that makes them stay. A question, a number, or a surprise.

        (beat)

        ## Body

        The point, in three short beats.

        First, ...

        Second, ...

        Third, ...

        ## Call to action

        [look at camera]

        Tell them exactly one thing to do next.

        """
    )

    static let youtube = ScriptTemplate(
        id: "youtube",
        name: "YouTube video",
        summary: "Cold open, intro, chapters, outro.",
        body: """
        # {{title}}

        ## Cold open

        Start in the middle of the most interesting moment.

        > [!cue] B-roll of the result

        ## Intro

        Who you are and what they get by the end of this video.

        ## Chapter 1

        ...

        ## Chapter 2

        ...

        ## Outro

        [look at camera]

        Recap in one line. Point them at the next video.

        """
    )

    static let short = ScriptTemplate(
        id: "short",
        name: "Short (under 60 s)",
        summary: "Vertical video: hook in 3 seconds, one idea, loop back.",
        body: """
        # {{title}}

        ## Hook

        Say the payoff first.

        ## The one idea

        Keep it to about 100 words. Short sentences.

        (beat)

        ## Loop

        End on a line that leads back into the first one.

        """
    )

    static let productDemo = ScriptTemplate(
        id: "product-demo",
        name: "Product demo",
        summary: "Problem, show it working, how to get it.",
        body: """
        # {{title}}

        ## The problem

        What is annoying today, in the viewer's words.

        ## Show it

        > [!cue] screen recording

        Walk through it in the order a new user would.

        ## Why it's different

        One thing nobody else does.

        ## Get it

        [look at camera]

        Where to get it, and what it costs.

        """
    )

    static let update = ScriptTemplate(
        id: "update",
        name: "Weekly update",
        summary: "Shipped, learned, next.",
        body: """
        # {{title}}

        ## Shipped

        - ...

        ## Learned

        ...

        ## Next

        ...

        """
    )
}

/// One-tap inserts for the editor's formatting bar.
struct EditorSnippet: Identifiable, Equatable {
    let id: String
    let label: String
    let systemImage: String
    let text: String
    /// Insert on its own line, with blank lines around it.
    let ownLine: Bool

    static let all: [EditorSnippet] = [
        EditorSnippet(id: "section", label: "Section", systemImage: "number", text: "## ", ownLine: true),
        EditorSnippet(id: "beat", label: "Beat", systemImage: "pause", text: "(beat)", ownLine: false),
        EditorSnippet(id: "look", label: "Look at camera", systemImage: "eye", text: "[look at camera]", ownLine: false),
        EditorSnippet(id: "cue", label: "Cue callout", systemImage: "text.bubble", text: "> [!cue] ", ownLine: true),
        EditorSnippet(id: "broll", label: "B-roll", systemImage: "film", text: "[B-roll: ]", ownLine: false),
    ]

    /// The text to insert at `offset` in `source`, padded with newlines
    /// when the snippet must sit on its own line.
    func insertion(in source: String, at offset: Int) -> String {
        guard ownLine else { return text }
        let ns = source as NSString
        let bounded = max(0, min(offset, ns.length))
        let before = ns.substring(to: bounded)
        var prefix = ""
        if !before.isEmpty && !before.hasSuffix("\n\n") {
            prefix = before.hasSuffix("\n") ? "\n" : "\n\n"
        }
        return prefix + text
    }
}

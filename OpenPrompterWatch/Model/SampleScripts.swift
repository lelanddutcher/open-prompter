//
//  SampleScripts.swift
//  OpenPrompterWatch
//
//  Placeholder scripts for the mock watch app. Not shipped content.
//

import Foundation

enum SampleScripts {
    static let all: [WatchScript] = [
        WatchScript(id: "launch-video", title: "Launch video", folder: "YouTube", sections: [
            WatchScriptSection(id: 0, heading: "Cold open", lines: [
                "Most teleprompters fight you.",
                "You paste text, fiddle with fonts, and lose your place.",
                "This one reads plain markdown.",
            ]),
            WatchScriptSection(id: 1, heading: "The problem", lines: [
                "Scripts live in notes apps and folders.",
                "Copying them into a prompter breaks the formatting.",
                "And the moment you stumble, you scroll by hand.",
            ]),
            WatchScriptSection(id: 2, heading: "The fix", lines: [
                "Point it at a folder of markdown files.",
                "Headings become sections you can jump between.",
                "Your voice keeps the scroll in step.",
            ]),
            WatchScriptSection(id: 3, heading: "Call to action", lines: [
                "It is free and open source.",
                "The link is in the description.",
                "Thanks for watching.",
            ]),
        ]),
        WatchScript(id: "weekly-update", title: "Weekly update", folder: "Team", sections: [
            WatchScriptSection(id: 0, heading: "Wins", lines: [
                "Three things shipped this week.",
                "The export bug is fixed for everyone.",
                "Support tickets are down by a third.",
            ]),
            WatchScriptSection(id: 1, heading: "Blockers", lines: [
                "We are still waiting on the design review.",
                "The test device is back from repair on Friday.",
            ]),
            WatchScriptSection(id: 2, heading: "Next week", lines: [
                "Finish the onboarding flow.",
                "Record the tutorial series.",
            ]),
        ]),
        WatchScript(id: "short-hook", title: "60-second Short", folder: "Shorts", sections: [
            WatchScriptSection(id: 0, heading: "Hook", lines: [
                "You are reading this wrong.",
                "Here is the trick pros use on camera.",
            ]),
            WatchScriptSection(id: 1, heading: "Body", lines: [
                "Look at the lens, not the screen.",
                "Put the words right under the lens.",
                "Keep each line short.",
            ]),
            WatchScriptSection(id: 2, heading: "Outro", lines: [
                "Follow for part two.",
            ]),
        ]),
        WatchScript(id: "wedding-toast", title: "Wedding toast", folder: "Personal", sections: [
            WatchScriptSection(id: 0, heading: "Opening", lines: [
                "Good evening, everyone.",
                "For those who do not know me, I am the best man.",
            ]),
            WatchScriptSection(id: 1, heading: "The story", lines: [
                "We met on the first day of college.",
                "He had a map of campus and was holding it upside down.",
                "He has been leading me the wrong way ever since.",
            ]),
            WatchScriptSection(id: 2, heading: "The toast", lines: [
                "Please raise your glasses.",
                "To the happy couple.",
            ]),
        ]),
        WatchScript(id: "product-demo", title: "Product demo", folder: "YouTube", sections: [
            WatchScriptSection(id: 0, heading: "Intro", lines: [
                "Today I will show you the three features I use most.",
            ]),
            WatchScriptSection(id: 1, heading: "Feature one", lines: [
                "First, mirror mode for a beam-splitter rig.",
                "One tap and the text flips.",
            ]),
            WatchScriptSection(id: 2, heading: "Feature two", lines: [
                "Second, the camera tile.",
                "You can see your framing while you read.",
            ]),
            WatchScriptSection(id: 3, heading: "Feature three", lines: [
                "Third, markers.",
                "Drop one when a take is good.",
                "It shows up in your editor.",
            ]),
            WatchScriptSection(id: 4, heading: "Wrap", lines: [
                "That is it for today.",
            ]),
        ]),
        WatchScript(id: "keynote-talk", title: "Conference talk", folder: "Talks", sections: [
            WatchScriptSection(id: 0, heading: "Welcome", lines: [
                "Thank you for having me.",
                "I want to talk about reading on camera.",
            ]),
            WatchScriptSection(id: 1, heading: "Why it is hard", lines: [
                "Your eyes give you away.",
                "The audience can see you searching for the next word.",
            ]),
            WatchScriptSection(id: 2, heading: "What helps", lines: [
                "Short lines.",
                "Big type.",
                "A pace that follows you, not the other way round.",
            ]),
            WatchScriptSection(id: 3, heading: "Questions", lines: [
                "I will take a few questions now.",
            ]),
        ]),
    ]
}

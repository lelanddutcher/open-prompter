# contributing

prs are welcome. keep them small and focused.

## setup

1. clone the repo
2. install xcodegen: `brew install xcodegen`
3. generate the xcode project: `xcodegen generate`
4. open `OpenPrompter.xcodeproj` in xcode 16+
5. set your team in signing, run on a device or simulator

## where to start

issues tagged `good-first-issue` are scoped to land in an afternoon. pick one, comment on it so we don't both do the same thing, open a draft pr early if you want feedback.

## style

- tests required for parsing and autoscroll changes
- one feature per pr; refactors get their own pr
- ui changes need a screenshot or short recording in the pr body
- match existing file-organization: App / Features / Parsing / Persistence / Sync / UI

## tests

one scheme, three kinds of test. run them all on the `iPhone 17e` simulator:

```bash
xcodegen generate
xcodebuild build-for-testing -project OpenPrompter.xcodeproj -scheme OpenPrompter \
  -destination 'platform=iOS Simulator,name=iPhone 17e'
xcodebuild test-without-building -project OpenPrompter.xcodeproj -scheme OpenPrompter \
  -destination 'platform=iOS Simulator,name=iPhone 17e'
```

- **unit tests** (`OpenPrompterTests/`): parsing, auto-scroll, orientation, camera format choice, prefs.
- **snapshot tests** (`OpenPrompterTests/Snapshot/`): render the script text through `PrompterBlockView` and compare with the PNGs in `__Snapshots__/`. small antialiasing drift is tolerated. a real visual change fails.
- **ui smoke tests** (`OpenPrompterUITests/`): launch, open the demo script, play and pause, back to the library, open and close settings.

when you change how the script looks on purpose, re-record the snapshots:

1. run the tests with `TEST_RUNNER_SNAPSHOT_RECORD=1` in the environment (or `SNAPSHOT_RECORD=1` in the scheme's test action). each snapshot test fails with "recorded".
2. look at every changed png in the diff. they are the new truth.
3. run again without the variable. it must pass.

a missing reference is recorded the same way, so a new snapshot test fails once and then passes.

`build-for-testing` + `test-without-building` instead of `test`: the combined command sometimes hangs before the test runner connects. if the simulator says "busy" or "failed to launch", run `xcrun simctl shutdown all` and try again before you suspect the code.

## release checklist

before an archive goes to the app store.

automated (ci runs all of these on every push and pr to `main`):

1. unit + snapshot + ui smoke tests green on an iPhone simulator.
2. the mac build succeeds (`-destination 'platform=macOS'`).

on a real iPhone (the simulator has no camera, so these cannot be automated):

1. install a debug build on the phone.
2. for each recording aspect ratio in settings → capture, record a short take with the front camera. then run settings → labs → "run recording self-test". it writes `SelfTest.json` and `SelfTestFirstFrame.png` to the app's documents folder. check that `transformMatches` and `aspectRatioMatches` are `true`, and that the face in the png is upright.
3. hold the phone in landscape and repeat step 2 for one aspect ratio.
4. record one take with the back camera and one with the front camera. open each in photos. check that the picture is upright, the aspect ratio is the one you picked, and the audio plays.
5. archive with the stable (not beta) xcode. a beta-sdk archive is rejected at upload.

## what not to do

- don't add analytics, telemetry, or network calls without a design discussion
- don't add third-party dependencies without one either
- don't reformat files you didn't touch

## questions

open them in a pr or file an issue. no dms — everything in the open.

# BlueTap 1.1

BlueTap watches a single window on an Apple silicon Mac running macOS 15.2 or later. It looks for a blue button with white **Send** or **Accept request** text and uses the button's macOS Accessibility action. It never moves the pointer or posts mouse events.

## Try it locally

1. Open BlueTap and allow it under System Settings → Privacy & Security → Accessibility. If the switch is on and BlueTap still asks for access after restarting, remove just the stale BlueTap entry with the minus button and add the current app with the plus button. Different ad-hoc builds can have the same name and different signatures.
2. Select **Open practice window**, then **Choose window** and choose **BlueTap Practice**. Keep its buttons visible. Preview shows the recognized label without pressing it.
3. Enable both labels and select **Start auto-clicking**. The local helper changes from Send to Accept request after a 1.5 second pause. Look for **Practice complete**. The gray buttons should be untouched.
4. Stop with the **Stop** button, the menu bar icon, or Control–Option–Command–S if the shortcut appears. Stop closes the selected stream.

An active session can send messages or approve requests without reading the surrounding content. Choose only a window where every enabled action is intended. Practice keeps all effects local.

## How a new button qualifies

The stream requests up to 24 frames per second. Image changes trigger recognition immediately. The worker holds at most one pending replacement frame. A familiar label can be matched directly against system-font glyphs. Other labels use Apple's on-device Vision text recognition.

One matching button must remain stable for at least 65 ms and the previous dispatch must be at least 125 ms ago. A different label can qualify immediately after these checks. The same label needs a confirmed clear interval of at least 90 ms or evidence that the previous Accessibility control was destroyed. A moved button or unreadable text on a still-present blue button does not reset the lock. An identical replacement with the same live control and no visible gap cannot be distinguished and is skipped.

The app rechecks the live window, owner, visibility, control, label and enabled state before a press. If two enabled targets match, it waits. Minimized windows, separate popup windows and controls without a supported Accessibility button action are outside the selected target. A reported press means the app accepted an Accessibility action. A timeout is treated as unconfirmed and is not blindly retried.

## Reproduce the tests

Run from the source directory with the Swift toolchain installed.

```sh
Tests/run.sh
output=$(mktemp -d /tmp/BlueTapLocal.XXXXXX)
Tests/build-simulation.sh "$output"
open "$output/BlueTapSimulation.app"
```

The GUI test measures local AppKit callbacks and samples the pointer immediately before and after each action. The report appears in BlueTapSimulation.txt alongside the simulation app. It does not require Accessibility. Run the separate Practice test above for the full cross-app path.

Run `./build.sh` to create a fresh ad-hoc signed app and zip in the build directory. Use an empty output directory for a new build.

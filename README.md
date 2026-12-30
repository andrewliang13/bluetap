# BlueTap 1.6

BlueTap answers permission requests in Muse and Grok Bot for you, using Accessibility. It does not move your cursor or steal focus, and the apps can sit behind other windows. It runs on Apple silicon with macOS 15.2 or later.

## Approve everything in Muse and Grok Bot

1. Open BlueTap and enable the running copy under Privacy & Security → Accessibility.
2. Leave **Muse** and **Grok Bot** on, then select **Start auto-approving**. There is no window to pick, and both apps are watched together.
3. Stop with **Stop**, the menu bar icon, or `⌃⌥⌘S`.

BlueTap presses **Allow**, **Allow once**, **Always allow**, **Approve**, **Accept request**, **Accept**, **Yes** and **Send**. Labels that also appear elsewhere (**Send**, **Yes**, **Accept**, **Always allow**) count only beside a refusal such as **Deny** or **Don’t send**, so the Send button of a chat box is left alone. Nothing else is pressed. A button that ignores three presses is reported, then retried every 30 seconds.

**Every request is approved without review**, including outgoing email, direct messages and purchases. Turn off a label or an app to keep deciding those yourself.

The app must have a window open on the current Space, and the request must be in the chat or panel that is showing. Approving pauses while the Mac is locked.

## Watch one other window

1. Open BlueTap. If it shows **Accessibility required**, select **Open Settings** and enable the running copy under Privacy & Security → Accessibility. The status refreshes automatically while BlueTap is open.
2. Select **Choose another window** and pick one window (e.g. Grok Bot, Muse, Chrome, Safari, or any native/Electron app). Enable any of **Accept request**, **Allow**, **Yes**, **Approve**, **Send**, and **Other** (all enabled by default; negative buttons like Cancel / Deny / Don’t accept are excluded). **Allow** also covers **Allow once** and **Always allow**.
3. Leave **Auto-press matching buttons automatically** enabled and select **Start auto-clicking**. BlueTap immediately presses matching buttons as they appear without moving your cursor—even while you type or work in another window. Buttons do not have to be blue: white **Allow once** pills and other named action buttons are included. Uncheck **Auto-press** if you prefer manual per-button confirmation (`⌃⌥⌘Return`).
4. Use **Stop**, the menu bar icon, or `⌃⌥⌘S` at any time to stop. The watcher also stops if you revoke Accessibility, lock the Mac, or resize/close the window.

This uses the same macOS window picker for native apps, Electron apps, and browser windows. Compatibility depends on a visible control exposed with a supported Accessibility button action (`AXPress`). BlueTap only examines the selected window locally—it does not record audio, save screenshots, or send anything to a server.

## Try the five-step local test

Select **Open practice window**, then **Choose another window** and pick **BlueTap Practice** from this build. Leave all five labels enabled and select **Start practice**. The helper shows **Send**, waits 1.5 seconds, shows two copies of **Accept request**, then shows **Allow**, **Yes** and **Approve** in sequence. Expect **Practice complete** and exactly five presses.

## Detection, multiple buttons, and queues

The app requests up to 24 frames per second. A worker matches system-font templates, uses on-device Vision OCR, detects both blue buttons and light action pills, and inspects named Accessibility buttons (waking Chromium/Electron accessibility trees automatically). Earlier arrivals stay ahead of later ones; simultaneous matches are ordered top to bottom, then left to right.

A candidate must remain stable for 65 ms, with at least 125 ms between actions. When mirrored copies of the same request appear together (such as a sidebar card and a chat card), BlueTap presses the first one and briefly holds the mirror so the app can dismiss both without double-clicking. If the pressed control is removed and another enabled matching button remains after 0.70 s—or if an app swaps the next queued request into the same button slot after 1.25 s—BlueTap automatically continues pressing until the queue is cleared.

## Accessibility and builds

The app checks permission every 250 ms, when activated, and before acting. Use **Recheck Accessibility** for help locating the running copy in Finder. Ad-hoc releases have version-specific names and identifiers. If a previous grant appears enabled but this copy still lacks access, remove the stale BlueTap entry and add the current app. Rebuilding can also change the signature.

Build with the Swift toolchain in an empty output directory. The default build is ad-hoc signed and has no notarization. Set the environment variable `BLUETAP_SIGN_IDENTITY` to use a local signing identity.

```sh
./build.sh
Tests/run.sh
output=$(mktemp -d /tmp/BlueTapLocal.XXXXXX)
Tests/build-simulation.sh "$output"
open "$output/BlueTapSimulation.app"
```

The test suite simulates permission changes and 10,000 button appearances. It checks simultaneous matches, delayed and replaced controls, image recognition in light and dark modes, white Allow once pills, and stale frames. The GUI simulation measures local button callbacks and samples the cursor immediately before and after each action. The report appears in BlueTapSimulation.txt beside the simulation app. Run the separate Practice test above for the cross-process path.

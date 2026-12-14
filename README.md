# BlueTap 1.3

BlueTap finds blue buttons in a single macOS window and uses Accessibility to press them without moving the cursor. It runs on Apple silicon with macOS 15.2 or later.

**In other apps, each action needs your confirmation.** Read the request in the selected window before pressing. A short label like “Allow” cannot tell you what the app will do. Unattended playback is limited to the bundled Practice helper.

## Start watching

1. Open BlueTap. If it shows **Accessibility required**, select **Open Settings** and enable the running copy under Privacy & Security → Accessibility. The status refreshes while BlueTap is open.
2. Select **Choose window** and pick one window. Keep its buttons visible. In Preview, choose any of **Send**, **Accept request**, **Allow**, **Yes** and **Approve**. **Other blue** also looks for named buttons exposed by the app through Accessibility.
3. Select **Start watching**. BlueTap shows the next matching label and its position as percentages from the top left of the window. Verify the request in the app. Use the **Press** button or Control–Option–Command–Return if the shortcut appears. The shortcut works with the target app or BlueTap in front.
4. Use **Stop**, the menu bar, or Control–Option–Command–S when available to end the stream. The watcher also stops if you revoke Accessibility, lock the Mac, or resize the window.

This uses the same macOS window picker for native apps and browser windows. There are no app-specific integrations. Compatibility depends on a visible blue control with a supported Accessibility button action. Separate popups, links, inaccessible controls and non-blue buttons can be missed. BlueTap only examines the selected window. It does not record audio, save screenshots or send the window to a server.

## Try the five-step local test

Select **Open practice window**, then **Choose window** and pick **BlueTap Practice** from this build. Leave all five labels enabled and select **Start practice**. The helper shows **Send**, waits 1.5 seconds, shows two copies of **Accept request**, then shows **Allow**, **Yes** and **Approve** in sequence. Expect **Practice complete** and exactly five presses. The helper only changes its own UI. Select **Try again** to repeat the sequence or **Stop** to end the session.

To test individual confirmations, turn off **Run all practice steps automatically** before starting. If the automatic option is missing, close old copies of Practice and open the helper from this build.

## Detection and duplicate handling

The app requests up to 24 frames per second. A worker matches system-font templates and uses on-device Vision for other button text. A newer frame supersedes older work. The first match stays ahead of later arrivals. Simultaneous matches are ordered top to bottom, then left to right. If the first button is covered or disabled, the next eligible match can be checked.

A candidate must remain stable for 65 ms, with at least 125 ms between actions. After a press, other visible copies with the same label are held together. This avoids a double press when one request appears in a sidebar and a conversation. It can also skip distinct requests that share a label. A gap of at least 90 ms with the button gone, a verified change of action, or the destruction of a single previous control can allow the label to qualify again.

Before acting, BlueTap checks the window, owner, position, visibility, enabled state, action support and name. A review is tied to the selected control. An uncertain response is held to avoid immediate retries. A press count reflects the Accessibility response, not whether an external service completed the requested operation.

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

The test suite simulates permission changes and 10,000 button appearances. It checks simultaneous matches, delayed and replaced controls, image recognition in light and dark modes, and stale frames. The GUI simulation measures local button callbacks and samples the cursor immediately before and after each action. The report appears in BlueTapSimulation.txt beside the simulation app. Run the separate Practice test above for the cross-process path.

# House Call development plan

House Call is a diagnostic dashboard for Apple Home. Someone who hears Siri report a slow scene should be able to open the dashboard, select the run, and read what each observer actually saw.

## First build

| Workstream | Independently useful result | Acceptance check |
| --- | --- | --- |
| Shared observation code | Discover local AirPlay and HomeKit services, time connections to advertised ports, timestamp events, and save runs in SQLite. | Replay a saved run after relaunch. Preserve event order and distinguish stale observations from current measurements. |
| Mac | Browse services, keep observing from the menu bar, mark a Siri warning, and inspect bounded packet metadata with capture permission. | Build and launch the native Mac app. Discovery and recording still work when capture permission is unavailable. |
| Apple TV | Show live observations while the dashboard is open, read supported HomeKit state with permission, and let the user inspect a scene. | Build for Apple TV and exercise the interface in the simulator. Discovery and the local event timeline work without a Mac. |
| Optional connection | Compare a six-digit code on the Mac and Apple TV to pair them on the LAN and view the Mac’s observations on TV. | Require confirmation on both screens before sharing. Verify that the TV reconnects after quitting, can chart samples recorded in its absence, and resumes its own monitor after the pairing is forgotten. |

## Product decisions

- Use Swift and SwiftUI, with a single shared implementation for observations and SQLite storage. Keep capture privileges and platform-specific APIs out of the dashboard model.
- Use the Mac’s Application Support directory for durable local history and the TV’s Caches directory for purgeable history. Save when a user begins a run, reports a warning, or ends a run.
- A paired TV uses its saved Mac as its sole observer. Keep the Mac’s data read-only, label its origin and receipt time, and request historical chart bins and runs on demand. A connection interruption leaves the TV in Mac mode. An unpaired TV observes independently.
- A device’s Bonjour presence, TCP response, fresh HomeKit value, and observed packet are different measurements. Record the source. A scene that already had the requested state may generate no change notification.
- A missing observation is not a failed scene action. Apple’s public APIs do not supply the active hub’s private acknowledgment trace.
- Keep the interfaces original. Emphasize devices, evidence, and scene runs, with diagnostics one remote click away on TV.

## Next milestones

1. Compare at least one successful and one warning-producing run on a real home. Use the same scene and stable observer positions. Validate the standalone TV workflow on signed hardware.
2. Add comparisons between runs and direct playback measurements for supported speakers. Distinguish when a state arrived at the observer from when an action physically occurred.
3. Evaluate overnight Mac collection across sleep and network changes, bounded pcap export, and durable archiving of TV-only sessions. Choose retention limits from real household event volume.
4. Before release, verify the store title inside App Store Connect, supply distribution signing and final artwork, and test accessibility, privacy prompts, and sleep/reconnect behavior.

## Store name

Keep **House Call** as the product name. A public U.S. App Store search on December 6, 2026 returned no exact title match, but a Mac utility already uses **House Call: Remote Computer**. **House Call: Home Diagnostics** is the proposed listing title to help people find the right app. Apple checks name availability when a developer creates an app record in App Store Connect. [Existing U.S. listing](https://apps.apple.com/us/app/house-call-remote-computer/id6826534358) · [Apple’s app-record instructions](https://developer.apple.com/help/app-store-connect/create-an-app-record/add-a-new-app/)

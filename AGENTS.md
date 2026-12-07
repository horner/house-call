# House Call contributor instructions

House Call helps people investigate slow Apple Home scenes from a Mac or Apple TV. Each app must be useful on its own. See [README.md](README.md) for the user workflow and [PLAN.md](PLAN.md) for product decisions and hardware validation.

## Code and project structure

- Keep each change focused on the requested behavior. Use descriptive Swift names and small functions. Reuse the existing observation and storage types when both platforms need the same behavior.
- Keep Bonjour discovery, event recording, and SQLite history in `Shared/`. Put Mac capture and Shortcuts work in `Mac/`, tvOS HomeKit work in `TV/`, and the optional peer connection in `Link/`.
- Refactor in small, behavior-preserving steps. Run the relevant checks before and after a refactor. Remove code made obsolete by the change.
- Edit target membership, build settings, entitlements, and generated Info.plist values in [project.yml](project.yml). Run `xcodegen generate` and include the resulting project and configuration changes together.

## Diagnostic behavior

- Preserve the observer, source, and timestamp of each measurement. A Bonjour withdrawal, a TCP timeout, and a HomeKit reachability change describe different events. A gap in observations leaves the scene outcome unknown.
- Starting an observation opens a recording window. Require explicit user confirmation to run a scene or shortcut.
- Keep Mac packet capture bounded by time and packet count. Store only packet metadata. Ordinary monitoring must continue when capture permission is denied.
- Keep each observer’s history local. A paired TV reads live measurements and history from its saved Mac. Label the origin and receipt time, and resume standalone TV observation only after the pairing is forgotten.

## Native UI

- Use standard SwiftUI controls and give icon-only actions meaningful VoiceOver labels. Expose selection and important status changes to VoiceOver. Check keyboard navigation on macOS and visible, reachable focus with the Apple TV remote.
- Use localizable SwiftUI strings and Foundation’s locale-aware date, time, and number formatting. Follow the system language preference and check changed layouts with longer translations and right-to-left text.

## Verification and review

- Run `swift test` from the repository root for shared recorder and persistence changes. For pairing or snapshot changes, also run the macOS loopback command at the top of [Checks/PeerLink.swift](Checks/PeerLink.swift).
- Build the affected scheme in `House Call.xcodeproj`. Use **House Call Mac** on **My Mac** and **House Call TV** on an **Apple TV simulator**. Build both for changes used by both apps.
- Update affected docs and screenshots alongside behavior or build changes. Include before-and-after screenshots or a short clip in UI pull requests. Use Mermaid with descriptive node names for architecture or workflow diagrams.
- If adding GitHub Actions, have the workflow invoke the same commands or scripts contributors can run locally.

## Physical iOS device sessions

Before installing, launching, testing, or enabling remote capture on a physical
iPhone or iPad, read and follow the shared iOS testing skill at
`~/.codex/skills/ios-testing/SKILL.md` and its device-session guard reference.
Use its global device lease for every physical-device action, including Device
Hub and delegated workers. Simulator work does not require a physical lease.

Follow the skill's verified release procedure before other work or handoff.
Closing a Device Hub window is not disconnection. A `release_unverified` lease
remains owned and blocked until its specific cleanup uncertainty is resolved.

These guidelines adapt the [MIE open-source contributor instructions](https://github.com/mieweb/template-mieweb-opensource/blob/main/.github/copilot-instructions.md).

# House Call

House Call helps you investigate a slow Apple Home scene. Open an observation window, run the scene yourself, and mark the moment Siri reports a delay. The timeline puts that warning alongside the network and accessory changes your Mac or Apple TV observed. Each app works on its own. Pair an Apple TV with an always-on Mac to browse the Mac’s diagnostics from the couch, including measurements taken while the TV was off.

## Run the apps

Open [House Call.xcodeproj](House%20Call.xcodeproj) in Xcode. Choose **House Call Mac** and **My Mac**, or **House Call TV** and an **Apple TV simulator**, then press Run. The targets require macOS 14 or tvOS 17 or later. The native apps use SwiftUI, Network.framework and SQLite. The checked-in Xcode project builds without downloading packages.

To install on your own Apple TV, select your development team and a bundle identifier registered for HomeKit. Choose the paired TV as the run destination. Grant Local Network access for discovery and connect Apple Home from the Scenes tab to enable HomeKit.

House Call asks tvOS to keep the dashboard awake for hands-free viewing. If the picture dims, press **Back** (**Menu** on an older remote) once to renew that request. The button also performs its usual navigation. The first arrow or clickpad input after 30 seconds without input renews the request too. Leaving House Call restores the normal idle timer. The television controls its own panel brightness.

## Navigate with the Apple TV remote

Press **Up** or **Down** in the left menu to preview a page. Press **Right** or the **center button** to move to its first control or device. Press center on a focused button to activate it. During a standalone TV observation, Right from **Overview** focuses **Mark Siri warning**. One more Right focuses **Finish run**.

In standalone mode, Right from the **Scenes** menu item focuses **Connect Apple Home** or **Disconnect Apple Home**. Once scenes are available, press **Down** to **Details**, then **Right** for **Observe** and **Run scene…**. Finish any current observation in **Timeline** to enable those two actions. Running a scene asks for confirmation.

On **Devices**, each tile represents one Bonjour service. Failed probes and withdrawn advertisements come first, followed by successful connections from slowest to fastest. The tile shows the latest result on the left and the average successful response over the past minute on the right. A dash means the observer recorded no successful response in that minute. The clock shows when that observer last saw the service.

![The four-column Devices page shows failed probes and missing advertisements above the slowest responses.](Docs/apple-tv-devices.png)

Use the arrows to move between tiles. Readings update while you browse, and the tiles keep their positions until you return to the menu. Press **Left** from the first column, a Timeline row, or the leftmost action to return to the current menu item. The remote’s **Back** button returns directly to the menu from any column.

Press **center** on a device to open its response history. Choose a range from **15 minutes** to **30 days** to see when responses slowed and how widely their times varied. Choose **Show outcomes** to graph successful and failed checks over the same period. A gap means the observer had no measurements during that period. On a paired TV, the Mac supplies the measurements for the selected range. **Back** returns to the same tile. [Example probe outcomes](Docs/apple-tv-probe-outcomes.png)

![A device’s response history on Apple TV, with a latency chart and probe statistics.](Docs/apple-tv-device-history.png)

![The Scenes page stays selected in the sidebar while Details has focus in the first scene.](Docs/apple-tv-navigation.png)

## Investigate Good Morning

1. Open **Overview** on the Mac or a standalone Apple TV. Start an observation named **Good Morning** before speaking to Siri. Starting an observation only marks the recording window.
2. Run the scene the usual way. If Siri complains, select **Mark Siri warning**. Leave the window open long enough to see any late responses, then finish the observation.
3. Open **Timeline** and select the saved run. Look for timed-out connections, withdrawals of previously advertised services, and accessories that Apple Home reported unreachable. Each row gives the time and the kind of observation. A later run that works normally provides a baseline.

The TCP time includes resolving and connecting to an advertised service from the observing device. One physical device can advertise multiple services. A successful connection tells you the service answered a probe. Siri and the home hub keep their own scene acknowledgments private, so determining which accessory caused a spoken warning may require multiple runs.

## What each device observes

| Mac | Apple TV |
| --- | --- |
| Discovers AirPlay and HomeKit IP services through Bonjour and times connections to their advertised ports. | In standalone mode, discovers and measures services while the app is in the foreground. |
| Keeps observing from the menu bar after the dashboard window closes. Pause or quit from that menu. | In standalone mode with Home access, shows exposed scenes, actions, accessory reachability and supported characteristic changes. Unreachable accessories appear by name and room. |
| Optionally captures packet metadata through libpcap for up to 60 seconds or 256 packets. Choose an interface and either Bonjour traffic or a numeric IP address. | In standalone mode, lets you inspect a scene, observe while you invoke it yourself, or explicitly confirm execution through HomeKit. |
| Can launch a local shortcut you select and confirm, and record the result reported by Shortcuts. | When paired, shows the Mac’s Overview, Devices, response charts and Timeline. |

The Mac capture records timestamps, addresses, protocol and wire length. Packet contents are discarded. Capture needs access to the selected interface’s BPF device. If permission is denied, the app displays the error and ordinary monitoring continues. On switched Ethernet the Mac sees traffic delivered to its interface. Viewing traffic between other endpoints requires a suitable capture point such as a switch mirror port.

## Use the Mac as the Apple TV’s monitor

1. Connect both devices to the same local network. On the Mac, open **Apple TV** and choose **Pair an Apple TV**.
2. On the TV, open **Mac mini**, choose **Find Macs**, then **Pair with** your Mac. Both screens display a six-digit code.
3. Compare all six digits. If they match, choose **Codes match** on both screens. On the TV, move down from the code to reach the button. If the digits differ, choose **Reject pairing**.

![Apple TV shows the six-digit comparison code and asks whether it matches the Mac.](Docs/apple-tv-pairing.png)

After both confirmations, both apps save the pairing. The Mac starts sharing, and the TV reconnects automatically when House Call reopens. Keep the Mac awake with House Call running. Closing the Mac dashboard window leaves the menu bar observer running.

The paired TV stops its own device probes and Apple Home observation. **Overview** and **Devices** show the Mac’s latest readings and one-minute averages. Open a device and choose a range to load its response chart from the Mac’s recorded history. **Timeline** shows the Mac’s events and lets you open a recorded run. Use the Mac to mark warnings and start or finish runs.

![An Apple TV device chart shows measurements from Studio Mac, with the latest response, one-minute average, and the selected range’s successful and failed probes.](Docs/apple-tv-mac-history.png)

If the Mac goes offline, the TV stays paired and waits for it to return. The dashboard identifies the source and the time of the last received update when a cached snapshot is available. **Stop sharing** on the Mac pauses access until you choose **Resume sharing**. Choose **Forget pairing…** on the TV to resume standalone monitoring and return to its local history. A Mac running an older, snapshot-only build can supply live readings. Update it to load historical charts and runs.

## History and development

Measurements stay in the SQLite database of the device that collected them. The Mac stores it at `~/Library/Application Support/House Call/observations.sqlite`. The TV uses its app’s Caches directory, which tvOS can purge. A marked run survives a relaunch while its database is available. Old events expire after 30 days and completed runs expire as a unit. The recent-run picker shows up to 100 runs and each saved timeline loads up to 2,000 events. A paired TV receives device summaries and up to 50 recent events in its live snapshot. It requests chart bins and saved runs from the Mac as needed. Standalone TV history stays on the TV.

Device history retains up to 30 days of local TCP probes. Older builds saved occasional readings in the timeline. A successful older reading appears on the chart when its name and Bonjour service uniquely identify the tile. Those samples are labeled separately because the earlier timeline recorded only some probes.

Shared observation and persistence code lives in `Shared/`. Platform features live in `Mac/` and `TV/`, and the optional peer connection lives in `Link/`. Use `swift test` for the shared recorder. The [peer link check](Checks/PeerLink.swift) includes a macOS command to test pairing, authenticated snapshot delivery and remote history over loopback.

After modifying target membership or signing settings in `project.yml`, regenerate the Xcode project with `xcodegen generate`. The [project plan](PLAN.md) tracks the two workstreams and hardware validation.

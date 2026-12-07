# House Call

House Call helps you investigate a slow Apple Home scene. Open an observation window, run the scene yourself, and mark the moment Siri reports a delay. The timeline puts that warning alongside the network and accessory changes your Mac or Apple TV observed. Each app works on its own.

## Run the apps

Open [House Call.xcodeproj](House%20Call.xcodeproj) in Xcode. Choose **House Call Mac** and **My Mac**, or **House Call TV** and an **Apple TV simulator**, then press Run. The targets require macOS 14 or tvOS 17 or later. The native apps use SwiftUI, Network.framework and SQLite. The checked-in Xcode project builds without downloading packages.

To install on your own Apple TV, select your development team and a bundle identifier registered for HomeKit. Choose the paired TV as the run destination. Grant Local Network access for discovery and connect Apple Home from the Scenes tab to enable HomeKit.

House Call keeps the Apple TV awake while the dashboard is active so you can watch it hands-free. Leaving the app restores the normal idle timer.

## Navigate with the Apple TV remote

Press **Up** or **Down** in the left menu to preview a page. Press **Right** or the **center button** to move to its first control or device. Press center on a focused button to activate it. During an observation, Right from **Overview** focuses **Mark Siri warning**. One more Right focuses **Finish run**.

On **Scenes**, Right from the menu focuses **Connect Apple Home** or **Disconnect Apple Home**. Once scenes are available, press **Down** to **Details**, then **Right** for **Observe** and **Run scene…**. Finish any current observation in **Timeline** to enable those two actions. Running a scene asks for confirmation.

On **Devices**, each tile represents one Bonjour service. Failed probes and withdrawn advertisements come first, followed by successful connections from slowest to fastest. The tile shows the latest result on the left and the average successful response over the past minute on the right. A dash means the TV recorded no successful response in that minute. The clock shows when the TV last saw the service.

![The four-column Devices page shows failed probes and missing advertisements above the slowest responses.](Docs/apple-tv-devices.png)

Use the arrows to move between tiles. Readings update while you browse, and the tiles keep their positions until you return to the menu. Press **Left** from the first column, a Timeline row, or the leftmost action to return to the current menu item. The remote’s **Back** button returns directly to the menu from any column.

Press **center** on a device to open its response history. Choose a range from **15 minutes** to **30 days** to see when responses slowed and how widely their times varied. Choose **Show outcomes** to graph successful and failed checks over the same period. A gap means this Apple TV had no measurements during that period. **Back** returns to the same tile. [Example probe outcomes](Docs/apple-tv-probe-outcomes.png)

![A device’s response history on Apple TV, with a latency chart and probe statistics.](Docs/apple-tv-device-history.png)

![The Scenes page stays selected in the sidebar while Details has focus in the first scene.](Docs/apple-tv-navigation.png)

## Investigate Good Morning

1. Open **Overview** on either app. Start an observation named **Good Morning** before speaking to Siri. Starting an observation only marks the recording window.
2. Run the scene the usual way. If Siri complains, select **Mark Siri warning**. Leave the window open long enough to see any late responses, then finish the observation.
3. Open **Timeline** and select the saved run. Look for timed-out connections, withdrawals of previously advertised services, and accessories that Apple Home reported unreachable. Each row gives the time and the kind of observation. A later run that works normally provides a baseline.

The TCP time includes resolving and connecting to an advertised service from the observing device. One physical device can advertise multiple services. A successful connection tells you the service answered a probe. Siri and the home hub keep their own scene acknowledgments private, so determining which accessory caused a spoken warning may require multiple runs.

## What each device observes

| Mac | Apple TV |
| --- | --- |
| Discovers AirPlay and HomeKit IP services through Bonjour and times connections to their advertised ports. | Performs the same discovery and measurements while the app is in the foreground, even with the Mac off. |
| Keeps observing from the menu bar after the dashboard window closes. Pause or quit from that menu. | With Home access, shows exposed scenes, actions, accessory reachability and supported characteristic changes. Unreachable accessories appear by name and room. |
| Optionally captures packet metadata through libpcap for up to 60 seconds or 256 packets. Choose an interface and either Bonjour traffic or a numeric IP address. | Lets you inspect a scene, observe while you invoke it yourself, or explicitly confirm execution through HomeKit. |
| Can launch a local shortcut you select and confirm, and record the result reported by Shortcuts. | Can display a paired Mac’s most recent observations on the **Mac mini** tab. |

The Mac capture records timestamps, addresses, protocol and wire length. Packet contents are discarded. Capture needs access to the selected interface’s BPF device. If permission is denied, the app displays the error and ordinary monitoring continues. On switched Ethernet the Mac sees traffic delivered to its interface. Viewing traffic between other endpoints requires a suitable capture point such as a switch mirror port.

## Connect the two observers

1. Connect both devices to the same local network. On the Mac, open **Apple TV** and choose **Pair an Apple TV**.
2. On the TV, open **Mac mini**, choose **Find Macs**, then **Pair with** your Mac. Both screens display a six-digit code.
3. Compare all six digits. If they match, choose **Codes match** on both screens. On the TV, move down from the code to reach the button. If the digits differ, choose **Reject pairing**.

![Apple TV shows the six-digit comparison code and asks whether it matches the Mac.](Docs/apple-tv-pairing.png)

After both confirmations, the Mac starts sharing and the TV connects automatically. The TV displays the Mac’s latest snapshot with its receipt time and keeps its own local timeline. To reconnect later, choose **Share with saved pairing** on the Mac, then **Find Macs** and **Connect to** your Mac on the TV. These controls also work with pairings saved by earlier versions.

Either device can cancel a pending request. Canceling or rejecting keeps any previous pairing. **Stop sharing** on the Mac or **Disconnect** on the TV ends the live connection. **Forget pairing** removes that device’s saved pairing.

## History and development

Each observer writes an independent SQLite database. The Mac stores it at `~/Library/Application Support/House Call/observations.sqlite`. The TV uses its app’s Caches directory, which tvOS can purge. A marked run survives a relaunch while its database is available. Old events expire after 30 days and completed runs expire as a unit. The recent-run picker shows up to 100 runs and each saved timeline loads up to 2,000 events. Pairing shares a recent read-only snapshot. It does not archive TV history on the Mac.

Device history retains up to 30 days of local TCP probes. Older builds saved occasional readings in the timeline. A successful older reading appears on the chart when its name and Bonjour service uniquely identify the tile. Those samples are labeled separately because the earlier timeline recorded only some probes.

Shared observation and persistence code lives in `Shared/`. Platform features live in `Mac/` and `TV/`, and the optional peer connection lives in `Link/`. Use `swift test` for the shared recorder. The [peer link check](Checks/PeerLink.swift) includes a macOS command to test matching and incorrect codes and snapshot delivery over loopback.

After modifying target membership or signing settings in `project.yml`, regenerate the Xcode project with `xcodegen generate`. The [project plan](PLAN.md) tracks the two workstreams and hardware validation.

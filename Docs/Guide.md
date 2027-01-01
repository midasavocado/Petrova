# Petrova user guide

[Back to Petrova](../README.md)

## First launch

Open the disk image, drag Petrova into Applications, and launch it from there. You need an Apple silicon Mac for this download and a separate Apple TV HD or 4K box on your network. The Apple TV app on its own cannot receive playback commands.

Choose **Find Apple TVs** and allow local network access. Select **Connect** beside your box. Follow the PIN prompts on your Mac. The TV may show separate PINs for reading the movie clock and controlling playback. If discovery misses your TV, use its IP address from **Settings → Network**. Choose **Set up later** to create scenes manually.

## My Scenes

My Scenes puts pinned scenes first. Open the three-dot menu beside Schedule and choose **Pin scene** or **Unpin scene**. Each group lists scenes in the order you last opened them for scheduling or editing, newest first.

Opening the library does not connect to the Apple TV. Petrova sends movie titles to English Wikipedia and Wikimedia to look up public film thumbnails. It uses an in-memory cache and a film icon when a match is unavailable. It does not send scene names, timestamps, device addresses or pairing details for artwork. **New Scene** tries the saved Apple TV, then an already running Mac TV app. Use **Refresh** for an explicit connection, including pairing if required. An automatic lookup never requests pairing. The Mac TV app may ask for Automation access. The live timestamp stays visible during playback and pauses. A new scene picks up the first pause automatically. **Use this time** copies the current reading into the editor. Further playback leaves that choice alone. The player position appears above the editable **Scene time**. Editing a saved scene preserves its timestamp. With Apple TV selected, **Go to Scene** waits for Apple TV to confirm a pause before seeking, sends Pause immediately after seeking and twice during loading, then checks the position, playback state and available playback rate. It watches for delayed playback for at least 3.6 seconds. If the seek misses by more than 2 ms, it can retry twice and warns if a confirmed pause still lands off target. It never sends Play. Compare the reported pause with the saved time. Players can round seeks or report stale data, so check the picture too. Only saving changes the library.

**Fine-tune a scene** with the Apple TV remote, then pause. Click the fps label to choose a rate for this scene or leave it on Automatic. A ~ marks the 23.976 fps estimate. **Previous frame** and **Next frame** request one frame interval. Petrova briefly seeks 1.5 seconds away and back, and may retry once. Check the picture before choosing **Use this time**.

If fractional seeks return only whole seconds, the buttons move under **Scene time** and adjust the timestamp without moving the TV. The first step applies only if the scene time matched the player. Otherwise Petrova keeps your existing edit. Choose **Use this time** to start from the TV’s reported position. The app cannot verify individual pictures on a player that rounds its timestamps.

If a fractional preview returns a nearby whole second, Petrova stops repeating that seek. More previews in that editor session use the preceding whole second while the same app is playing. Saving keeps the chosen fractional scene time.

Choose **Edit time** to set hours, minutes, seconds and milliseconds separately. Paste a complete timestamp in any segment or use the arrow controls. The scene name is optional. **Save Scene** stores the selected position on this Mac. The scene menu lets you edit, duplicate or delete. Petrova keeps one previous version of the library.

### Reading the movie time

The editor keeps a remote session open and reads the Apple TV player timeline on player events and about every 40 ms during playback, or the Mac TV app about every 100 ms. Playing time is estimated from fractional timestamps when available. Millisecond display precision does not guarantee millisecond accuracy. Some players only provide whole seconds. The player owns the video.

### Schedule

1. Select the device at the top of My Scenes. Choose **Find Apple TVs** to check Bonjour, local Apple TV announcements and saved addresses. If your TV does not appear, enter its private IPv4 address from Settings → Network or a hostname your Mac can resolve. Enter the PIN on your Mac. The metadata service can require a second pairing.
2. Select a saved scene. Open the same edition on Apple TV in your preferred streaming app. Select a date and a local 24-hour time. **Next minute** shows the first whole minute at least 20 seconds away. **Next midnight** selects the beginning of tomorrow. Select **Schedule Playback**.
3. Before the start, Petrova positions the movie at the beginning and counts down. Once the start passes, it seeks about five seconds ahead of the current timeline, checks that playback has paused and schedules Play from the reported position. If setup misses that deadline, Petrova retries once with eight seconds of headroom when possible. Very close targets may require a later time. Long timers recheck the movie near the start. Keep the Mac awake with Petrova running and the TV ready. Closing the app cancels the pending timer.

Open a scene and click **Calibrate** beside your Apple TV. Pause the matching movie with more than a minute left. Allow about two minutes for 10 starts from 00:00 and 10 resumes. For each, six measurements set the lead and four fresh trials check accuracy. Petrova restores the paused position before saving both leads and enabling automatic timing for this TV. Canceling keeps your old settings. View the results in **Settings**.

**Settings → Calibrate resumes** works with a paused movie with more than a minute left. It runs six starts to estimate the lead and four new starts to measure accuracy at ±5, ±10 and ±20 ms. The helper attempts to restore the starting position and leave it paused, including when canceled. Choose **Save Changes** to use the measured lead on this Apple TV. Results reflect the player clock and cannot verify display or audio delay. Repeat calibration after switching streaming apps or networks.

When the player reports a pause during monitoring, Petrova keeps the wall-clock countdown running, hides drift and disables corrections until playback resumes.

**Learn timing from playback** uses the first fresh playback offset on each run to estimate the delay from scheduled Play to playback. Petrova keeps separate local histories for starting at 00:00 and resuming partway through a movie. Each history holds up to 15 observations per Apple TV. Until the beginning has enough measurements, Petrova uses the normal resume lead. After three consistent readings it centers the normal start range when the range fits within 40 ms, otherwise it uses the median. Isolated stalls are filtered. Confirmed restarts after a manual fix contribute to the resume history. For another fix during playback, Petrova can use the median of the last seven measured starts once it has at least three. Switch learning off to use your manual lead instead.

A scheduled countdown measures time to the Play command. Network pings are sampled every two seconds with a rolling median of up to 20 responses. They do not adjust the lead time. **Settings → Advanced → Test remote response** sends Pause twice, three seconds apart, and leaves the movie paused. The suggested lead is half the first round trip. The second reading is for comparison. Both replies are required. Connection setup and screen delay are excluded. Use the result button to copy the suggested value, then choose **Save Changes** to store the lead and advanced settings.

### Playback monitoring

### Ad breaks

Use an ad-free stream for timed scenes. **Don’t show again** hides the scheduling reminder on this Mac across services. Playback warnings remain active. A player can keep reporting normal movie playback during an ad. Petrova cannot predict ad length or detect every break. If the player labels a short ad, switches from a long movie to a short clip, or reports seeking unavailable during playback, Petrova warns you and stops timing corrections. Check the player before scheduling again.

### Streaming apps and timing precision

Petrova looks at the timestamps supplied during each run. It starts cautiously when the player clock is anchored at an integer second. A single whole-second reading can also come from a precise player starting at zero. When a fractional playback anchor arrives, the normal millisecond display becomes available. Missing player timing cannot be verified.

While only whole seconds are available, Petrova shows a seconds estimate, skips subsecond adjustments and excludes these readings from lead learning. Calibration stops if the first two starts provide only integer readings. A large automatic correction waits for the next whole second on the planned movie timeline, seeks there once without pausing, then checks for a changed playback timestamp. For example, if the scene is at 90.375 seconds, the movie should reach second 80 exactly 10.375 seconds before the goal. The Mac keeps the fractional part in the schedule. Network delays and buffering still affect the result. No app-specific frame rate or precision is assumed.

**Startup correction** runs once if the first fresh offset exceeds one frame and remains over one frame in the same direction 150 ms later. Petrova uses the scene’s frame rate or assumes 23.976 fps if unknown. It checks during the first eight seconds, while playing with more than 25 seconds to go. A seek may briefly jump the picture. Further corrections require confirmation.

Petrova checks playback once a second and retries missing readings every 200 ms. If the movie is playing but the app reports a speed of zero, Petrova requests fresh timing information. A new fractional timestamp showing progress after Play can measure startup delay. Between updates, Petrova assumes normal playback speed. Buffering and clock differences can affect the estimate. An estimate alone never triggers an automatic fix.

**Attempt fix** appears during playback when a recent reading is available and more than 25 seconds remain. **Recommended** means the offset has persisted in one direction for three readings, exceeds the timing tolerance and is large enough to justify a correction. **Not recommended** means another jump could make things worse. You can choose either way.

If the movie is a little ahead, Petrova can pause and wait for the scheduled time to catch up. Otherwise it seeks a few seconds ahead of the planned position, lets the player settle, pauses and schedules Play from the confirmed timestamp. The same timer sends Play for both scheduled starts and manual fixes. Check the player if the streaming app refuses a command. If you stop monitoring during a correction, the movie may stay paused.

With fractional timing, the display shows the same offset in milliseconds and video frames. At 24 fps, 3 ms is about 0.07 frames. The app uses the scene’s frame rate or a matching movie in the TV library. When unavailable, it labels the assumed 23.976 fps rate. **Settings → Advanced → Timing tolerance** controls recommendations and history colors.

**History** stores scheduled runs locally, including target, estimated time of crossing the scene, lead and offsets before adjustments. Positive player drift means early arrival. Negative drift means late arrival. The monitor allows up to five seconds past the target to observe a late crossing. Missing observations remain unavailable. History does not include rehearsals or past runs made with older versions. The countdown shows hundredths while schedule times retain milliseconds.

## Build and test

Use macOS with Xcode Command Line Tools and uv installed. The scripts use Python 3.13 and pinned packages from PyPI. The first build downloads dependencies. The app bundles the helper and requires no separate Python installation at runtime.

```sh
./script/build_and_run.sh --verify
./script/test.sh
```

The build script stages a local ad-hoc signed build at outputs/Petrova.app. It closes a previous instance at that path. Tests use mock playback and make no TV requests. The development build was exercised on Apple silicon. Test on each additional macOS and tvOS version you support. This source release does not include a Developer ID signature or notarization.

## Privacy and compatibility

### Ethernet and separate subnets

Leave Ethernet connected. If your router allows direct traffic between the Mac and TV but does not forward Bonjour, enter the TV address once and choose **Connect**. Search checks saved TVs individually, without sweeping address ranges. **Saved** means previously connected. **Awake** requires a power report from an existing Companion connection. **Asleep** reflects a standby report or sleep proxy indication. **Unavailable** means the saved TV did not appear in the latest completed search. **Unknown** means power could not be determined. Status expires after 30 seconds and covers the Apple TV box only. Search does not initiate a remote connection to check power. **New address** means a saved TV identifier appeared at a different address. Connect to confirm the change. A saved hostname can help when the address changes. If the Mac cannot reach the TV or its discovery service, use a shared local network that allows devices to communicate.

### Local data

Petrova uses local discovery and pyatv. Keep the files in ~/Library/Application Support/Petrova private. The library contains titles, timing preferences and device information. The devices file contains pairing credentials. You can forget local state by quitting and moving this folder out of Application Support. Remove pairing on Apple TV separately. No media files, remote credentials or analytics are included in the source archive.

The helper uses Companion for playback and AirPlay remote metadata for position checks. It reads fractional elapsed time via the pinned pyatv MRP implementation. Retest that behavior before updating pyatv. Some players do not expose title, paused position or seeking. The title and edition must match the saved cue.

### Local timing benchmark

After building the helper, run `work/env/bin/python -B -m Tests.benchmark_timer` from the project root. It measures 100 simulated Play calls against short deadlines on this Mac. It sends no Apple TV commands. Results vary with system load and exclude network, player startup and display latency. Scheduling follows wall time until the last 25 ms, then uses a monotonic deadline with up to 1 ms of busy waiting.

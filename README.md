<div align="center">
  <img src="Docs/Icon.png" width="92" alt="">
  <h1>Petrova</h1>
  <p><strong>Choose when a movie scene should happen on your Apple TV.</strong></p>
  <p>
    <a href="https://github.com/midasavocado/Petrova/releases/latest/download/Petrova.dmg"><strong>Download for Mac (.dmg)</strong></a>
    &nbsp; · &nbsp; <a href="Docs/Guide.md">User guide</a>
    &nbsp; · &nbsp; <a href="#build-from-source">Build from source</a>
    &nbsp; · &nbsp; <a href="LICENSE">MIT</a>
  </p>
</div>

**Requires a Mac and a separate Apple TV HD or Apple TV 4K box.** The Apple TV app on a smart TV, a streaming stick, or a Mac alone cannot receive scheduled playback.

## The Petrova Line at 8:00 PM

<div align="center">
  <a href="Docs/Demo.mp4"><img src="Docs/Demo.gif" width="252" alt="A TV scene changes to pink as the Mac clock reaches 8 PM"></a>
  <br>
  <a href="Docs/Demo.mp4"><strong>Watch the 8-second demo with sound</strong></a>
</div>

## Install and pair

1. [Download Petrova.dmg](https://github.com/midasavocado/Petrova/releases/latest/download/Petrova.dmg), open it, and drag **Petrova** to **Applications**.
2. Wake your Apple TV and open Petrova on your Mac. Choose **Find Apple TVs** and allow Local Network access if asked.
3. Click **Connect** beside your Apple TV. Enter the four-digit PIN on your Mac. If another PIN appears, enter that one too. Petrova saves the pairing on your Mac.

<p align="center"><img src="Docs/Pairing.png" width="470" alt="First launch with the Find Apple TVs button"></p>

If your TV isn’t listed, enter its address from **Settings → Network** on Apple TV. Wi-Fi and Ethernet can be mixed on the same network.

## Schedule a scene for midnight

### 1. Save the moment

Open the movie on your Apple TV and pause at the moment you want. In Petrova, click **New Scene** and choose **Use this time**. Give the scene a name and click **Save Scene**.

<p align="center"><img src="Docs/SceneEditor.png" width="470" alt="New Scene captures The Petrova Line at 01:31:26.541 in Project Hail Mary"></p>

### 2. Pick a scene

In **My Scenes**, click **Schedule** beside the scene you saved.

<p align="center"><img src="Docs/Preview.png" width="470" alt="The Petrova Line and The Trinity Test each have a Schedule button"></p>

### 3. Choose when it happens

For a timing check, pause the movie and click **Calibrate** beside your Apple TV. Petrova tests starts and resumes separately, returns to your spot and saves both timings for that TV. Allow about two minutes.

Click **Next midnight** or enter a date and time. Leave the movie open on Apple TV, then click **Schedule Playback**.

In this example, The Petrova Line is **1 hour, 31 minutes and 26.541 seconds** into the movie. To reach it at midnight, Petrova plans to start playback at **10:28:33.459 PM** the night before.

<p align="center"><img src="Docs/Schedule.png" width="470" alt="Scheduling The Petrova Line for January 1 at midnight, with playback starting December 31 at 22:28:33.459"></p>

### 4. Follow the countdown

| Before playback | During playback |
| :---: | :---: |
| [![Playback starts in, with the planned Play time below](Docs/Countdown.png)](Docs/Countdown.png) | [![Scene in, with an example offset of 12 milliseconds behind](Docs/Monitor.png)](Docs/Monitor.png) |
| Time until Petrova presses Play | Time until your scene, with the estimated playback offset |

If the planned start time has already passed, Petrova tries to seek to the right point in the movie. The countdown screenshots show example readings.

> **Try a rehearsal first.** Use **Next minute** with the same movie edition and streaming app. Keep your Mac awake and connected. Ads, buffering, and display processing can change when the picture appears.

## What you can fine-tune

| Feature | How it works |
| --- | --- |
| Scene library | Pin favorites, edit timestamps, and reuse scenes for another countdown. |
| Frame controls | Step through a paused movie when supported. If the player rounds to whole seconds, adjust the saved timestamp separately. |
| Timing monitor | See how far ahead or behind playback is in milliseconds and frames. Petrova labels estimates when the player clock stalls. |
| Corrections | A confirmed startup error over one frame can trigger one adjustment. Choose **Attempt fix** to briefly pause and restart on schedule, even when timing is estimated. |
| History | Review previous runs and compare estimated arrival times. |

The reported offset comes from the player clock. It cannot measure the instant a frame lights up your screen. [Read about timing and streaming app limitations](Docs/Guide.md#streaming-apps-and-timing-precision).

## Compatibility

| Component | What works |
| --- | --- |
| Mac | The download is built for Apple silicon with a macOS 14 minimum deployment target. Python is bundled. Intel Macs have no prebuilt release. |
| Playback | An Apple TV HD or 4K running tvOS with remote control and playback metadata available. The Mac TV app can help capture a timestamp, but scheduled playback requires the box. |
| Apple TV app and YouTube | Fractional seeks worked in testing. Timing depends on the player clock. |
| HBO Max | Some titles report only whole seconds. Petrova adjusts the saved time separately when frame steps cannot be verified. |
| Prime Video | Ads can appear without any change in the reported movie clock. Use an ad-free stream. |
| Other apps, including Netflix | Untested. The app must expose the title, position, and playback controls to tvOS. |

These observations come from individual playback sessions. Support can vary by title, app version, and device.

The DMG contains an ad-hoc signed app without Apple notarization. macOS may block it on first launch. You can also build locally.

## Build from source

Install the Xcode Command Line Tools and [uv](https://docs.astral.sh/uv/), then run the following on macOS.

```sh
git clone https://github.com/midasavocado/Petrova.git
cd Petrova
./script/build_and_run.sh --verify
./script/test.sh
```

The build script packages the SwiftUI app and its Python helper in `outputs/Petrova.app`. The tests use simulated players and send no commands to your TV.

## Privacy and license

Pairing data, saved scenes, and timing history stay on your Mac. Poster lookup sends movie titles to Wikipedia and Wikimedia. [Network setup and local data](Docs/Guide.md#privacy-and-compatibility)

Petrova’s original code is available under the [MIT License](LICENSE). Dependencies retain their own licenses. The demo includes third-party movie footage, which is excluded from the code license.

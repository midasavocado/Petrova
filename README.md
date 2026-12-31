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

If your TV isn’t listed, enter its address from **Settings → Network** on Apple TV. Wi-Fi and Ethernet can be mixed on the same network.

## Time your own scene

1. **Open the movie** in your preferred app on the Apple TV box.
2. **Save a scene.** Pause at your moment and choose **New Scene → Use this time**. Give it a name you’ll remember.
3. **Pick a wall-clock time.** Open the saved scene, choose **Next midnight** or enter your own time, then click **Schedule Playback**.

Petrova calculates when to press Play. If that moment has already passed, it tries to seek to the right point and join the countdown.

<p align="center"><img src="Docs/Preview.png" width="470" alt="The Petrova Line in Project Hail Mary and The Trinity Test in Oppenheimer"></p>

> **Try a rehearsal first.** Use **Next minute** with the same movie edition and streaming app. Keep your Mac awake and connected. Ads, buffering, and display processing can change when the picture appears.

## What you can fine-tune

| Feature | How it works |
| --- | --- |
| Scene library | Pin favorites, edit timestamps, and reuse scenes for another countdown. |
| Frame controls | Step through a paused movie when supported. If the player rounds to whole seconds, adjust the saved timestamp separately. |
| Timing monitor | See how far ahead or behind playback is in milliseconds and frames. Petrova labels estimates when the player clock stalls. |
| Corrections | A confirmed startup error over one frame can trigger one adjustment. You can request another fix while timing is reliable and enough time remains. |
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

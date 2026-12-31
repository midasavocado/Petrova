<div align="center">
  <img src="Docs/Icon.png" width="92" alt="">
  <h1>Petrova</h1>
  <p><strong>Pick a movie scene. Choose a time. Let your Apple TV count you in.</strong></p>
  <p>
    <a href="https://github.com/midasavocado/Petrova/releases/latest"><strong>Download for Mac</strong></a>
    &nbsp; · &nbsp; <a href="Docs/Guide.md">User guide</a>
    &nbsp; · &nbsp; <a href="#build-from-source">Build from source</a>
    &nbsp; · &nbsp; <a href="LICENSE">MIT</a>
  </p>
</div>

## Watch the clock hit 8:00

The screen goes black at 7:59:59. When the clock turns eight, the room lights up pink. This is the *Project Hail Mary* timing test that inspired Petrova.

<div align="center">
  <a href="Docs/Demo.mp4"><img src="Docs/Demo.gif" width="252" alt="A TV scene changes to pink as the Mac clock reaches 8 PM"></a>
  <br>
  <a href="Docs/Demo.mp4"><strong>Watch the 8-second demo with sound</strong></a>
</div>

## Time your own scene

Petrova runs on your Mac and controls the player on your Apple TV. The movie stays on the TV, in the streaming app you choose.

1. **Pair your Apple TV.** Select it in Petrova and enter the PIN shown on the TV. Ethernet works too.
2. **Save a scene.** Open the movie, pause at your moment, and choose **New Scene → Use this time**. Give it a name you’ll remember.
3. **Pick a wall-clock time.** Open the saved scene, choose **Next midnight** or enter your own time, then click **Schedule Playback**.

Petrova calculates when to press Play. If that moment has already passed, it tries to seek to the right point and join the countdown.

<p align="center"><img src="Docs/Preview.png" width="470" alt="Petrova’s My Scenes window with two saved scenes"></p>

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

## Install

[Download the latest release](https://github.com/midasavocado/Petrova/releases/latest), unzip it, and move **Petrova.app** to Applications. The v1.0.9 build targets Apple silicon and macOS 14 or later. Python is bundled.

This build is ad-hoc signed and has no Apple notarization. macOS may block it on first launch. You can also build locally using the steps below.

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

# Bazuca Mime

Shows and controls your Android phone on the Mac, from the menu bar. Bazuca Mime is a native macOS client for
the server of [scrcpy](https://github.com/Genymobile/scrcpy), the free and open-source screen mirroring tool by
Genymobile.

Bazuca Mime is an independent project. It is not affiliated with, endorsed or sponsored by Genymobile, the scrcpy
project, Google, Apple or any phone maker. See [Legal](#legal).

![Bazuca Mime: the phone's screen in a window on the Mac](screenshots/01-phone-window.webp)

## Features

- **Your phone in a window laid out like the iOS Simulator's.** A floating bar holds the window buttons, the phone's
  name and Android version, and Home, Recent Apps, Screenshot, Rotate and Settings buttons, above the phone.
- **Control it from the Mac.** Click and drag to touch, scroll, and type (accents included). Right-click is Back and
  middle-click is Home. ⌘C and ⌘V copy and paste between the Mac and the phone, and text copied on the phone lands on
  the Mac's clipboard.
- **The phone in its own frame**, found by its model (see [Device frames](#device-frames)), or the screen with rounded
  corners when there's no frame for it, with a soft shadow either way. Drag the frame or the bar to move the window,
  and the bottom-right corner to resize it. The green button fills the screen, and the frame turns when the phone does.
- **Settings** (the bar's sliders button): device frame, shadow, show touches, phone sound, phone screen off,
  keep phone awake, screenshots with or without the frame, and the bar always shown or only on hover. Each phone keeps
  its own. The frame is on by default, and its options only show for a phone there's a frame for. They apply at
  once, without closing the window (phone sound, keep phone awake and show touches reconnect for a moment).
- **Screenshots** at the phone's full resolution, saved to the Desktop.
- **Protected screens** (the fingerprint prompt, banking apps) are black in any mirror, because Android keeps them on
  the phone. The window says so over them. With Phone Screen Off, the phone's own screen lights up while they're shown
  (and for the lock screen and the fingerprint prompt, since the sensor is under the screen), then goes off again.
- **Liquid Glass** for the bar on macOS 26 and later.
- **Wireless debugging off when you're done.** In the menu bar menu, **Wireless Debugging › Turn Off When Mirroring
  Stops** and **Turn Off When Quitting** turn it off on the phone (Android 11 and later), so it doesn't stay listening
  on the network.

### Keyboard shortcuts

The **Phone** menu uses the iOS Simulator's shortcuts where it has them:

| Action           | Shortcut |
| ---------------- | -------- |
| Home             | ⇧⌘H      |
| Back             | ⌘B       |
| Recent Apps      | ⌃⇧⌘H     |
| Notifications    | ⌘N       |
| Volume Up / Down | ⌘↑ / ⌘↓  |
| Lock             | ⌘L       |
| Rotate           | ⌘→       |
| Screenshot       | ⌘S       |
| Phone Screen Off | ⌘O       |

## Requirements

- macOS 12 or later, Apple silicon or Intel (one universal app).
- An Android phone with **Developer options › Wireless debugging** turned on (Android 11 and later), or **USB
  debugging** with a cable. The first time, the app pairs the phone with this Mac: it shows a QR code that you scan
  in Wireless debugging › **Pair device with QR code**, or you type the code from **Pair device with pairing code**
  (also from **Pair a Phone…** in its menu). New to this? See [Setting up your phone](#setting-up-your-phone).
- [scrcpy](https://github.com/Genymobile/scrcpy). It isn't bundled with the app; see [Setting up scrcpy](#setting-up-scrcpy).

Phone sound needs Android 11 or later.

## Installing

Download `Bazuca-Mime.zip` from the [latest release](../../releases/latest), unzip it and move
**Bazuca Mime** to Applications.

Release builds are signed ad hoc, not notarized by Apple, so macOS asks before opening it the first time. Open it,
then go to **System Settings › Privacy & Security** and click **Open Anyway**. You can also
[build it yourself](#building-from-source).

When it opens, Bazuca Mime adds itself to the menu bar and starts at login. Turn that off in its menu
(**Start at Login**). Click the masks and choose **Start Mirroring**.

It updates itself: once a day it looks for a new release here and offers it (**Check for Updates…** in its menu looks
now). The update replaces the app where it is and opens it again.

### Setting up scrcpy

If scrcpy and adb from Homebrew are on your Mac, the app uses them:

```sh
brew install scrcpy
brew install --cask android-platform-tools
```

Otherwise the app offers to download the official scrcpy build from
[scrcpy's GitHub releases](https://github.com/Genymobile/scrcpy/releases) (about 13 MB, checked against the SHA-256
that scrcpy publishes) into `~/Library/Application Support/Bazuca Mime/scrcpy`. Its menu can then check for
updates. That download is scrcpy's own release, under scrcpy's license, and includes Google's `adb`.

You don't need Homebrew: without it, the app's download has everything it needs, adb included.

The app talks to scrcpy's server directly, and the server only accepts a client of its exact version, so the app
always uses the server that comes with your scrcpy.

#### Using adb for other things

The `adb` the app downloads is for the app: it isn't on your `PATH`, it changes when the app updates scrcpy, and it
goes when you uninstall the app. The app also runs its own adb server, on port 5041 rather than adb's usual 5037; over
Wi-Fi both get along, but over USB two adb servers can compete for the phone and interrupt mirroring.

To use adb in your own projects, install Google's
[Android SDK Platform-Tools](https://developer.android.com/tools/releases/platform-tools) (on their own, with Android
Studio, or with `brew install --cask android-platform-tools`). With scrcpy from Homebrew too, the app then uses that
same adb, and there's only one on your Mac.

### Setting up your phone

Bazuca Mime reaches the phone through Android's **Wireless debugging**, a setting for app developers that stays
hidden until you turn on **Developer options**. You set it up once:

1. **Turn on Developer options.** On the phone, open **Settings › About phone** and tap **Build number** seven
   times, until it says you're now a developer (it may ask for your PIN first). On Xiaomi phones, tap **OS version**
   (or **MIUI version**) instead. Other brands keep Build number elsewhere: Google lists where in
   [Configure on-device developer options](https://developer.android.com/studio/debug/dev-options#enable).
2. **Turn on Wireless debugging.** Open **Settings › System › Developer options** (on some phones, **Developer
   options** is right in **Settings**), turn on **Wireless debugging**, and allow it on your Wi-Fi network. The
   phone and the Mac need to be on the same Wi-Fi.
3. **Pair the phone with this Mac.** Click the masks in the menu bar and choose **Start Mirroring**: the first time,
   the app shows a QR code. On the phone, tap the words **Wireless debugging** (not its switch), then **Pair device
   with QR code**, and scan it. Or tap **Pair device with pairing code** and, in the app, **Use Pairing Code** to
   type the code the phone shows.

After that, mirroring starts whenever Wireless debugging is on. The phone turns it off when it changes Wi-Fi
network, and some phones after a while: turn it on again in Developer options, or add its tile to Quick Settings
(**Developer options › Quick settings developer tiles › Wireless debugging**).

With a cable instead: turn on **USB debugging** in Developer options, plug the phone in, and allow this Mac when the
phone asks.

## What it changes on your phone

While mirroring, and only for the options and commands you use, the app changes these Android settings:

| Setting          | Android setting                                  | While mirroring                         | Put back by                   |
| ---------------- | ------------------------------------------------ | --------------------------------------- | ----------------------------- |
| Keep Phone Awake | `stay_on_while_plugged_in`, `screen_off_timeout` | Awake on any charger; 10 min on battery | scrcpy's server, on the phone |
| Show Touches     | `show_touches`                                   | On                                      | scrcpy's server, on the phone |
| Rotate (⌘→)      | `accelerometer_rotation`, `user_rotation`        | Auto-rotate off, so the turn stays      | the app                       |

scrcpy's server puts its settings back on the phone itself when mirroring ends, even if the connection to the Mac
is lost first. The app also keeps each phone's own screen timeout, and puts it back before mirroring starts if a
session that ended badly left the 10 minutes there. It keeps the phone's own rotation settings in
`~/.config/mime` and puts them back when mirroring stops (or at the next start, if the phone went away first).

Phone Screen Off only turns the screen's power off; scrcpy's server turns it back on when mirroring ends. When you
wake the phone on the phone itself (its power button, a tap, a call), its screen stays on for you until the phone
sleeps or you use the window on the Mac again.

With the Wireless Debugging options on, the app turns off Wireless debugging after putting the settings back. Turn it
on again on the phone, in Developer options or its Quick Settings tile.

## Privacy

Bazuca Mime has no accounts, analytics or telemetry. What the phone shows goes from the phone to your Mac over
adb (USB, or your local network for Wireless debugging) and nowhere else.

The app connects to the internet only to:

- **Find and download scrcpy**, when you ask it to: `api.github.com` and `github.com` (scrcpy's releases).
- **Check for its own updates**, once a day and when you ask it to: `api.github.com` (this project's latest release),
  and `github.com` to download an update you choose to install.
- **Look up a frame for your phone**, the first time each phone model connects, sending only its name and model:
  `android.googlesource.com` for Google Pixel phones and `open-device-frame.vercel.app` for others.

Those services' own privacy policies apply to these requests.

macOS asks for **Local Network** access, which adb needs to reach the phone over Wi-Fi.

### Files it keeps

| Path                                               | What                                              |
| -------------------------------------------------- | ------------------------------------------------- |
| `~/.config/mime/config`                            | Settings, the app's and each phone's (plain text) |
| `~/.config/mime/`                                  | Each phone's own screen timeout and rotation      |
| `~/Library/Logs/mime.log`                          | Log                                               |
| `~/Library/Application Support/Bazuca Mime/`       | Downloaded scrcpy, cached phone frames            |
| `~/Library/LaunchAgents/com.bazucasoft.mime.plist` | Start at login (macOS 12, unsigned builds)        |

### Uninstalling

Quit the app from its menu, then:

```sh
"/Applications/Bazuca Mime.app/Contents/MacOS/Bazuca Mime" uninstall   # removes start at login
rm -rf "/Applications/Bazuca Mime.app" ~/.config/mime ~/Library/Logs/mime.log \
       "$HOME/Library/Application Support/Bazuca Mime"
```

To unpair the phone too, tap this Mac in **Wireless debugging › Paired devices** on the phone and choose **Forget**.

## How it works

Bazuca Mime is its own client for scrcpy's server. It pushes the server to the phone with adb and starts it,
then reads three sockets through an adb tunnel:

- **video**: H.264, decoded in hardware by VideoToolbox through `AVSampleBufferDisplayLayer`;
- **audio**: raw PCM, played with `AVAudioEngine`;
- **control**: touches and keys one way (scrcpy's control protocol), the phone's clipboard the other.

It runs its own adb server on a port of its own (5041), so macOS's Local Network permission follows the app. Once a
second while mirroring it also asks the phone (with `dumpsys`) whether it's asleep, locked or showing a protected
screen, to say so over the black picture and to light the phone's screen when it's needed.

## Building from source

Requires Xcode (the command line tools alone lack `actool`, used for the icon). The first build also fetches
[Bazuca Kit](https://github.com/BazucaSoft/bazuca-kit) with Swift Package Manager: the updater shared by the Bazuca
Soft apps (MIT, by the same author).

```sh
make            # builds and installs /Applications/Bazuca Mime.app, and starts it
make zip        # builds Bazuca-Mime.zip for a release instead
```

Builds are signed ad hoc by default. To sign with your own certificate, put `SIGN = Apple Development` in a
`local.mk` file next to the Makefile (it isn't committed); see the Makefile for more.

### Project layout

```
Sources/
  App/         entry point, start at login, updates, settings file, menu bar, settings popover, setup window
  Mirroring/   the scrcpy session: sockets, control messages, video and audio, the phone's screen state
  Window/      the phone window: toolbar, phone view, keyboard mapping, device frames
  Scrcpy/      finding and downloading scrcpy, adb, pairing a phone, phone settings
Resources/     Info.plist, the menu bar icon and the app icon
```

Contributions are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md).

## Legal

### License

Bazuca Mime is released under the [MIT License](LICENSE). © 2026 Francisco Pedroso (Bazuca Soft).

It is provided "as is", without warranty of any kind. It uses Android's developer tools (adb, USB or Wireless
debugging) and changes some of the phone's settings while it runs, as described above; use it at your own risk.

### scrcpy

Bazuca Mime works with [scrcpy](https://github.com/Genymobile/scrcpy), © 2018 Genymobile, © 2018–2026 Romain
Vimont, licensed under the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0).

- This repository and the app contain **no scrcpy code**. The app implements the client side of scrcpy's protocol
  (as documented in scrcpy's `doc/develop.md`) in its own Swift code.
- The app does **not redistribute scrcpy**. It uses a copy you installed (for example with Homebrew), or, when you ask
  it to, downloads the official release from scrcpy's GitHub page to your Mac. That copy stays under scrcpy's license,
  and its license file comes with it.
- scrcpy's server runs on your phone during mirroring; the app pushes it there from your copy of scrcpy.

### adb

`adb` is part of Google's Android SDK Platform-Tools. The app runs the copy that comes with your scrcpy or Homebrew
installation and doesn't redistribute it. Its use is subject to Google's terms for the Android SDK.

### Device frames

**Phone frames are not part of this repository and are not shipped with the app.** The first time you connect a
phone, the app downloads the frame for its model, if there's one, and keeps it on your Mac
(`~/Library/Application Support/Bazuca Mime/frames`) only to draw it around the mirror:

- **Google Pixel phones:** the device art of Android Studio's emulator, from Android Studio's open-source repository
  in AOSP ([`platform/tools/adt/idea`, `artwork/resources/device-art-resources`](https://android.googlesource.com/platform/tools/adt/idea/+/refs/heads/mirror-goog-studio-main/artwork/resources/device-art-resources/)).
  AOSP is mostly under the Apache License 2.0; the repository doesn't state a separate license for these images.
- **Other phones:** [Open Device Frame](https://open-device-frame.vercel.app) by Sina Karimi
  ([GitHub](https://github.com/SinaKarimi7/open-device-frame)), a project under the MIT License that describes its
  frames as community-created illustrations, not manufacturer photography. It doesn't state a separate license for
  the images.

The designs of the phones these frames show, and their names, belong to their makers. Bazuca Mime uses the frames
only to show your own phone on your own Mac, as these projects make them available; it doesn't claim any rights in
them. Screenshots saved with the frame contain it: if you publish them, that's your use of the frame. Turn off
**Device Frame**, or **Screenshots with Frame**, to leave frames out.

If you hold rights in a frame and want it no longer used, please [open an issue](../../issues).

### Trademarks

Android, Google Pixel and Android Studio are trademarks of Google LLC. Apple, Mac, macOS and Xcode are trademarks of
Apple Inc., registered in the U.S. and other countries. All other product names, phone names and brands, including
scrcpy and Genymobile, belong to their respective owners. They are used here only to say what the app works with,
which doesn't imply any affiliation or endorsement.

### Third-party notices

See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

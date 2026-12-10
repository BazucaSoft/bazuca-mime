# Third-party notices

Bazuca Mime's own code is under the [MIT License](LICENSE). The app also includes
[Bazuca Kit](https://github.com/BazucaSoft/bazuca-kit), the code the Bazuca Soft apps share (its updater), by the
same author and under the same license. The repository and the app bundle contain no third-party code or assets: no
libraries, no frameworks other than Apple's, no fonts, no device frames. The icons in the interface are SF Symbols,
drawn by macOS.

The app works with the software and content below, which it doesn't include. Each stays under its own license and
terms, and comes from its own source to your Mac.

## scrcpy

- Project: <https://github.com/Genymobile/scrcpy>
- Copyright © 2018 Genymobile, © 2018–2026 Romain Vimont
- License: [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0)
- How the app uses it: it uses scrcpy's server (`scrcpy-server`), pushed to the phone and run there during mirroring,
  from a copy of scrcpy you installed or that the app downloaded at your request from scrcpy's official GitHub
  releases, checked against the SHA-256 checksums published with them. The app implements the client side of
  scrcpy's protocol in its own code.

## Android SDK Platform-Tools (adb)

- Project: <https://developer.android.com/tools/releases/platform-tools>
- Copyright © Google LLC and the Android Open Source Project
- Terms: Google's terms for the Android SDK, and the open-source licenses of its components
- How the app uses it: it runs `adb` from your Homebrew installation or from the scrcpy release, to reach the phone.

## Device frames

Downloaded at runtime for the connected phone only, kept in
`~/Library/Application Support/Bazuca Mime/frames`, and shown only around the mirror (and in screenshots taken
with **Screenshots with Frame** on).

### Android Studio device art (Google Pixel phones)

- Source: <https://android.googlesource.com/platform/tools/adt/idea/+/refs/heads/mirror-goog-studio-main/artwork/resources/device-art-resources/>
- Copyright © Google LLC / the Android Open Source Project
- License: AOSP is mostly under the Apache License 2.0. The repository has no separate license statement for these
  images.

### Open Device Frame (other phones)

- Project: <https://open-device-frame.vercel.app>, <https://github.com/SinaKarimi7/open-device-frame>
- Copyright © 2026 Sina Karimi
- License: the project is under the MIT License. It describes its frames as community-created illustrations, not
  manufacturer photography, and states no separate license for the images.

The phones shown in these frames, their designs and their names belong to their makers.

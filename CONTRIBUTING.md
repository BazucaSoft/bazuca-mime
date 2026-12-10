# Contributing

Thanks for helping. Bug reports, fixes and frames for more phones (through
[Open Device Frame](https://github.com/SinaKarimi7/open-device-frame)) are all welcome.

## Reporting a bug

Please include:

- your Mac's macOS version, and Apple silicon or Intel;
- the phone's model and Android version;
- the scrcpy version (Homebrew's, or the one the app downloaded);
- USB or Wireless debugging;
- the relevant part of `~/Library/Logs/mime.log` (it names your phone's model; remove anything you'd rather not
  share).

## Building

Xcode and `make`; see [Building from source](README.md#building-from-source). `make` replaces the copy in
/Applications and restarts it.

## Code

- Plain Swift and AppKit, built by the Makefile with Swift Package Manager (no Xcode project). The one dependency is
  Bazuca Kit, for updates; its design system isn't used here.
- One main type per file, named after it, in the folder for its part of the app (see the README's project layout).
- Comments say why, in plain words, as the existing code does.
- The app must keep working on macOS 12: check newer APIs with `#available`.
- The scrcpy protocol follows scrcpy's version exactly: when it changes, update `ControlMessage.swift`,
  `MirrorSession.swift` and the version noted in them together.
- Don't add third-party code or assets (frames, images, fonts) to the repository; see
  [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

By contributing, you agree that your contribution is released under the project's [MIT License](LICENSE).

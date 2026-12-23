# GIFMaster

<img src="Resources/AppIcon.png" width="120" alt="GIFMaster icon">

**Create and edit GIFs, frame by frame, on your Mac.** GIFMaster is a native macOS editor with drawing tools and optional AI-assisted animation.

English · [繁體中文](README.zh-Hant.md)

## Download

Download the latest `GIFMaster-macOS.zip` from [GitHub Releases](https://github.com/diablodororo/GIFMaster/releases/latest). Unzip it, then move **GIFMaster.app** into Applications.

- macOS 14 or newer
- Universal app for Apple Silicon and Intel Mac
- English and Traditional Chinese
- The release is ad-hoc signed, without a Developer ID certificate or Apple notarization.

### First launch on macOS

Because GIFMaster is not notarized, Gatekeeper may block the first launch. Only proceed if you trust the official release and have verified that the download is intact.

1. Download `GIFMaster-macOS.zip` and `SHA256SUMS.txt` from the same [GitHub release](https://github.com/diablodororo/GIFMaster/releases/latest). To check the download, run `shasum -a 256 ~/Downloads/GIFMaster-macOS.zip` in Terminal (adjust the path if necessary) and compare its output with the checksum file.
2. Unzip the archive, drag **GIFMaster.app** into Applications, and double-click it.
3. If macOS reports that the developer or app cannot be verified, dismiss the warning. Consult [Apple's guidance on opening non-notarized apps](https://support.apple.com/en-us/102445). If you have confirmed the source and integrity and choose to continue despite the risk, go to **System Settings → Privacy & Security → Security**, find the GIFMaster warning, and select **Open Anyway**.
4. Review the confirmation, authenticate if requested, and open the app. macOS saves an exception for this app; subsequent launches should work normally.

The button may be unavailable on a managed Mac or disappear after a period of time. If it is missing, try opening the app again or contact your administrator. Do not disable Gatekeeper globally. If macOS reports malware, damage, or tampering, stop and contact the developer rather than overriding the warning. A matching checksum confirms file integrity against the published checksum, not the absence of malware.

## Features

| | What you can do |
|---|---|
| Frame editing | Import a GIF or multiple images, reorder frames by dragging, duplicate, delete, reverse, and preview the animation. |
| Playback and export | Set each frame's delay or a fixed FPS, resize the output, preserve aspect ratio, control loop count, and export GIF or individual/multiple PNG frames. |
| Drawing and text | Draw freehand strokes or straight lines, add editable text, and use onion skinning to create flipbook-style animation. |
| AI in-between | Insert a blank frame and generate an intermediate pose from the two neighboring frames. |
| AI redraw | Turn a sketch or existing image into a finished frame, optionally referencing the previous frame for style. |
| Batch AI | Generate selected or all eligible frames automatically in timeline order. Stop, resume unfinished frames, review, and apply selected results together. |
| Projects | Save editable `.gifmaster` projects with image data, drawing objects, and animation settings. |

## Getting started

1. Launch GIFMaster. Open a GIF, add images, or create a drawing canvas.
2. Select, edit, and reorder frames in the timeline. Use Command or Shift to select multiple frames.
3. Set timing, output dimensions, and looping in Animation Settings.
4. Preview, then choose **Export GIF** or **Export PNG**. Save the project with Command-S if you want to continue editing.

### Optional AI generation

1. Open **GIFMaster → Settings** and enter your own API key for OpenAI or Google Gemini.
2. Select an image or drawing frame for **AI Redraw**, or insert a blank between two filled frames for **AI In-between**.
3. Choose a model and optionally add instructions. Use **Batch AI** to queue several eligible frames.
4. Review candidates before applying them. Unapplied results do not modify the project; applying results can be undone.

API requests send the selected reference images and instructions to the chosen provider. Keys are stored in the macOS Keychain, not in project files. AI requests may incur separate usage charges; stopping a request may still incur a charge. Model access is subject to your provider account. AI output, consistent style, and transparency are not guaranteed. The local editing features require no API key.

### Language

The interface follows the Mac's app language by default. In **GIFMaster → Settings → Interface Language**, select English, Traditional Chinese, or System Default, then quit and reopen GIFMaster. System dialogs and menus follow macOS's own app language settings.

## Build from source

Requires macOS and an Xcode/Swift 6 toolchain.

```sh
swift test
./scripts/build.sh
open "dist/GIFMaster Dev.app"
```

Each build replaces the same GIFMaster Dev app. Its preferences and AI keys are separate from GIFMaster. To create a Universal archive at `dist/GIFMaster-macOS.zip` without installing it, run the following command.

```sh
./scripts/build.sh release
```

Built with SwiftUI, AppKit, Core Graphics, and ImageIO; no third-party runtime dependencies.

See the [product specification](SPEC.md) and [development and verification notes](docs/DEVELOPMENT.md) for detailed behavior, test coverage, and current limitations.

# HuaiNian

HuaiNian (怀念, "to fondly remember" in Chinese) is a personal AR photo album for iPhone. You save a photograph with a GIF. Later, when you point the camera at the printed photo, the GIF plays on top of the print and stays attached to it as you move.

## What's in the app

- **Home**: greeting, a large Scan button, recently added memories, and a sample memory to try.
- **Scan**: full-screen AR camera. It uses `ARImageTrackingConfiguration` and `ARImageAnchor`, and draws the GIF on a SceneKit plane pinned to the photo. When tracking drops, playback pauses and later resumes from the same frame instead of restarting. If a rectangular photo stays in view but isn't registered, Vision detects it, crops it flat and offers to save it as a new memory.
- **Memories**: a gallery grouped by year and month of the original capture date, newest first, with title search and a date filter. Each memory has a detail page for editing, replacing the GIF, deleting with confirmation, and scanning only that memory.
- **Add Memory**: choose a photo from Photos, the camera or Files, and a GIF from Photos or Files. The capture date comes from EXIF `DateTimeOriginal`, or from the Photos library creation date if EXIF has none. If neither exists the memory shows "Date Unknown". The import date is never used. You also set the printed width (4R, 5R, A5 and A4 presets), and the app checks with ARKit whether the photo has enough detail to track.

Everything is stored on the device in `Application Support/Memories/<id>/`, with SwiftData holding the records. No account and no internet connection are needed.

## Your own AI (HuaiNian AI Server)

HuaiNian can turn a still photo into a short moving clip with your own AI, running on your Windows laptop. The model is LTX-Video, an open-source image-to-video model from Lightricks, run through Hugging Face diffusers. Nothing goes to an outside AI company.

1. Download `HuaiNian-AI-Server.exe` from the `server-latest` release and run it. If Windows SmartScreen warns, choose More info > Run anyway.
2. The first run sets itself up. With an NVIDIA graphics card it downloads PyTorch and the model (several GB), which takes a while. Without one, it uses a gentle zoom effect instead of AI.
3. A browser page opens with a QR code. In the app, open AI Studio and tap Scan pairing code.
4. In Add Memory or Edit, tap Create with AI, type what should happen, and wait. The clip is saved with the memory like any other animation.

The tray icon (bottom right of the taskbar) has Start, Stop, Pair a phone, Start with Windows (on by default), Share over internet and Quit.

**Using it away from home.** Phones on the same Wi-Fi connect directly. For phones anywhere else, install Tailscale on the laptop, sign in, then choose Share over internet in the tray menu. It uses Tailscale Funnel to give the server a fixed https address. Pair phones again afterwards. The laptop must be on and awake for anyone to create videos, but scanning memories never needs the laptop.

Server files live in `%LOCALAPPDATA%\HuaiNian` (runtime, models, logs, pairing code).

## Project layout

```
project.yml                 XcodeGen spec (generates HuaiNian.xcodeproj)
server/                     HuaiNian AI Server (Python) and Windows tray launcher
.github/workflows/build.yml GitHub Actions: builds an unsigned .ipa on macOS
HuaiNian/App                  App entry, tab bar
HuaiNian/Model                SwiftData Memory model
HuaiNian/Services             File storage, GIF decoding, EXIF dates, sample memory
HuaiNian/AR                   Reference images, AR session engine, overlay player, scan screen
HuaiNian/Views                Home, gallery, detail, add, edit, shared components
HuaiNian/Resources            Asset catalog, sample photo and GIF
```

## Building

You need macOS with Xcode 15 or later. iOS 17 or later is required (SwiftData).

On a Mac:

```
brew install xcodegen
xcodegen generate
open HuaiNian.xcodeproj
```

Select your iPhone, set your Team under Signing & Capabilities, then press Run.

Without a Mac: push this folder to a GitHub repository. The included workflow builds `HuaiNian-unsigned.ipa` on a macOS runner and attaches it as a build artifact. On Windows, install the IPA with Sideloadly using your Apple ID. A free Apple ID gives a 7-day certificate. You also need to turn on Developer Mode on the iPhone (Settings > Privacy & Security).

## Trying the sample

1. Tap "Try the sample memory" on Home.
2. Open the memory and use Share > Print, or print the original drawing on A4 paper in landscape.
3. Tap "Scan this memory" and point the camera at the print.

The sample is a light grey line drawing, which gives ARKit fewer features to track than a photo. HuaiNian retries such images with a contrast boost. Recognition works best with a sharp print, even lighting, and the whole picture in view.

## Known limits

- ARKit tracks a limited number of images at once. Large collections are scanned in batches of 40 that rotate every 5 seconds. Opening the scanner from a memory's page checks only that memory, which is the fastest option.
- AR scanning has to be tested on a real iPhone. The simulator has no camera.
- Transparent GIFs keep their transparency in AR.

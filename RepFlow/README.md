# RepFlow

RepFlow is a native SwiftUI iPhone workout planner/player targeting iOS 17+. It is offline-first and stores SwiftData records and imported videos in the app container.

## Open/build

Open `RepFlow.xcodeproj` on a Mac with Xcode 15 or later. For a device build and unsigned IPA, run:

```sh
./build-unsigned-ipa.sh
```

The script places `build/RepFlow-unsigned.ipa` beside the project. It does not sign the app. You must transfer the IPA to the iPhone and import it using the LiveContainer version and workflow supported by your device. This project has not been compiled on macOS or tested in LiveContainer from this environment; compatibility and installation are unverified.

## GitHub Actions build

The repository workflow at `.github/workflows/ios-ipa.yml` runs on a GitHub-hosted macOS runner for pushes to `main` or a manual Actions dispatch. It builds the iOS device target without signing, packages `RepFlow-unsigned.ipa`, and uploads it as the `RepFlow-unsigned-IPA` artifact for 30 days. It requires no Apple signing secrets. After a successful run, open the workflow run in the repository's Actions tab and download the artifact archive.

## Implemented

- Weekly routine schedule, rest days, editing, duplication and per-routine exercise targets.
- Reusable exercise records, rep/timer types, and local SwiftData persistence.
- Pasted text, text-file and screenshot OCR routine importing with editable preview.
- Photos/Files video selection, copying selected clips into `Application Support/RepFlow/Videos`, and muted looping playback.
- Sequential set progression, rest countdowns, manual timer controls, skip/previous controls, and workout history.
- On-device settings and JSON backup/restore for routines, exercises, session history, settings, and copied video bytes.

## Known gaps

- Backups store video bytes as base64 inside JSON and can become very large. Restore currently adds records rather than replacing existing data.
- Circuit mode, interrupted-session resume, progress statistics beyond basic counts, notifications, and LiveContainer-specific testing remain unfinished.
- Photos picker and sandbox persistence need a real-device check. LiveContainer may differ in file-provider/Photos permission and container persistence behaviour.
- No IPA is included until the Xcode build script is run on macOS.

## Suggested device verification

1. Build the device IPA on macOS and import it in LiveContainer.
2. Add a routine, quit/relaunch, and confirm SwiftData persistence.
3. Import one video from Photos and one from Files, remove their originals, and confirm playback still loops.
4. Run rep and timed exercises through sets/rest, background/foreground the app during a timer, and inspect History.
5. Treat each result as unverified until exercised on the target iOS/LiveContainer versions.

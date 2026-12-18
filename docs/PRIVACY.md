# Privacy and local data

[English](PRIVACY.md) · [简体中文](PRIVACY.zh-CN.md) · [Project](../README.md)

Oralo saves your work on your device. **Oralo does not upload scripts or microphone audio to a developer-operated server.** There is no Oralo account system, advertising SDK or analytics SDK in the app. The table describes iPhone and iPad. Mac differences are covered below.

## Optional iCloud sync in 1.1

Oralo 1.0 stores scripts separately on each device. In 1.1, sync is off by default. If you enable it, the app merges local scripts with your private CloudKit library. Devices using the same Apple Account with sync enabled share titles, original drafts, current text, pronunciation hints, pause marks, language and revision metadata. Reading preferences, session history and snapshots stay local. Read aloud uses a system voice without turning on the microphone or speech recognition.

Turning off sync keeps both local and cloud copies. Clearing local data turns off sync first and removes unsynced work from this device. Existing cloud copies may download again when you re-enable sync. Deleting a script while sync is on removes it from iCloud and removes related records on each syncing device. The separate bulk action in iCloud settings applies to all synced scripts. A deletion marker without the script text may remain. Conflicting offline edits may survive as separate copies.

[Privacy policy](https://oralo.fun/privacy/?lang=en) · [Sync controls](../oralo-ios/Packages/OraloCore/Sources/OraloServices/CloudSyncSection.swift) · [Sync record](../oralo-ios/Packages/OraloCore/Sources/OraloCore/ScriptSyncRecord.swift)

| Data | Handling |
| --- | --- |
| Scripts and reading hints | Stored in the app's local files, including archive recovery copies. |
| Rehearsal / presentation records | Local timing, cue events, manual pronunciation-review decisions and snapshots of the corresponding text and hints. |
| Microphone audio | Processed in memory through Apple on-device speech APIs. Oralo does not write audio recordings. |
| Recognition text | Used in memory for following and conservative rehearsal observations; not saved as a full transcript in session records. |
| PiP frames | Rendered locally in memory. No camera capture, video recording file, frame upload or network video call is created. |
| Floating reading state | Script identity, revision, reading position and preferences are stored locally. Fixed pace does not use the microphone; voice mode starts only after an explicit action. |
| Diagnostics | Performance counters, device/system details and event metadata. Reports exclude manuscript text and transcripts. Sharing requires a user action. |

## Network and system boundaries

On-device recognition requires a supported device, language and installed system model. Oralo does not fall back to cloud recognition when that path is unavailable. Apple system model or voice downloads may require a connection.

Users can select a file from a cloud provider in the system file picker, export/share through another app, or open the GitHub source link. Those user-chosen services can have their own network and data-handling behavior. The public website and its forms are separate from the iOS app; consult the website's [privacy page](https://oralo.fun/privacy/) when using them.

App data is not excluded from system device backups. Device backup settings and recovery from a system backup are controlled outside Oralo.

## What deletion removes

- Deleting a script or session removes the applicable data from both the current archive and recovery copies. Associated floating state is stopped and cleared when its script is deleted.
- Interrupted deletion is completed before ordinary loading resumes. Stale editor/recorder writes cannot reintroduce removed records.
- Shared snapshots remain while retained records still reference them.
- **Clear rehearsal history** preserves presentation records and the snapshots they reference.
- **Delete all local data** clears app-managed scripts, pronunciation notes, records, snapshots, recovery copies and preferences.
- None of these actions erases system device backups or copies already exported to another location.

## macOS

CloudKit-enabled Mac builds offer the same optional script sync. The GitHub preview uses a separate local library and has no iCloud access. Preferences and session records stay in its local sandbox. Audio and recognition results are processed in memory. Deleting app data leaves exported files and system backups intact.

The floating prompt is an AppKit window, with no camera capture, screen capture or network video call. Meeting software can capture it when sharing the whole desktop. Oralo itself does not request camera, screen-recording or Accessibility access for prompting. On-device model downloads require the user's explicit action. The Settings support-information action copies version, OS, recognition mode and language, without script contents.

Inspect the [Mac speech code](../oralo-macos/OraloMac/Speech/), [local library](../oralo-macos/OraloMac/Library/MacLibrary.swift), [rehearsal storage](../oralo-macos/OraloMac/Rehearsal/RehearsalStore.swift) and [privacy manifest](../oralo-macos/OraloMac/Resources/PrivacyInfo.xcprivacy).

## Inspect the implementation

[Speech capture and recognition](../oralo-ios/Oralo/Speech/) · [Script repository](../oralo-ios/Packages/OraloCore/Sources/OraloCore/ScriptLibraryRepository.swift) · [Session repository](../oralo-ios/Packages/OraloCore/Sources/OraloCore/RehearsalRepository.swift) · [Deletion coordination](../oralo-ios/Packages/OraloCore/Sources/OraloCore/LocalDataRemoval.swift) · [Privacy manifest](../oralo-ios/Oralo/PrivacyInfo.xcprivacy)

Use non-private sample scripts for public issue reports, and review anything you choose to share. For help, visit [support](https://oralo.fun/support/).

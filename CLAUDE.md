# Murmur

Personal macOS menu bar dictation app (a Superwhisper replacement). Speech streams to
Deepgram, finished chunks get cleaned up by Claude while still speaking, and the result is
pasted where the user is when they stop. The user does not read or write code here: Claude
owns architecture, quality and maintenance.

**Windows version:** in [`windows/`](windows), built per [`docs/windows-plan.md`](docs/windows-plan.md)
(all four phases written, being tested on the laptop). See "Windows" below.

## Behaviour

- **Dictation key** (`Settings.hotkey`, right Shift by default on both apps: every keyboard has one)
  hold = push to talk, release stops. **key + space** (while held) locks recording; the next press stops it. The space
  is swallowed, never typed. Any single key can be recorded in Shortcut & Overlay (`HotkeyRecorder`:
  a modifier counts on release, a combination is rejected, Escape cancels, space can't be it). The
  chosen key is taken over completely: its events are swallowed and, for a modifier, its flag is
  stripped from other keys while held. fn is the exception (not swallowed: fn + arrows, F-keys).
  The event tap runs on its own thread and only decides what to swallow; the work happens later on
  the main actor. macOS lets a key through when a tap answers too slowly, so a busy main thread used
  to type the dictation key (a stray `^`).
- An unlocked press shorter than `AppConstants.Hotkey.minimumHold` is discarded, and so is
  an unlocked recording where another key is pressed with the dictation key.
- While recording, the user can click around, switch apps, use Mission Control: nothing is
  tied to the app that was focused at start. The overlay never takes focus.
- On stop: if a text input is focused *at that moment*, paste into it (clipboard restored
  afterwards). Otherwise leave the text on the clipboard and post a notification saying so.
  Text is never lost: after pasting, the field's character count is compared
  (`TextInputRule.didPasteLand`); if it didn't change, the text stays on the clipboard too.
- Chromium apps (Chrome, Electron) hide web content from accessibility until asked, so a
  focused page input reads as "no input" (system-wide focus returns -25212). When the first
  check fails, `TextInserter` sets `AXManualAccessibility` (Electron) and
  `AXEnhancedUserInterface` (Chrome) on the front app, waits `Paste.accessibilityWarmupDelay`
  and asks the app element for its focus. Chrome returns -25205/-25208 for these setters even
  though they work, so the result is logged, never trusted. Chrome keeps it on until it quits.

## Decisions (keep in sync, no aspirational rules)

- **Swift 6 + SwiftUI/AppKit, macOS 26+ only.** Swift Package, no Xcode project.
- **Speech-to-text: Deepgram streaming** (WebSocket). The Claude API takes no audio.
- **Language: English or German** (`Settings.language`, English by default), picked in the menu
  bar / tray and the Audio pane. One Deepgram language per dictation (`en` / `de`, no mixed mode);
  vocabulary keyterms work for both. The cleanup prompt is language-neutral (keeps the spoken
  language, formal = polished text in that language, casual stays all lowercase).
- **Cleanup on the Mac runs on the Claude subscription first** (`Settings.isSubscriptionEnabled`, on by
  default, toggle in Cleanup): `claude-opus-5-6`, effort `low`, through the `claude` command
  (`SubscriptionCleaner` -> `ClaudeProcess`, format in `ClaudeCommand`, numbers in
  `AppConstants.Subscription`). Since 2026-12-29, because dictation ate the API credit. One process per
  chunk, started ahead (a cold start costs about 0.35 s more), the spare one closed when the dictation
  ends, so nothing idles. Any failure (usage limit, signed out, over `Subscription.timeout`) sends the
  rest of that dictation to the API below, then raw text as before. Measured: 1.57 s median against
  1.50 s for the API, about $0.0125 of API value per chunk, at most about 3.5% of the weekly limit at
  320 chunks a day. The command runs with no tools, no user settings or hooks and a bare environment,
  in an empty folder. The dictated text goes in over stdin, never as an argument (`ps` shows those).
  Free mode and hero editing use the same path. Windows stays on the API.
- **Cleanup through the API (Windows, and the Mac's backup): `claude-sonnet-5-6`, effort `low`**, `fallbacks: "default"`, via the Messages API
  over `URLSession` (no official Swift SDK). Paid from the Max plan's included API credit.
  Was `claude-opus-5-5` until 2026-12-29. Compared on 78 real dictation pieces: Sonnet stayed
  closest to Opus (2 to 3% of words differ) for about 43% less, while Haiku 5.5 left many misheard
  words in. The model is set only in `shared/config.json`; its display name is in `CleanupPane`.
  Flow: `DeepgramStream.results` -> `CleanupSession` -> `Chunker` closes chunks at pauses
  (40+ words) or at 150 -> a closed chunk waits for the next segment, then one `ClaudeCleaner`
  request per chunk with `<previous>` and `<next>` context (so sentences split at a chunk edge
  still join up), in parallel while speaking ->
  `TranscriptAssembler` joins in order. After stop, at most `Cleanup.finishTimeout` is waited;
  any chunk not cleaned by then (or failed/refused) is pasted raw. Speech is never lost.
  Toggle: `Settings.isCleanupEnabled`. Timing per request is logged (`category == "cleanup"`).
  `Settings.cleanup` (`CleanupOptions`): three fix toggles + style casual/normal/formal; the
  system prompt is built from it by `CleanupPrompt.system(for:)`. Nothing to do (all fixes off,
  normal style) means no Claude call at all.
- **Screen context** (`Settings.isScreenContextEnabled`, on by default, toggle in Vocabulary): on
  key down the front window's text is read through accessibility (`ScreenReader`; Windows: UI
  Automation), passwords skipped, capped by `screen.maxElements` and `screen.readTimeoutSeconds`.
  The mic starts at once; Deepgram connects only after the read (its audio waits in the stream), so
  `ScreenContext` names (domains, mixed case, acronyms, capitalized words: on the Mac those the
  system dictionary doesn't know, on Windows English mid-sentence only) join the vocabulary as key
  terms. The text's end (capped) goes to Claude as `<screen>` with each chunk. Never logged (counts
  and ms only), never in history. Chromium apps show page text only after `TextInserter` switched
  their accessibility on (the first paste there).
- **Mic capture: an input-only HAL unit (`AudioCapture`), not `AVAudioEngine`.** The engine opens
  the system default input first and binds the default output; with AirPods connected (macOS
  makes them the default input) that flipped them into headset mode and broke music playback,
  even with another mic picked. The unit gets the chosen mic (or the default) before it starts,
  output disabled.
- **Open at login:** `SMAppService.mainApp` (`LoginItem`), toggled from the menu bar and Keys &
  Permissions. macOS holds the state (the user can change it in Login Items), never `Settings`.
  Off by default. It points at `build/Murmur.app`, which `bundle.sh` rebuilds at the same path.
- **Signing** (`scripts/bundle.sh`): Apple Development cert if present, else the self-signed
  "Murmur Local Signing", else ad hoc. With the self-signed cert, Keychain re-asks after every
  build (partition is the binary's cdhash); an Apple Development cert (team id) fixes that.
- **No third-party Swift dependencies.** Apple frameworks only.
- API keys live in the Keychain, never in UserDefaults, files or logs.
- Overlay pill position: any cell of a 3x3 grid (`OverlayPosition`), default bottom center.
  Black dynamic-island style pill; 1pt edge (0.5pt vanishes on 1x displays).
- **App window** (`MainWindow`, a `Window` scene, suppressed at launch): sidebar panes Home
  (stats), History, Vocabulary, Cleanup, Audio, Shortcut & Overlay, Keys & Permissions. Opened
  from the menu bar ("Open Murmur…"). While open the app is `.regular` (Dock, ⌘-Tab), back to
  `.accessory` when closed. There is no separate Settings window.
- **History: SwiftData**, `DictationRecord` in Application Support/<bundle id>/history.store,
  written by `HistoryStore`, read in views with `@Query`. Falls back to an in-memory store if the
  file can't open (dictation must never break). `Settings.isHistoryEnabled` off keeps counts
  only, no text. Dashboard numbers come from `DictationStats` (Core, tested) in the local calendar.
- **Stats sync (optional): the user's Neon database**, via Neon's HTTPS SQL endpoint
  (`POST https://<host>/sql`, `Neon-Connection-String` header; format from Neon's driver source),
  no Postgres driver. Table `murmur_dictations` (id, device, dictated_at, word_count,
  speaking_seconds), created by the app. **Numbers only, never text** (the vocabulary below is the
  one exception, no transcript or screen text ever goes up here). The database URL lives only
  in the Keychain (`neon-database-url`), never in the repo or logs. Each record gets its
  `syncID` on first upload (never a migration default) and inserts are `on conflict do nothing`,
  so retries can't double-count. `StatsSyncController` uploads after each dictation and at launch,
  fetches when Home opens; no polling. Home shows all devices when synced, else this Mac only.
  The Windows app uses the same table (see `docs/windows-plan.md`).
- **Vocabulary sync** (same database, no extra setup): table `murmur_vocabulary` (term_key =
  `lower(term)` computed in Postgres, term, is_removed, changed_at). A removed term stays as a marker,
  so a removal reaches devices that were offline. `Settings.syncedVocabulary` is the list as of the
  last sync; a sync pushes the difference (removals first, so a case change survives), fetches, and
  takes the shared list (`VocabularySync`, Core, tested). An empty table is seeded with the syncing
  device's list; a device that never synced adopts the table. An edit made during a sync is kept and
  synced right after. `VocabularySyncController` runs at launch, when Vocabulary opens, after each
  edit and each dictation, and on Test Connection; no polling.
- **Cleanup answers in `<cleaned>` tags** (`AnthropicMessages.cleanedText`, `CleanupResponse` on Windows):
  the model sometimes thinks out loud in its answer, and that got pasted once (2026-12-25). Only the
  last tagged text counts; an answer without tags keeps the raw text.
- **Hero editor handoff (Mac only)**: a dictation started while the front window's title begins with
  "Edit hero: " (`EditHandoff`, the edit page of Ben's pipeline board in the websites repo) isn't
  pasted. `EditPage` sends it to the board (`/api/edit/voice`) with the time of day of every word
  (Deepgram's word times plus when the first audio block began), so the board can match it with what
  was selected or moved at that moment. **The one place dictated text leaves for anything but
  Deepgram and Claude.** Needs `hero-edit-secret` in the Keychain; without it, or when the board
  doesn't answer, the text is pasted as always. The page is looked up when the dictation starts, so
  switching windows while talking doesn't matter. F19 (listening) and F20 (delivered) go to the
  browser's process as a signal, so the page never polls. **The page starts the dictation itself**:
  once ready it calls `http://127.0.0.1:47831/dictate/<hero>` (`EditStartListener`, loopback only), and
  Murmur records locked until the next press of the dictation key, or until the page calls
  `/finish/<hero>` (F in the editor) or `/cancel/<hero>` (its Discard, nothing is transcribed or sent);
  both only touch the dictation spoken over that same page. It only
  starts one for the board's own `Origin` and while that hero's page is the front window. Chrome asks
  once whether the board may reach apps on this device.
- **The same on localhost**: a window titled "Edit page: <id>" is a site under review in the free mode
  (F) of the websites repo's page comments. Its dictation goes to the relay on this Mac
  (`http://127.0.0.1:4410/voice`, no secret, the text stays on the Mac); the relay refuses ids it didn't
  hand out, and then the text is pasted. The relay asks for the dictation on the page's behalf
  (`Origin: http://localhost:4410`), so Chrome has nothing to ask. `EditedPage.Kind` holds what differs.

## Layout

```
shared/                  config.json, cleanup-prompt.json: read by the mac and the windows app
windows/                 the windows app (see "Windows")
Sources/MurmurCore/      pure logic + wire types. Foundation/CoreGraphics only. unit-tested.
Sources/MurmurServices/  system integrations (audio, network, keychain, paste, hotkey, storage)
Sources/MurmurApp/       SwiftUI + AppKit glue: menu bar, overlay, main window, controller
Tests/MurmurCoreTests/   Swift Testing
Resources/               Info.plist (single source for name, bundle id, version), AppIcon.icns
scripts/                 gates.sh, bundle.sh, make-icon.sh, create-signing-cert.sh
```

- Dependencies point one way: App -> Services -> Core. Enforced by SPM targets.
- Logic that can be pure goes in Core with tests; Services/App stay thin.
- Each service sits behind a small protocol only once a second implementation or a test
  double actually needs it.

## Single source of truth

- What both apps must agree on lives in `shared/`: `config.json` (model, API version, beta, effort,
  max tokens, chunk sizes, context words, timeouts, Deepgram URL/model/language codes, sync table names) and
  `cleanup-prompt.json` (every prompt text). The Mac bundles them as a SwiftPM resource through the
  `Sources/MurmurCore/Shared` symlink (`SharedFiles.swift`; `bundle.sh` copies the resource bundle
  into the app); Windows embeds them. `AppConstants` re-exports them. Edit the JSON, never a copy.
- Numbers, timings, model IDs, URLs: `MurmurCore/AppConstants.swift`.
- Visual tokens (spacing, radii, durations): `MurmurApp/Theme.swift` (added with the overlay).
- User settings: one `Settings` struct, persisted by `SettingsStore`. New fields decode with a
  default (`decodeIfPresent`), so saved settings survive upgrades.
- App name / bundle id / version: `Resources/Info.plist`; scripts read it via PlistBuddy, Swift
  reads `Bundle.main`.

## Commands

- `scripts/gates.sh`: swift format lint, swiftlint --strict, release build, tests. Must be
  green before anything counts as done.
- `scripts/bundle.sh`: builds and signs `build/Murmur.app`. `open build/Murmur.app` to run.
- **Never quit or restart Murmur on your own.** Ben may be dictating, the audio only lives in memory, and
  a restart loses it for good (it did on 2026-12-27, a minute and a half on a hero). Build it, tell him it
  is ready, and let him restart it.
- `scripts/make-icon.sh`: regenerates `Resources/AppIcon.icns`.
- Logs: `/usr/bin/log show --last 10m --predicate 'subsystem == "dev.benwinzer.murmur"'` (the
  full path: in zsh `log` is a builtin). Each recording logs its audio block and clipped count.
- History DB (raw vs cleaned text, for checking cleanup quality): `sqlite3 ~/Library/Application\
  Support/dev.benwinzer.murmur/history.store "SELECT ZRAWTEXT, ZTEXT FROM ZDICTATIONRECORD ORDER BY
  ZDATE DESC LIMIT 1"`. Only read it when the user asks you to look at a dictation.
- New Mac setup: follow `README.md` → "Set up on a new Mac".

## Windows

- **C# / .NET 10 + WPF** (Fluent theme, `ThemeMode="System"`), solution `windows/Murmur.slnx`:
  `Murmur.Core` (net10.0, pure, tested), `Murmur.Services` (Windows integrations), `Murmur.App`
  (WPF), `tests/Murmur.Core.Tests` (xUnit v3). Layers point one way, enforced by project references.
- **Strict:** `Directory.Build.props` (warnings are errors, analyzers `latest-all`, nullable),
  `.editorconfig` (the few rules turned off each say why), package versions only in
  `Directory.Packages.props`. Dependencies: NAudio (`NAudio.Wasapi`), Anthropic (official SDK).
- **Builds:** `scripts/windows-gates.sh` on the Mac (SDK in `~/.dotnet`, user-local). GitHub
  Actions (`.github/workflows/windows.yml`) runs the gates on a Windows runner and publishes one
  self-contained `Murmur.exe` per push; a `windows-v*` tag matching `<Version>` makes a Release.
  The version lives once, in `Directory.Build.props`, so every assembly carries it.
  `.gitattributes` forces LF (the runner would check out CRLF and `dotnet format` fails).
- **Hotkey:** `Settings.Hotkey` (a virtual key, Right Shift by default) through a low-level keyboard
  hook on its own thread (`KeyboardHook`, a bare `GetMessage` loop). The hook only decides and
  swallows; work is dispatched to the UI thread. Every key on the pc waits for the hook, so on the UI
  thread starting the mic stalled all typing (and Windows drops slow hooks). While a Shift key is the
  dictation key, the Sticky Keys / Filter Keys shortcuts are turned off for the session
  (`AccessibilityShortcuts`, only if the feature itself is off, restored on change and quit): Windows
  runs them before any hook, and right Shift held 8 s turns Filter Keys on. The key is always
  swallowed (with right Alt, also AltGr's made-up left Ctrl, scan code 0x21D); injected keys (our
  Ctrl+V) pass through. While Caps Lock is the key, each release turns its toggle off again (the
  hook can't see keys while an admin window has focus, so it can get switched on).
- **Audio:** `WasapiRecorderBuilder` (NAudio 3; `WasapiCapture` is obsolete) in the device's mix
  format, converted to 16 kHz mono by NAudio's WDL resampler, not the engine's auto-convert.
- **Paste:** UI Automation always off the UI thread (it deadlocks on our own windows otherwise).
  Input = Edit/Document, a writable value pattern, or a text pattern (terminals), unless the value
  is read-only (web pages). Logs the focused element's control type and class, never its text.
  Chromium apps (Chrome, Edge, Teams, WebView2) build their UIA tree only once asked, so when the
  first look finds no input, it waits `Paste.AccessibilityWarmupDelay` and looks once more.
- **Updates:** tray → "Check for updates…" (also in Keys & Startup). Reads the public repo's
  releases (`windows-v*` tags only), downloads `Murmur.exe` next to the running one, checks GitHub's
  sha256, renames the running exe to `.old` (Windows allows renaming a running exe, not
  overwriting it), moves the new one in and starts it with `--after-update`, which waits for the
  old copy's single-instance mutex. The next start deletes the `.old`. Never checks on its own.
  A release = bump `<Version>` in `Directory.Build.props`, push, then tag `windows-v<version>`.
- **Cleanup:** one `ClaudeCleaner` (SDK client) is kept across dictations while key and options
  stay the same, so its connection stays warm. `StopReason.Raw()` is the wire value.
- **Storage:** `%LOCALAPPDATA%\Murmur`: `settings.json`, `history.json` (an unreadable one is moved
  aside, never overwritten), `murmur.log` (trimmed at 1 MB), `mic-restore.json`. Secrets in the
  Credential Manager (`Murmur/...` targets). Start with Windows = HKCU Run key.
- **Remote debugging:** Claude can't run it. The user sends **Copy diagnostics** (tray or Keys).

## Toolchain

- Xcode is installed and selected (`xcode-select -p`). Everything builds from the terminal via
  SwiftPM; the Xcode app never needs to be open.

## Code rules

- No force unwraps/casts/tries, no magic numbers outside `AppConstants`/`Theme` (tests excepted).
- Errors: services return or throw typed errors; the controller turns them into a
  `DictationState.failed(DictationError)` whose `message` the overlay shows. Log with `os.Logger`
  (`Log.subsystem`), never log transcripts or keys.
- Idle = zero CPU: no timers, no polling, no animation unless recording.
- Comments only for the why, lowercase and short.

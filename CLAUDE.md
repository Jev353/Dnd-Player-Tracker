# CLAUDE.md

Guidance for Claude Code (and other AI agents) working in this repository. Read it fully before making changes. It was written from the actual code; known inconsistencies and gaps are called out explicitly.

## 1. What this project is

**D&D Player Tracker** (`dnd_tracker`, version in `pubspec.yaml`, currently `1.5.0+2`): a Flutter **Windows desktop** app for tracking D&D 5e characters, plus an optional **Supabase-backed party mode** with a shared battle map, fog of war, a GM seat, and shared dice rolls.

Two operating modes, decided at launch:

| Mode | When | Behavior |
|---|---|---|
| **Offline / local** | `SUPABASE_URL` / `SUPABASE_ANON_KEY` not supplied | Characters saved as local JSON files. Every Supabase call is a no-op. The map works locally under the party code `LOCAL`. |
| **Cloud sync** | Both keys supplied via `--dart-define-from-file=supabase_config.json` | Anonymous Supabase sign-in; party characters, shared map, GM seat, dice broadcasts and map image uploads all sync. |

> The README says "No network access". That is outdated: cloud sync exists.

- Repo: `https://github.com/Jev353/Dnd-Player-Tracker.git`, branch `main`.
- Dart SDK `^3.9.2`. `windows/`, `linux/` and `macos/` folders exist, but **only Windows is built, tested and released**. The dev environment is Windows + PowerShell.

## 2. Commands

```powershell
flutter pub get
flutter run -d windows --dart-define-from-file=supabase_config.json   # cloud mode
flutter run -d windows                                                 # offline mode

flutter analyze          # must be clean before you finish
flutter test             # whole suite
flutter test test\map_gm_test.dart                      # one file
flutter test test\map_gm_test.dart --plain-name "text"  # one test by name

flutter build windows --release --dart-define-from-file=supabase_config.json
powershell -ExecutionPolicy Bypass -File .\build_release.ps1   # build + Inno Setup installer
```

- Tests need **no** Supabase config and no network; they inject fakes (see section 9).
- Always run `flutter analyze` and `flutter test` after code changes. There is no CI in the repo, so you are the CI.
- Use PowerShell syntax (backslash paths, `;` to chain).

## 3. Tech stack

Intentionally small. **Do not add packages without a strong reason.**

- `flutter` (Material 3, dark theme), `supabase_flutter` (**pinned exactly** to `2.8.0`; don't bump casually), `path_provider`, `file_picker`, `uuid` (declared, but ids come from `newId()`, see section 6), `cupertino_icons`.
- Dev: `flutter_test`, `flutter_lints` (default `flutter.yaml` rules, no custom rules).
- **No** state-management package. State is plain `ChangeNotifier` + `ListenableBuilder`.
- No code generation. Models hand-write `fromJson` / `toJson` / `copyWith`.
- No routing package. `MaterialApp(home: DashboardScreen)`; everything else is dialogs/modals.

## 4. Architecture

Layered and one-directional: `ui -> state -> services -> models`. Models and constants are leaf layers.

```
lib/
  main.dart                      Entry. Reads dart-defines, inits Supabase + anonymous auth, builds controllers.
  constants/dnd_constants.dart   abilityNames, skillAbilities (skill -> ability), exhaustion rules, defaultCharacter().
  models/                        Plain data classes (section 6).
  services/
    storage_service.dart         Local file I/O: characters, maps, client id.
    sync_service.dart            Supabase: party_characters table (character sync).
    map_sync_service.dart        Supabase: party_maps table, realtime dice channel, GM seat, token RPCs, image upload.
  state/
    character_controller.dart    ChangeNotifier: all characters, the active one, debounced save + party sync.
    map_controller.dart          ChangeNotifier (~1000 lines): scenes, tokens, fog, layers, GM logic, dice toasts.
  ui/
    app_theme.dart               buildAppTheme(): charcoal surfaces, gold (0xFFD4A64A) accent.
    dashboard_screen.dart        Top bar + PartyBar + 40/30/30 columns (Stats / Inventory / Spells) + dice toast overlay.
    modals/                      Dialogs: weapon, spell, item, note, bio, map, map dialogs, token, dice roller.
    widgets/                     Columns, top_action_bar (also hosts PartyBar + join dialog), map_canvas, painters, common fields.
supabase/migrations/             SQL for the atomic token RPCs (the only schema file in the repo).
test/                            5 test files, see section 9.
```

### Wiring
`main()` -> (optional) `Supabase.initialize` + `signInAnonymously` -> `StorageService` -> `CharacterController.load()` -> `loadOrCreateClientId()` -> `DnDTrackerApp(controller, clientId)` -> `DashboardScreen`.

`DashboardScreen` **owns a private `MapController`**. It creates one unless a test injects it, and keeps its party code in step with `CharacterController.currentRoomCode`, falling back to `MapController.localPartyCode` (`'LOCAL'`). `isSynced` means `partyCode != null && partyCode != 'LOCAL'`. Dice rolls and map sync therefore work even if the map modal was never opened.

### Cloud-config gate
`main.dart` exposes the top-level `isCloudSyncConfigured`. Services import it (`import '../main.dart' show isCloudSyncConfigured;`) and **must early-return/no-op when it is false**. Any new Supabase call must follow this pattern, otherwise offline mode and the test suite will crash on `Supabase.instance`.

## 5. Data and persistence

### Local files (under `<Documents>\DnDPlayerTracker\`)
- `characters\<safeId>.json`: one character per file. `_safeId` replaces anything outside `[A-Za-z0-9_-]` with `_`.
- `characters\maps\<PARTYCODE>.json`: per-party map document `{active_scene_id, scenes}`. `loadAll()` only lists `.json` files directly in `characters\`, so the `maps` subfolder is skipped.
- `client_id.txt` / `client_id.lock`: persistent per-install GM identity. They live in `DnDPlayerTracker\` (the **parent** of `characters\`); when `overrideDirectory` is set (tests) they live in that directory itself.

### Safe-write protocol (do not weaken)
`StorageService.save`: write `.tmp` (flushed) -> copy the existing file to `.bak` -> rename `.tmp` over `.json` (Windows fallback: delete, then rename). `loadAll` falls back to `.bak` when a `.json` is unreadable. `delete` removes `.json`, `.bak` and `.tmp`. Map saves use tmp + rename too.

### Auto-save
`CharacterController.mutate((c) { ... })` is the **only** way UI should change the active character. It does the following:
1. No-ops when viewing a party member (read-only).
2. Applies the change.
3. Schedules a party push (500 ms debounce, only when in a room).
4. Sets the status to `saving` and debounces the disk save (300 ms).

`flush()` forces a pending save and is awaited before switching, creating, duplicating or importing. Never mutate `Character` fields from UI without going through `mutate`.

### Client identity
`loadOrCreateClientId` takes an **exclusive file lock for the process lifetime**. A second app instance on the same machine can't get the lock and receives a *fresh* id, so two local instances never share one GM identity. Don't "simplify" this.

### Git-ignored data warning
`.gitignore` contains a blanket **`*.json`** (only `supabase_config.example.json` is whitelisted), plus `images/*`, `installer_output/` and `innosetup-*.exe`. Consequences:
- Character files in the repo root (e.g. `Flint_Fireforge_Josh_LV1.json`, `Reginald Jodius Lightweaver.json`) are untracked local sample data. Don't commit them or treat them as fixtures.
- Any **new** `.json` you want tracked (asset, config) needs a `!` whitelist entry or `git add -f`.
- `supabase_config.json` holds real keys: **never commit or print it**.

## 6. Models and JSON conventions

Models: `Character`, `Weapon`, `InventoryItem`, `FeatureNote`, `Spell` / `SpellSlot`, `MapScene`, `MapToken`, `MapLayer`, `DiceRollEvent`.

- **Tolerant parsing is a hard rule.** Imported files and remote rows may be missing fields or contain odd types. Use the helpers in `models/json_helpers.dart`: `readInt`, `readString`, `readBool`, `readMap`, `readList` (all take fallbacks and never throw). `readDouble` lives in `models/map_token.dart`, not in `json_helpers.dart`. New fields must parse through these with a sensible default so old saves and rows keep loading. The test `fromJson tolerates empty / malformed input` guards this.
- `newId()` (in `json_helpers.dart`) generates ids as `"<microsecondsSinceEpoch>-<counter>"`. Use it rather than the `uuid` package.
- `Character` is **mutable** (public fields). `MapScene`, `MapToken` and `MapLayer` are **immutable** with `copyWith`. Keep that split.
- `copyWith` uses `x ?? this.x`, so you can't set a nullable field to null through it. Keep that in mind when adding nullable fields.
- Map `Rect`s serialize as `{l,t,r,b}`. Fog reveals are drawn as **ovals** inscribed in those rects. `playerRevealedRects` is keyed by `characterId` (per-player reveals); `revealedRectsFor(...)` merges global and per-player rects.
- `MapScene.fogPolygons` is reserved and unused; fog actually uses `revealedRects`.
- **Cover brush.** `MapScene.fogEdits` (`models/fog_edit.dart`) is an ordered list of brush strokes applied on top of `revealedRects` / `playerRevealedRects`; each is a reveal or a cover (`FogEdit.cover`), with an optional `target` characterId; later strokes win. It lives in the scene JSON (no schema change) and is omitted when empty. `MapController._brushFog` writes reveals to the original lists until the first cover stroke, then everything goes to `fogEdits`. `isPointRevealed` / `isTokenFogged` and `FogOfWarPainter` all apply the edits in order. The three resets (`resetFog`, `resetTargetFog`) also clear matching edits. An older app build ignores `fogEdits` and would show covered areas as still revealed.
- `MapScene.baseLayerId = 'base'` is the implicit layer backed by `imageUrl`; extra layers are `MapLayer`s. `imageUrl` may be a local path **or** a remote URL.
- Enums persist by `.name` (`MapCategory`: world/town/battle) with a safe default for unknown values.
- Dice: `DiceRollEvent.allowedDice = [2, 4, 6, 8, 10, 12, 20]`.
- 5e math lives on `Character` (`modifierFor`, `savingThrowTotal`, `skillTotal`; expertise only counts when proficient). Rogue detection deliberately also accepts the misspelling "rouge". Exhaustion follows the **2024 / 5.5e** rules (see `dnd_constants.dart`), not 2014.

## 7. Supabase backend

There is **no checked-in full schema**. This table is reconstructed from the code:

| Object | Used by | Notes |
|---|---|---|
| table `party_characters` | `SyncService` | Columns: `character_id` (PK), `room_code`, `character_name`, `character_data` (jsonb), `updated_at`. Realtime stream filtered by `room_code`. |
| table `party_maps` | `MapSyncService` | Columns: `party_code` (PK), `gm_id` (text), `active_scene_id`, `scenes` (jsonb array), `updated_at`. The whole map is **one row holding one JSON document**. |
| realtime channel `party_map_<CODE>` | dice | Broadcast event `dice_roll`; **not persisted**. |
| storage bucket `map-images` | image upload | Public bucket. Objects at `<CODE>/<newId><ext>`; the public URL is returned. |
| RPC `upsert_map_token(p_party_code, p_scene_id, p_token)` and `remove_map_token(p_party_code, p_scene_id, p_token_id)` | token edits | Defined in `supabase/migrations/20261118_atomic_map_tokens.sql`; `security invoker`, granted to `anon, authenticated`. |

Room/party codes are always normalized with `SyncService.normalizeRoom` (`trim().toUpperCase()`). **Always use it** when handling a code.

### Known repo gaps (tell the user about these rather than papering over them)
- `MapController` shows an error telling users to run **`supabase_party_maps.sql`**, but **that file does not exist** in the repo. The `party_maps` / `party_characters` DDL, RLS policies and the storage bucket are not versioned. `supabase/` is currently **untracked** in git, and `pubspec.yaml` has an uncommitted version bump.
- `supabase_config.example.json` literally contains the two characters `` `n `` where newlines should be (a PowerShell escaping artifact). Fix it if you touch the file.
- No RLS policies are in source control. Auth is Supabase **anonymous sign-in**, and the GM seat is an application-level convention (`gm_id`), not a security boundary.

## 8. Map, GM seat and sync: the tricky part

`MapController` is the riskiest file. Its invariants exist because of real multi-client races. Read these before editing it and keep `test/map_gm_test.dart` green.

1. **One GM per party.** A normal claim (`claimGm`) never overwrites an existing GM. There is intentionally **no time-based takeover** (clock skew makes it unsafe). Only `force` (the hidden takeover shown for a character named "DM", via `forceRequestGm`) replaces a GM. Insert races resolve via Postgres error `23505`; taking an empty seat is a conditional update (`.isFilter('gm_id', null)`).
2. **Heartbeat.** The active GM refreshes `updated_at` every 45 s (`heartbeatInterval`). It stops when the user is no longer GM, no longer synced, or the seat changed.
3. **Echo suppression.** Every own full-state push or heartbeat stamps `updated_at` and records its `microsecondsSinceEpoch` in `_ownPushes` (capped at 64). `_applyRemote` ignores rows whose stamp is in that set. If you add a write path that bumps `updated_at`, **register the stamp**, or you will process your own echo.
4. **The GM-seat check runs first in `_applyRemote`**, before any early return, so a demoted GM steps down even on echoes. A returning GM (same `clientId`, first emission, not voluntarily released) auto-resumes the seat.
5. **Never wipe local maps with an empty remote list.** An empty remote `scenes` with local scenes present means "not uploaded yet", so the GM re-pushes instead. `notifyListeners` also refuses to persist when `_scenes` is empty.
6. **Serialized writes.** All remote writes go through `_enqueue` (`_writeChain`), so full-state pushes and per-token patches never interleave. Don't call the sync service directly from new code paths; go through the queue.
7. **Token edits are per-token, not whole-document**, so players can move their own tokens without clobbering the GM. Path: `_pushTokenPatch` -> `upsertToken` -> RPC (atomic single `UPDATE`). If the RPC is missing (`PGRST202` / `42883`), `_rpcMissing` flips and it falls back to read-modify-write with up to 4 verify-and-retry attempts. `_pendingTokens` + `_mergePendingTokens` re-assert tokens that a racing writer clobbered. `_keepDraggedToken` stops a remote update from yanking the token from under the cursor.
8. **Permissions** are enforced by callers in `MapController`: `_canMove` is true for the GM or when the token's `characterId` equals the current character. Players are locked to the GM's active scene; the GM keeps their own `viewedSceneId` / `viewedLayerId`.
9. **Fog.** Players only see revealed areas. The GM can reveal globally or to one player (`fogTargetCharacterId`); brush radius is clamped to `[15, 250]`.
10. **GM-only image upload.** `uploadLocalImages` converts local file paths to public URLs once in a synced party. Failures leave the path untouched and set `syncError`.
11. **Lifecycle.** `releaseGmOnExit` is wired to `AppLifecycleState.detached` (best effort). `dispose` must cancel every timer and subscription; `_disposed` guards late callbacks.
12. A `MapController` built without `storage` doesn't persist locally. Tests rely on that.

`CharacterController` party logic: `verifyRoom` pushes without notifying listeners (used to validate a code before joining); `joinRoom` can `skipPush`; remote party updates refresh the inspected member; inspecting a party member makes the dashboard **read-only** (`mutate` no-ops).

## 9. Testing

All tests use `flutter_test` and import via `package:dnd_tracker/...`.

| File | Covers |
|---|---|
| `storage_test.dart` | Tolerant `fromJson`, model round-trips (weapons, proficiencies, bio), file save and `.bak` recovery, controller persistence. Uses a temp dir via `StorageService(overrideDirectory:)`. |
| `dashboard_test.dart` | Dashboard layout / columns (widget test). |
| `dice_roll_test.dart` | `DiceRollEvent` JSON round trip and message; `rollDice` bounds and toast limit. |
| `map_cover_test.dart` | Cover (re-fog) brush: stroke ordering, per-target scoping, resets, JSON compatibility, re-covered tokens hidden from players. |
| `map_fog_test.dart` | Fog reveal logic, brush clamping, global vs per-player fog, old-JSON compatibility, map modal/canvas widget tests. |
| `map_gm_test.dart` (~530 lines) | GM claim / release / handoff / force takeover, restart reconnect, empty-remote safety, token survival across writers. Defines `FakeDb` and `FakeMapSync`. |

Conventions:
- **Never hit real Supabase.** Subclass `MapSyncService` (see `FakeMapSync` in `map_gm_test.dart`, backed by a shared in-memory `FakeDb` that can emit to several streams to simulate several clients) and override the network methods. Inject it via `MapController(syncService: ...)`. `DashboardScreen` accepts an injected `mapController`.
- Use a temp directory for file I/O (`Directory.systemTemp.createTempSync`, deleted in `tearDown`) with `StorageService(overrideDirectory: tmp)`.
- Constructors expose timing knobs so tests don't need real waits: `MapController(dragPushInterval:)`, `CharacterController(saveDelay:, syncDelay:)`.
- When fixing a sync or GM bug, add a regression test in `map_gm_test.dart` using two `FakeMapSync` instances that share one `FakeDb`.
- Add tests alongside behavior changes in models, storage or controllers. Purely cosmetic UI tweaks don't need tests.

## 10. Code style and conventions

- Follow `flutter_lints` and standard `dart format` output (trailing commas, 80 columns). Run `dart format` on the files you touch.
- Relative imports inside `lib/` (e.g. `'../models/character.dart'`); `package:dnd_tracker/...` only in tests.
- Doc comments (`///`) explain *why* and state invariants. The code comments hazards (races, Windows rename quirks), so keep those comments accurate when you change the code they describe.
- Errors: services and controllers catch, `debugPrint`, and surface a user-visible `syncError` / `lastError` string instead of crashing. Fire-and-forget futures end with `.catchError(...)`. Don't introduce `print`.
- UI: edit flows are `showDialog` modals in `ui/modals/`. Reusable fields are in `ui/widgets/common.dart` (`SectionCard`, `IntField`, `TextCommitField`); reuse them. Take colors from the theme scheme in `buildAppTheme()` rather than hard-coding (map token `colorHex` is the exception).
- `ValueKey`s on major dashboard sections (`'top-action-bar'`, `'party-bar'`, `'dashboard-body'`, `'dashboard-columns'`, `'stats-<id>'`, `'inv-<id>'`, `'spells-<id>'`, `'read-only-banner'`) are used by tests. Don't rename them casually.
- Commit messages in history use short lowercase prefixes: `feat:`, `fix:`, `chore:`.

## 11. Release process (Windows installer)

1. Bump `version:` in `pubspec.yaml`. `build_release.ps1` derives the installer version from it (stripping `+build`).
2. Run `powershell -ExecutionPolicy Bypass -File .\build_release.ps1`. It runs `flutter build windows --release` (adding `--dart-define-from-file=supabase_config.json` automatically when that file exists), then Inno Setup's `ISCC.exe` on `installer.iss`.
3. Output: `installer_output\DnDTracker_Setup_<version>.exe`.

Hard rules:
- **Never change the `AppId` GUID in `installer.iss`.** It is how Windows recognizes an upgrade instead of a second install.
- Character files live in `Documents\DnDPlayerTracker\characters\` and are deliberately **not** in the installer's `[Files]`, so install, upgrade and uninstall never touch user data. Never change that storage path without a migration.
- The release binary embeds the Supabase URL and anon key at build time. The anon key is public by design, but still don't commit `supabase_config.json`.
- `innosetup-*.exe` in the repo root is a local installer download (git-ignored).

## 12. Working agreements for AI agents

- **Plan before big edits**, especially in `map_controller.dart`, `map_sync_service.dart` and `storage_service.dart`. State which invariant from section 8 your change touches.
- **Don't edit generated or ephemeral files**: `build/`, `.dart_tool/`, `windows/flutter/ephemeral/`, `.flutter-plugins-dependencies`, `*.iml`, `.idea/`.
- **Don't touch user data or secrets**: the root-level character `.json` files, `supabase_config.json`, anything under `Documents\DnDPlayerTracker`.
- **Schema changes** go in a new timestamped file under `supabase/migrations/`, and the Dart side must degrade gracefully when it isn't applied yet (see the `_rpcMissing` fallback pattern). Tell the user they must run the SQL manually in the Supabase SQL editor; you can't apply it.
- **Keep offline mode working.** After any sync change, confirm the `isCloudSyncConfigured == false` path still no-ops cleanly (the whole test suite runs in that state).
- **Saved-data backward compatibility is mandatory.** New model fields need defaults in `fromJson` and must not break old character/map JSON or old remote rows.
- Before declaring done: `flutter analyze` clean, `flutter test` green, and say what you could not verify (real Supabase behavior, the installer build).
- If a request conflicts with this file, or you find it wrong or stale, say so and update it as part of the change.
- Prefer small, reviewable diffs. Don't reformat unrelated files, rename public APIs that tests use, or bump `supabase_flutter` as a drive-by.

## 13. Quick file map for common tasks

| I want to... | Look at |
|---|---|
| Add a character field | `models/character.dart` (field, constructor, `fromJson`, `toJson`, `duplicate`), the relevant `ui/widgets/*_column.dart`, and a test in `storage_test.dart` |
| Add a 5e constant or rule | `constants/dnd_constants.dart` |
| Change autosave / party push timing | `CharacterController` constructor (`saveDelay`, `syncDelay`) |
| Add a map feature (scene / token / fog / layer) | `models/map_*.dart` -> `MapController` -> `ui/widgets/map_canvas.dart` and `ui/modals/map_modal.dart` -> `test/map_*_test.dart` |
| Change how maps sync | `services/map_sync_service.dart` plus `MapController._applyRemote` / `_pushNowImpl` (mind section 8) |
| Touch the dice roll log (left panel) | `MapController.rollLog` / `maxRollLog` (20, newest first, memory only: never saved or synced, cleared on restart; filled in `_handleIncomingDiceRoll`, so it holds your rolls and the party's), panel in `ui/widgets/roll_log_panel.dart`, mounted in `map_modal.dart` on every scene type |
| Touch the battle-map initiative list | `ui/widgets/initiative_panel.dart` (`initiativeEntries` holds the sort + visibility rules: GM sees all; players skip hidden and fogged tokens; ties by `MapToken.initiativeAt`), `MapToken.initiative`, `MapController.setTokenInitiative` / `clearInitiative`. No turn tracking. The GM also gets editable `cur / max` HP fields on monster rows (`InitiativeRow.onHpChanged` -> `setTokenHp`; player rows never get them, their HP comes from the character sheet). Panel is mounted in `map_modal.dart` for battle scenes only. Fog test is the shared `isTokenFogged` in `map_canvas.dart`. |
| Touch map tools (ruler, pings, monster HP) | Ruler/ping drawing in `ui/widgets/map_overlays.dart`; gestures in `map_canvas.dart`; pings are broadcast-only (`MapController.sendPing`, `MapSyncService.broadcastPing`, never persisted); token HP is `MapToken.hp/maxHp`, shown only when `isGM` as a `current/max` badge under the token (UI-level hiding, still present in the synced JSON); tests in `test/map_tools_test.dart` |
| Change the theme | `ui/app_theme.dart` |
| Change local save format or location | `services/storage_service.dart` (mind sections 5 and 11; needs a migration) |
| Add a Supabase table or RPC | New file in `supabase/migrations/`, plus a graceful fallback in Dart |
| Ship a release | Section 11 |


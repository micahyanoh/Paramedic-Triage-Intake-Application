# Paramedic Triage Intake App

An offline-first Flutter application for capturing critical patient triage
data in the field, built for environments where cellular coverage is
unstable or completely absent. A submission is never lost: it is written to
local storage the instant "Submit" is pressed, and a background sync engine
delivers it to the server automatically the moment connectivity returns —
with no user action required.

## 1. Architecture overview

```
lib/
├── main.dart                       # composition root: wires services together
├── models/
│   └── triage_record.dart          # TriageRecord, TriageStatus, SyncState
├── services/
│   ├── database_service.dart       # SQLite persistence (source of truth)
│   ├── mock_api_service.dart       # simulated POST /api/v1/triage
│   ├── connectivity_service.dart   # network restoration monitoring
│   └── sync_service.dart           # the offline-resilience engine
├── providers/
│   └── triage_provider.dart        # ChangeNotifier — the only thing the UI talks to
├── theme/
│   └── app_theme.dart              # hazard colour tokens, dark field-ready theme
└── screens/
    └── triage_form_screen.dart     # the single intake screen
```

The guiding principle is **strict separation of concerns**, in three layers:

| Layer | Owns | Knows about |
|---|---|---|
| `screens/` | Widgets, form state, validation *feedback* | `TriageProvider` only |
| `providers/` | App state, orchestration, validation *rules* | `DatabaseService`, `SyncService` |
| `services/` | Persistence, connectivity, network transport | Nothing above them |

No widget ever imports `sqflite`, `connectivity_plus`, or the API client.
That means the storage engine or the network transport can be swapped out
(e.g. mock API → real `dio` client) without touching a single screen.

## 2. How the offline-first flow works

1. **Submit is pressed.** `TriageFormScreen` calls
   `TriageProvider.submitTriageForm(...)`. Validation runs synchronously —
   name/condition non-empty, priority selected.
2. **Local write happens unconditionally.** The provider builds a
   `TriageRecord` with a client-generated UUID (so the record has a
   permanent identity before it has ever touched the network) and calls
   `SyncService.queueNewRecord()`, which writes it straight to SQLite via
   `DatabaseService`. This call **never** waits on or fails because of the
   network — that's what makes the app offline-first rather than merely
   offline-tolerant. The paramedic gets an immediate "saved" confirmation
   regardless of connectivity.
3. **An opportunistic sync attempt fires immediately** (fire-and-forget,
   non-blocking) in case the device happens to be online — no artificial
   delay for the common case.
4. **If offline, the record just sits in SQLite** with `sync_state =
   pendingSync`. The UI's sync banner reflects this ("N records saved
   offline — will sync automatically"); there is no error screen.
5. **`SyncService` subscribes to `connectivity_plus`'s connectivity
   stream.** The instant it reports a restored connection, `SyncService`
   drains every unsynced record from SQLite, oldest first, and POSTs each
   one via the (mock) API.
6. **Failures during a sync batch don't lose data.** A failed record is
   marked `sync_state = failed` with an incremented attempt counter and a
   short backoff, then simply stays in the queue to be retried on the next
   trigger (next connectivity event, next app resume, or a manual retry tap
   on the sync banner). A record is only ever marked `synced` after a
   confirmed success response.
7. **App lifecycle is handled explicitly.** A `WidgetsBindingObserver` in
   `main.dart` calls `SyncService.onAppResumed()` whenever the app returns
   to the foreground, covering the case where a connectivity-change event
   was missed while backgrounded.
8. **Idempotency.** Because each record's ID is generated client-side, a
   retried upload (e.g. after a success response was lost in transit but
   the server actually received it) can never create a duplicate — the
   mock API treats a repeated ID as a no-op success, and a real backend
   would be expected to do the same (`INSERT ... ON CONFLICT (id) DO
   NOTHING`, or equivalent).

### Why SQLite over Hive/other options

SQLite (via `sqflite`) was chosen because the data is inherently relational
and query-shaped ("give me all unsynced records, oldest first") rather than
a simple key-value bag, and because it's battle-tested for exactly this
kind of durable offline queue on both iOS and Android.

### State management

`provider` (`ChangeNotifier`) was used for `TriageProvider`. It's
intentionally lightweight for a single-screen assessment, but the
architecture is agnostic to the choice — swapping `TriageProvider` for a
Riverpod `Notifier` or a BLoC would only touch that one file, since the
service layer has no dependency on any state-management package.

## 3. Simulated backend

No live server is required. `MockTriageApiService`
(`lib/services/mock_api_service.dart`) simulates `POST /api/v1/triage`
with:

- A configurable **artificial delay** (default 2 seconds).
- A configurable **random failure rate** (default 30%), to exercise the
  retry path even while nominally "online".
- A `forceFailure` override, used to deterministically simulate Airplane
  Mode on/off for the demo video.
- Idempotency tracking, so a retried call for an already-received record
  ID is a safe no-op instead of a duplicate.

`SyncService` depends only on the `TriageApi` interface, not on the mock
implementation directly, so pointing the app at a real backend later is a
one-file change in `main.dart`.

## 4. UI notes

- Single scrollable form: patient name, condition description, a 5-level
  priority chip selector, and a Pending / In-Transit segmented control.
- Priority 1 and 2 use high-visibility hazard colours (deep red / deep
  orange); 3 is amber; 4–5 are a calm green, so the most critical cases are
  unmistakable at a glance under field conditions.
- A persistent sync-status banner at the top of the screen shows the
  current queue state (`N records queued`, `Syncing…`, `All records
  synced`, `Offline — saved locally`) and is tappable to force a manual
  retry.

## 5. Setup instructions

```bash
# 1. Install Flutter (3.22+) if you haven't already: https://docs.flutter.dev/get-started/install

# 2. Fetch dependencies
flutter pub get

# 3. Run the app on a connected device / emulator
flutter run

# 4. Run the unit tests
flutter test
```

### Demonstrating the offline flow

1. Launch the app.
2. Turn on Airplane Mode.
3. Submit a triage record — note the immediate "saved" confirmation and
   the sync banner showing a queued record.
4. Turn off Airplane Mode — the banner should transition to "Syncing…" and
   then "All records synced" within a couple of seconds, with no
   interaction required.

## 6. Testing

Unit tests live in `test/` and run against an in-memory SQLite database via
`sqflite_common_ffi`, so they require no emulator or device:

- `mock_api_service_test.dart` — delay behaviour, forced success/failure,
  idempotent retries.
- `database_service_test.dart` — insert/query/update round-trips against
  the schema, including the "unsynced records" query the sync engine
  relies on.
- `sync_service_test.dart` — the core resilience guarantees: records are
  saved locally while offline, no network calls are attempted while
  offline, the queue drains automatically the instant connectivity is
  restored, and failed records remain queued for retry rather than being
  dropped.
- `triage_provider_test.dart` — form validation rules and confirmation
  that submission never throws or fails due to connectivity.

```bash
flutter test
```

## 7. Known limitations / next steps

- No authentication layer — out of scope for this assessment.
- Retry backoff is a simple linear delay capped at 5 attempts' worth of
  spacing; a production system would likely use exponential backoff with
  jitter and a dead-letter state for records that fail indefinitely.
- The mock API is in-memory only, so "received" records reset on app
  restart. A real backend integration would replace `MockTriageApiService`
  with an HTTP client behind the same `TriageApi` interface.

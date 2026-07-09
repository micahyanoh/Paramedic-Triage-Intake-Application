# Paramedic Triage Intake App

An offline-first Flutter application for capturing critical patient triage
data in the field, built for environments where cellular coverage is
unstable or completely absent. A submission is never lost: it is written to
local storage the instant "Submit" is pressed, and a background sync engine
delivers it to the server automatically the moment connectivity returns —
with no user action required.

## Table of contents

1. [Problem & constraints](#1-problem--constraints)
2. [High-level architecture](#2-high-level-architecture)
3. [Data flow: submitting a record](#3-data-flow-submitting-a-record)
4. [Data flow: automatic sync on reconnect](#4-data-flow-automatic-sync-on-reconnect)
5. [Design decisions and alternatives considered](#5-design-decisions-and-alternatives-considered)
6. [Project structure](#6-project-structure)
7. [UI/UX notes](#7-uiux-notes)
8. [Testing strategy](#8-testing-strategy)
9. [Setup instructions](#9-setup-instructions)
10. [Demonstrating the offline flow](#10-demonstrating-the-offline-flow)
11. [Known limitations & next steps](#11-known-limitations--next-steps)
12. [Production hardening roadmap (documented, not implemented)](#12-production-hardening-roadmap-documented-not-implemented)

---

## 1. Problem & constraints

Field paramedics need to log triage data in seconds, under stress, in
places where a cell signal may not exist at all. That gives the app two
non-negotiable constraints that shaped every decision below:

- **A submission must never fail from the user's point of view**, regardless
  of connectivity. There is no acceptable "please try again" state.
- **No data may ever be silently lost**, even across app kills, device
  reboots, or a connection that drops mid-sync.

Everything else — which state management library, which local database,
which framework — is a means to satisfying those two constraints, not an
end in itself. Section 5 walks through each option that was on the table
and why the one in this repo is the more viable choice *for this problem*.

## 2. High-level architecture

```mermaid
graph TD
    subgraph UI["UI layer - lib/screens"]
        A[TriageFormScreen]
    end
    subgraph State["State layer - lib/providers"]
        B[TriageProvider]
    end
    subgraph Services["Service layer - lib/services"]
        C[DatabaseService]
        D[SyncService]
        E[ConnectivityService]
        F["TriageApi (MockTriageApiService)"]
    end
    subgraph Device["Device"]
        G[(SQLite)]
    end
    subgraph Server["Server"]
        H[("POST /api/v1/triage")]
    end

    A -->|reads state, calls methods on| B
    B -->|persist and queue| C
    B -->|orchestrate sync| D
    D -->|read and write records| C
    D -->|check connectivity| E
    D -->|upload| F
    C --> G
    F --> H
```

Three strict layers, one-directional dependencies only:

| Layer | Owns | Allowed to depend on |
|---|---|---|
| `screens/` | Widgets, form input state, validation *feedback* | `providers/` only |
| `providers/` | App state, orchestration, validation *rules* | `services/` only |
| `services/` | Persistence, connectivity, network transport | Nothing above them |

No widget imports `sqflite`, `connectivity_plus`, or the API client, and no
service imports anything from `screens/` or `providers/`. That is what
"UI views entirely decoupled from data persistence and sync logic" means in
practice - it's enforced by the import graph, not just a convention.

## 3. Data flow: submitting a record

```mermaid
sequenceDiagram
    participant P as Paramedic
    participant UI as TriageFormScreen
    participant TP as TriageProvider
    participant SS as SyncService
    participant DB as DatabaseService (SQLite)
    participant API as TriageApi

    P->>UI: Fill form, tap Submit
    UI->>TP: submitTriageForm(...)
    TP->>TP: validate()
    alt validation fails
        TP-->>UI: formError
        UI-->>P: inline field error
    else validation passes
        TP->>SS: queueNewRecord(record)
        SS->>DB: insertRecord(record)
        DB-->>SS: written (sync_state = pendingSync)
        SS-->>TP: returns immediately
        TP-->>UI: success = true
        UI-->>P: Saved. Will sync automatically.
        Note over SS: fire-and-forget, does not block the UI
        SS->>SS: syncPendingRecords()
        SS->>API: (if online) submitTriage(record)
        alt success
            API-->>SS: 200 OK
            SS->>DB: updateSyncState(synced)
        else failure or offline
            SS->>DB: updateSyncState(pendingSync/failed)
        end
    end
```

The key property this diagram is meant to make obvious: **the paramedic's
confirmation happens before any network call resolves.** Local persistence
is the thing that determines success, not the HTTP response.

## 4. Data flow: automatic sync on reconnect

```mermaid
sequenceDiagram
    participant Net as Device OS
    participant CS as ConnectivityService
    participant SS as SyncService
    participant DB as DatabaseService
    participant API as TriageApi

    Net-->>CS: connectivity restored
    CS-->>SS: onConnectivityChanged(true)
    SS->>DB: getUnsyncedRecords()
    DB-->>SS: [record1, record2, ...] oldest first
    loop for each unsynced record
        SS->>CS: isOnline()
        alt still online
            SS->>API: submitTriage(record)
            alt success
                API-->>SS: 200 OK
                SS->>DB: updateSyncState(synced)
            else failure
                API-->>SS: error
                SS->>DB: updateSyncState(failed, attempts+1)
                SS->>SS: short backoff delay
            end
        else connectivity dropped mid-batch
            SS-->>SS: break loop - remaining records stay queued
        end
    end
    SS-->>SS: emit pendingCountStream + statusStream
```

Two details worth calling out because they're the most interview-relevant
part of this diagram:

- **The loop can be interrupted mid-batch** without losing anything -
  connectivity is re-checked before every single record, not just once at
  the top of the batch. If the connection drops on record 3 of 10, records
  4-10 simply stay `pendingSync` for the next trigger.
- **A failed record is never retried in a tight loop.** It's marked
  `failed` with an incremented attempt count and a short delay, then the
  loop moves on to the next record - one flaky record can't stall the
  whole batch.

## 5. Design decisions and alternatives considered

### 5.1 State management

| Option | Pros | Cons | Verdict |
|---|---|---|---|
| **Provider (chosen)** | Minimal boilerplate; official Flutter-team-endorsed; `ChangeNotifier` maps directly onto "notify the UI when the sync queue count changes"; easy for a reviewer to trace in a small codebase | Less architectural scaffolding at large scale than Riverpod; no compile-time provider-graph safety | Matches the actual size of this app. Because the service layer has zero dependency on Provider, swapping to Riverpod or BLoC later is a change confined to `lib/providers/` - nothing else moves. |
| Riverpod | Compile-time-safe dependency graph; testable without `BuildContext`; better suited to larger apps with many cross-cutting providers | Codegen setup and extra conceptual overhead not justified for a single-screen assessment | Not chosen for this scope - noted as the natural next step if the app grew (multiple screens, shared cross-cutting state). |
| BLoC | Strong enforced separation via explicit events/states; scales well for complex multi-step flows and is a common enterprise standard | Heavy ceremony (event classes, state classes, mappers) for state that is fundamentally "a list of records plus a pending count" | The ceremony doesn't pay for itself at this scope; would reconsider for a multi-screen dispatch/triage/handoff workflow. |
| Redux / Context API (React Native) | Familiar to teams coming from web/React; predictable single store | Not applicable - Flutter was the chosen framework (see 5.7) | N/A here, but would be the direct RN-track equivalent of this decision. |

### 5.2 Local persistence

| Option | Pros | Cons | Verdict |
|---|---|---|---|
| **SQLite / `sqflite` (chosen)** | Native relational queries - `SELECT * FROM triage_records WHERE sync_state != 'synced' ORDER BY created_at ASC` *is* the sync queue, expressed directly in the query; mature, battle-tested on both iOS and Android; the schema is self-documenting | Marginally more setup than a pure key-value store; async API requires care around concurrent writes | The data here is inherently query-shaped ("give me everything unsynced, oldest first"), not a flat key-value bag. SQLite expresses that natively instead of requiring in-memory filtering. |
| Hive | Very fast pure-Dart key-value store, no native bridge overhead | No native query language - "get all unsynced records, oldest first" would mean loading the entire box into memory and filtering/sorting by hand in Dart, which stops scaling as a real field deployment's queue grows across a shift | Not chosen - wrong shape for a queryable outbound queue. |
| WatermelonDB | Reactive, built for exactly this kind of sync-queue use case | React Native only - not usable from Flutter at all | N/A for this framework choice; would have been a strong contender on the RN track. |
| MMKV | Extremely fast for flat settings/cache-style data | Wrong shape again - built for simple preferences, not structured, queryable records with a lifecycle (`pending -> syncing -> synced/failed`) | Not chosen. |

### 5.3 Connectivity detection: event stream vs. polling

`connectivity_plus`'s `onConnectivityChanged` stream is used instead of a
polling timer. An event-driven approach reacts the instant the OS reports a
change, costs no battery on a device that's already offline for hours in
the field, and needs no tuning of a poll interval (too frequent wastes
battery, too infrequent adds sync lag). `onAppResumed()` is the deliberate
backstop for the one gap this leaves: a connectivity event that fired while
the app was backgrounded and wasn't delivered.

### 5.4 Record identity: client-generated UUID vs. waiting for a server ID

Each `TriageRecord` gets a UUID v4 generated **on the device**, at creation
time, rather than waiting for the server to assign one. This was chosen
because a server-assigned ID is fundamentally incompatible with true
offline creation - the record needs a permanent, referenceable identity the
moment it's saved, not after a round trip that might not happen for hours.
It also buys idempotency for free: a retried upload for a record whose
success response was lost in transit is recognized by ID and treated as a
no-op instead of creating a duplicate patient entry.

### 5.5 Sync trigger model: event-driven vs. periodic polling

Rejected a "poll the server every N seconds" model in favor of reacting to
three specific triggers: a connectivity-restored event, an immediate
opportunistic attempt right after a record is saved, and an app-resume
hook. This gives near-instant sync with none of a polling loop's constant
battery/network cost while the device sits idle and offline. A low-frequency
backstop timer (e.g. every couple of minutes, purely as a safety net for
missed events) is a reasonable production hardening step, noted in section 11.

### 5.6 Retry strategy: linear backoff vs. exponential backoff with jitter

The current implementation uses a small linear backoff (capped at 5
attempts' worth of spacing) between retries within a batch - enough to stop
one flaky record from stalling the whole queue, and simple enough to keep
the assessment's core logic easy to follow and test deterministically.
Production-grade exponential backoff with jitter (and a dead-letter state
for records that fail indefinitely) is the natural next iteration and is
called out explicitly in section 11 rather than left unstated.

### 5.7 Framework: Flutter vs. React Native

Both were permitted by the brief. Flutter was chosen because:

- A single Dart codebase compiles to native ARM on both platforms - no JS
  bridge, no Metro bundler, no native-module linking to debug under time
  pressure.
- `sqflite` and `connectivity_plus` are mature, first-class, widely-used
  packages for exactly this offline-first use case.
- One language end-to-end (models, services, UI, tests) reduces the number
  of moving parts and integration failure points in a time-boxed
  assessment.

This is a defensible-but-not-exclusive choice - React Native with
WatermelonDB and Redux would have satisfied the same requirements just as
validly. The trade-off was ecosystem maturity and reduced integration risk
for this specific scope, not a claim that Flutter is categorically better.

## 6. Project structure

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
│   └── triage_provider.dart        # ChangeNotifier - the only thing the UI talks to
├── theme/
│   └── app_theme.dart              # hazard colour tokens, dark field-ready theme
└── screens/
    └── triage_form_screen.dart     # the single intake screen

test/
├── mock_api_service_test.dart
├── database_service_test.dart
├── sync_service_test.dart
└── triage_provider_test.dart
```

## 7. UI/UX notes

- Single scrollable form: patient name, condition description, a 5-level
  priority chip selector, and a Pending / In-Transit segmented control.
- Priority 1 and 2 use high-visibility hazard colours (deep red / deep
  orange), chosen for maximum contrast against the app's dark field-ready
  background; 3 is amber; 4-5 are a calm green - so the most critical cases
  are unmistakable at a glance under stress, without needing to read text.
- A persistent sync-status banner at the top of the screen shows the
  current queue state (`N records queued`, `Syncing...`, `All records
  synced`, `Offline - saved locally`) and is tappable to force a manual
  retry, so the paramedic always has visibility into whether data has
  actually left the device - without that visibility ever blocking them
  from continuing to work.

## 8. Testing strategy

Unit tests live in `test/` and run against an in-memory SQLite database via
`sqflite_common_ffi`, so they require no emulator or physical device:

- **`mock_api_service_test.dart`** - artificial delay behaviour, forced
  success/failure, idempotent retries for an already-received ID.
- **`database_service_test.dart`** - insert/query/update round-trips
  against the schema, including the "unsynced records, oldest first" query
  the sync engine depends on.
- **`sync_service_test.dart`** - the core resilience guarantees: records
  are saved locally while offline, no network calls are attempted while
  offline, the queue drains automatically the instant connectivity is
  restored, and failed records remain queued for retry rather than being
  dropped.
- **`triage_provider_test.dart`** - form validation rules and confirmation
  that submission never throws or fails due to connectivity.

```bash
flutter test
```

## 9. Setup instructions

```bash
# 1. Install Flutter (3.22+) if you haven't already:
#    https://docs.flutter.dev/get-started/install

# 2. Fetch dependencies
flutter pub get

# 3. Run the app on a connected device / emulator
flutter run

# 4. Run the unit tests
flutter test
```

## 10. Demonstrating the offline flow

1. Launch the app.
2. Turn on Airplane Mode.
3. Submit a triage record - note the immediate "saved" confirmation and
   the sync banner showing a queued record.
4. Turn off Airplane Mode - the banner should transition to "Syncing..." and
   then "All records synced" within a couple of seconds, with no
   interaction required.

## 11. Known limitations & next steps

- No authentication layer - out of scope for this assessment.
- Retry backoff is a simple linear delay capped at 5 attempts' worth of
  spacing (section 5.6); a production system would likely use exponential
  backoff with jitter and a dead-letter state for records that fail
  indefinitely.
- The mock API is in-memory only, so "received" records reset on app
  restart. A real backend integration would replace `MockTriageApiService`
  with an HTTP client behind the same `TriageApi` interface - no other file
  would need to change.
- No low-frequency backstop sync timer (section 5.5) - relies entirely on
  connectivity events and app-resume hooks, which cover the vast majority
  of cases but not a theoretical missed-event edge case.
- State management is intentionally lightweight (Provider, section 5.1);
  a multi-screen version of this app (dispatch queue, patient history,
  handoff workflow) would likely justify migrating to Riverpod or BLoC.

## 12. Production hardening roadmap (documented, not implemented)

This assessment intentionally scopes to the offline-sync mechanics the
brief asks for. The items below are things a real deployment handling
patient data would need, thought through deliberately, but left
undocumented-only rather than implemented, to keep the delivered code
focused and reviewable. Each one below is a design intent, not a promise
of code in this repo.

### Security

- **Encryption at rest.** The local SQLite database currently stores
  patient name and condition description in plaintext. A production build
  would use `sqlcipher` (encrypted SQLite) or platform-level encrypted
  storage (Keychain-backed on iOS, Keystore-backed on Android via
  `flutter_secure_storage` for a database key), so a lost or seized device
  doesn't expose raw patient data.
- **Transport security.** TLS/HTTPS with certificate pinning on the real
  API client, so the sync engine can't be pointed at a spoofed endpoint on
  a compromised network.
- **Authentication & authorization.** Each paramedic/device would need an
  authenticated session (e.g. short-lived JWT refreshed on connectivity,
  cached for offline use) so the server can attribute and authorize each
  submitted record, and so a lost device's queued data can't be replayed
  by someone else.
- **Data minimization / retention.** A policy for purging synced records
  from local storage after a confirmed-synced window, rather than
  retaining full patient text on-device indefinitely.

### Screenshot / screen-capture protection

- Patient name and condition description are sensitive. A production
  build would enable platform screenshot/screen-recording blocking on the
  triage screen (`FLAG_SECURE` on Android, matching iOS screen-recording
  detection with an app-level blur-on-background), so PHI can't be
  captured via screenshot, screen recording, or leaked into the OS's
  recent-apps app-switcher thumbnail.

### Device binding

- Each installation would be issued a stable device identity
  (e.g. a securely-stored device UUID, distinct from the OS's advertising
  ID) established at first launch and sent alongside every sync request.
  This lets the backend attribute records to a specific device/paramedic
  pairing, detect anomalies (the same queued record suddenly syncing from
  two different device IDs), and support a remote-wipe or device
  deauthorization flow if a device is lost in the field.

### Logging & observability

- **Structured, non-PHI logging.** Sync attempts, failures, and retries
  should be logged with record IDs and outcome codes, but never with
  patient name or condition text in the log stream itself — logs need to
  be safe to ship to a third-party crash/log aggregator.
- **Crash reporting** (e.g. Sentry/Firebase Crashlytics) wired into the
  sync engine specifically, since a silent crash inside a background sync
  loop is the single most dangerous failure mode for this app — it would
  look identical to "everything is fine" from the paramedic's point of
  view.
- **A local audit trail**: an append-only log of state transitions per
  record (`created → queued → syncing → synced`, with timestamps and
  attempt counts) to support after-the-fact incident review ("did this
  patient's data actually reach the hospital, and when").

### Backend / queueing services

- Replacing `MockTriageApiService` with a real client behind the same
  `TriageApi` interface (see section 11), talking to a backend that itself
  fronts a durable message queue (e.g. SQS/RabbitMQ/Kafka) rather than
  writing directly to a database on request — so a burst of records
  syncing simultaneously from many devices after a regional outage doesn't
  overwhelm the write path.
- **Server-side idempotency enforcement** matching the client-generated
  UUID strategy (section 5.4): `INSERT ... ON CONFLICT (id) DO NOTHING` or
  equivalent, so the server-side contract formally guarantees what the
  client already assumes.

### Scalability

- **Batched uploads** instead of one HTTP request per record, once queue
  depths are expected to regularly exceed a handful of records (e.g. after
  an extended outage or a mass-casualty event) — trading request count for
  slightly higher per-request complexity.
- **Paginated queue draining** (`LIMIT`/`OFFSET` or keyset pagination on
  `getUnsyncedRecords()`) so a queue of thousands of records doesn't get
  pulled into memory as a single list.
- **Backpressure awareness** — if the server responds with a rate-limit or
  capacity signal, the sync engine should back off the whole batch, not
  just the individual failed record.

### Error handling

- **Exponential backoff with jitter**, replacing the current linear
  backoff (section 5.6), to avoid synchronized retry storms across many
  devices reconnecting at once (e.g. after a shared cell tower comes back
  online).
- **A dead-letter state** for a record that has failed beyond a maximum
  attempt count, surfaced to the UI as "needs manual attention" rather
  than retried forever silently.
- **A typed error taxonomy** distinguishing retryable failures (timeout,
  5xx, no connectivity) from non-retryable ones (validation rejected by
  the server, 4xx), so a record that the server will never accept doesn't
  sit in an infinite retry loop indistinguishable from a record that will
  succeed on the next attempt.
- **Conflict handling** for the rare case where a record is edited or
  needs to be superseded (e.g. a paramedic updates a priority level after
  initial submission but before it has synced) — currently out of scope
  since the form only supports create, not edit.

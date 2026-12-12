# CLAUDE.md

Guidance for Claude Code, and for anyone else, working in this repository.

## What this is

Lopecast is an iOS, iPadOS and macOS app, on its way to becoming an iperf3-compatible speed test. It loads its list
of iperf3 servers, pings them over real ICMP, and measures download and upload speed over iperf3 on the one with the
lowest latency. SwiftUI and The Composable Architecture (TCA) on top of a small local Swift package.

## Layout

- `Lopecast/`: the app target (`@main`, scenes, assets, and the Shortcuts actions, which App Intents reads from the
  app's bundle). Kept thin.
- `LopecastPackage/`: all the real code, in ten modules.
  - `ICMP`: ICMP echo over unprivileged datagram sockets. No third-party dependencies.
  - `IPerf3`: an iperf3 client. The protocol's messages (state bytes, cookie, JSON frames, parameters, results),
    pinned by fixtures captured from iperf 3.22.1, and `ClientSession`, one TCP test on Network.framework, tested
    against a fake server on loopback. The server side: `IPerf3Listener` (one test at a time, routes connections
    by cookie, and UDP flows by their handshake), `ServerSession` (one test, TCP or UDP), `ClientRequest` and
    `ServerLimits` (what it refuses, with iperf3's error numbers), `UDPServerReport` (the `--get-server-output` text),
    tested against a fake client on loopback and, opt-in, iperf3's own client (`RealClientTests`). No
    third-party dependencies.
  - `LopecastKit`: the dependency clients of a run, the transfer meter and the pure rules (server
    selection, throughput sampling, error mapping), `ServeService`, which serves iperf3 tests (Pro), and
    `NearbyBrowser`, which finds the devices that do. No UI and no
    TCA.
  - `DesignSystem`: formatting, colors, button and card styles, the speed chart, the share card. Takes plain values.
  - `HistoryFeature`: past results (runs, and served tests on their own), read from the database with `@FetchAll`,
    with a reducer and a sheet, and the Stream Details sheet (per-stream speeds and retransmits, Pro) and the CSV/JSON
    export (Pro).
  - `Persistence`: the app's SQLite database (Point-Free's sqlite-data on GRDB): its tables (saved servers,
    history, the test options) and their migrations, in plain SQL that never changes once shipped, and `CloudSync`, which starts and
    stops their iCloud sync (`SyncEngine`, Pro). Synced tables follow sqlite-data's rules: see `docs/DESIGN.md`.
  - `ServersFeature`: the user's saved servers, the nearby devices in Serve mode, and the choice between them and
    Automatic: the form, the iPad and Mac sidebar, and the iPhone's menu and sheet.
  - `ProFeature`: the Pro unlock: `PurchaseClient` (StoreKit 2, one non-consumable), the `isPro` shared flag and
    the paywall sheet.
  - `ServeFeature`: the Serve screen (Pro): this device as an iperf3 server from Start until Stop, on screen and in
    the foreground, its addresses and port, the client's test and the last one.
  - `LopecastFeature`: the reducer that drives a run step by step, and the screen, with the Test / Serve switch.
- `LopecastUITests/`: XCUITest smoke tests of the app's wiring against the scripted run (`-scriptedRun`, Debug
  builds only).
- `docs/DESIGN.md`: the technical design.
- `docs/icon/`: the app icon's sources (`icon.py` writes the SVGs) and how to regenerate the PNGs.
- `Lopecast/Lopecast.entitlements` (iOS) and `Lopecast-macOS.entitlements`: iCloud (CloudKit,
  `iCloud.cz.silverden.lopecast`) and push. The app is `cz.silverden.lopecast`, signed by team `AXJ7TW34PH`.
- `StoreKit/Lopecast.storekit`: the Pro product for local purchases. Pick it in the Lopecast scheme (Edit Scheme ›
  Run › Options › StoreKit Configuration) to buy and restore without App Store Connect.

## Build and test

Run from the repository root. The package is built and tested with `xcodebuild`, not `swift build`/`swift test`:
SwiftPM on the command line doesn't compile String Catalogs or generate their symbols.

```bash
# All package tests on macOS (run inside LopecastPackage/)
xcodebuild test -scheme LopecastPackage-Package -destination 'platform=macOS' -skipMacroValidation

# One test target, or one suite
xcodebuild test -scheme LopecastPackage-Package -destination 'platform=macOS' -skipMacroValidation \
  -only-testing:ICMPTests
xcodebuild test -scheme LopecastPackage-Package -destination 'platform=macOS' -skipMacroValidation \
  -only-testing:LopecastKitTests/TransferMeterTests

# Package tests on the iOS simulator (run inside LopecastPackage/)
xcodebuild test -scheme LopecastPackage-Package \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest' -skipMacroValidation

# The app
xcodebuild build -project Lopecast.xcodeproj -scheme Lopecast \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest' -skipMacroValidation
xcodebuild build -project Lopecast.xcodeproj -scheme Lopecast -destination 'platform=macOS' \
  -skipMacroValidation CODE_SIGNING_ALLOWED=NO

# The UI test (iOS simulator, scripted run)
xcodebuild test -project Lopecast.xcodeproj -scheme Lopecast \
  -destination 'platform=iOS Simulator,name=iPhone 17,OS=latest' -only-testing:LopecastUITests -skipMacroValidation

# Format and lint (both must be clean before a commit)
./swiftformat.sh && ./swiftlint.sh
```

The tools are pinned in the `Mintfile`; `mint bootstrap` installs them.

## Toolchain

- Swift 6.3 tools version, Swift 6 language mode, iOS 17 and macOS 14 minimum.
- Developed with the latest Xcode (27). CI runs one job on the newest Xcode its runner has, and the committed
  `Package.resolved` files are what that Xcode resolves.
- Every package target enables `NonisolatedNonsendingByDefault` and `InferIsolatedConformances`.
  The package does not use default main-actor isolation: the dependency macros don't allow it.
- No warnings-as-errors in `Package.swift`. CI fails on warnings in this repo's own sources instead.

## Conventions

**Reducers**
- `@Reducer public struct X: Sendable`. The macro adds the `Reducer` conformance; `Sendable` is needed because
  effects capture the reducer's dependencies.
- `@ObservableState public struct State: Equatable`, `public init() {}`.
- `Action: ViewAction` with an `@CasePathable enum View`, plus flat `xxxResponse(Result<T, any Error>)` cases.
- A `Reduce { state, action in switch … }` body, with a blank line before each `return .none`.
- Children: `Scope(\.child, action: \.child) { Child() }`; views: `store.scope(\.child, action: \.child)`.
  Never the `state:` label.
- Share logic with a method on the reducer that takes `inout State` and returns an `Effect<Action>` (one start helper
  for Start and Retry, say), never by sending another action with `.send`.

**Effects**
- `.run { [value = state.value] send in await send(.xResponse(Result { … })) }`.
- One cancel ID type per long-running flow: the run's steps share `SpeedTestId`, so Stop cancels them all at once; the
  IP lookup has its own. `struct FooId: Hashable, Sendable {}` with `.cancellable(id:)`. The effect that starts
  something restartable uses `cancelInFlight: true`.
- Time through `@Dependency(\.continuousClock)`, durations as static constants.
- The package enables TCA's `ComposableArchitecture2Deprecations` trait. Don't use what it or TCA 1.26 deprecate:
  `Effect.concatenate`, `Effect.map`, `.animation()`/`.debounce`/`.throttle` on effects, `store.publisher`,
  `Store.withState`, the reducer-builder `onChange`, `@Reducer(state:action:)`, `store.send(_:animation:)`,
  `store.send(_:transaction:)`, `Effect.transaction(_:)`, `Scope(state:action:)`, and calling `reduce(into:action:)`
  directly. In a `@ViewAction` view, `send(_:animation:)` forwards to the deprecated `store.send`, so it's out too.
- Animation: `await send(.x, animation: …)` in an effect, `withAnimation { _ = send(.x) }` in a view (`@ViewAction`
  warns about `store.send`; `_ =` drops the returned task).
- Never send an action synchronously while another action is being reduced.

**Dependencies**
- `@DependencyClient` structs with `@Sendable` closures; non-throwing endpoints get a default.
- Registered with `@DependencyEntry` in `extension DependencyValues`.
- Interface, live and scripted/test values in separate files.
- A live value that needs other dependencies resolves them with `@Dependency`, not through `init`. The macro's
  `init()` (every endpoint unimplemented) is the test value.
- The reducer owns the flow and every decision. A dependency wraps one piece of I/O, or one piece of concurrency that
  can't live in `State` (the transfer meter's live connection handle). No engine that runs the whole flow.

**Errors**
- Plain `throws`, not typed throws. `any Error` is written out.
- Every error that ends a run is mapped to a `SpeedTestError` in one place, `SpeedTestError.mapping`, which returns
  `nil` for cancellation. The server list and the address lookup never fail a run: the list falls back to the
  built-in one, and a failed lookup only hides the address.

**Views**
- `@Bindable var store` with `@ViewAction(for:)` and `send(…)`. Views are `public` only when another module uses them
  (the app target only needs `SpeedTestScene`).
- Child views take the store (or a scoped store) and read through it, never a copy of `store.state`: observation
  tracks what is read through the store, so a copy stops updating (the live number froze that way).
- `@State` only for plain view-local values, with the initial value at the declaration and never assigned in an
  `init` (in the iOS 27 SDK `@State` is a macro and that pattern doesn't compile).
- Sub-views as `private var x: some View` or small structs; `#Preview` for previews.
- Strings: see **Localization** below. Numbers built in code use `Text(verbatim:)`.
- Accessibility identifiers: `startStopButton`, `serverField`, `pingField`, `downloadField`, `uploadField`,
  `bigNumber` (its label is the phase), `uploadToggle`, `ipField`, `historyButton`, `historyRow`, `historyHiddenRow`, `serverPicker`
  (iPhone), `serverSidebar` (iPad and Mac), `shareButton`,
  `proButton`, `buyProButton`, `optionsButton`, `unlockOptionsButton`, `detailsButton`, `streamRow`,
  `exportButton`, `syncToggle`, `modePicker`, `serveAddress`, `servePortField`, `unlockServeButton`,
  `serveReceived`, `serveSent`, `serveLastReceived`, `serveLastSent`, `serveLastUDPJitter`, `serveLastUDPLoss`, `historyKindPicker`, `historyServedRow`, `findNearbyButton`, `nearbyRow`, `serveStartStopButton`, `jitterField`, `loadedPingField`, `chartPicker`, `udpToggle`, `udpJitterField`,
  `udpLossField`, `udpRatePicker`.

**Localization** (English, the default, and Czech)
- Every user-facing string lives in its module's String Catalog, `Resources/Localizable.xcstrings` (format 1.1,
  processed in `Package.swift`), under a stable key named `area.meaning` (`ping.noReply`, `phase.downloading`),
  never the English text. Each key has a translator comment and both an `en` and a `cs` translation; add both in the
  same change as the code that uses it.
- Use the generated symbols, never string literals: `Text(.pingNoReply)` in views, `String(localized: .pingNoReply)`
  where a `String` is needed, `LocalizedStringResource` to pass text around (a reducer's `AlertState`, say). The
  symbols are internal to their module, so each module localizes its own strings.
- Values inside a sentence go into the key as arguments (`results.count` → `%lld results`); plurals use the
  catalog's plural variants (Czech has one, few and other), not `if` statements.
- Numbers, dates and durations use `FormatStyle` in the user's locale; units are SI symbols ("ms", "s", "km") and
  "Mbps". Functions that format take `locale: Locale = .current`, and tests pin the locale.
- The app target's `InfoPlist.xcstrings` translates the local network permission text and the display name. It's
  also what makes the app declare Czech: iOS picks a language only from the app's own localizations, so without it the
  package's Czech strings are never used.
- Tests that check a translation set `resource.locale` on the `LocalizedStringResource`:
  `String(localized:bundle:locale:)` ignores that locale when it picks the language.

**Tests**
- Swift Testing: `@MainActor @Suite struct XTests`, exhaustive `TestStore`. A test that pins only the end of a long
  path (failover once, Stop mid-upload) may set `exhaustivity = .off` and `#expect` on the final state; the path's
  steps are pinned exhaustively elsewhere.
- Dependencies through the `.dependency(…)` and `.dependencies { … }` test traits, or `withDependencies:`.
- Actions sent and received by key path: `store.send(\.view.startStopTapped)`.
- `TestClock`/`ImmediateClock` for time, `LockIsolated` for capturing calls. Tests never assert on wall-clock time
  and never sleep: control time with a test clock, so a slow machine can't make a test fail or pass.
- A test awaits what it started in its own body (iterate the stream there, or use a task group), never a
  `Task { … }` it then awaits with `.value`: a time limit cancels the test's task, not an unstructured one, so such a
  test hangs instead of failing.
- A suite that uses `TestClock` or `ImmediateClock` gets the `.mainSerialExecutor` trait (`TestSupport`), Point-Free's
  recommended way to test async code: every task runs in order on the main executor, so the clocks' yields can't be
  starved on a busy CI machine. Use the trait, not `withMainSerialExecutor` directly: the switch is process-wide, and
  the trait keeps it on until the last test using it has finished. A suite that creates a `TestStore` gets the trait
  too: a `TestStore` turns the switch on and, when released, puts back what it found, which could switch it off
  under another suite. `TestClock` wakes sleepers on time, so a rule about late wake-ups is tested as a pure
  function, or on `LateClock` (`LopecastKitTests`), an `ImmediateClock` that wakes every sleeper 1 ms late.
- Every test and every assertion must be able to fail for a plausible bug in this repository's code. No
  tautologies: don't restate a literal or a one-line computed property, don't test the standard library or a
  dependency, and don't round-trip our own encoder and decoder when fixtures already pin both directions.
- No overtesting: pin each rule once, at the lowest level that owns it (a parser rule in the parser's tests,
  not again in the session's and the pinger's). Tests at higher levels check the wiring between parts, not the
  rules inside them. Every case of a parameterized test must take a different path through the code.

**Style**
- The file header on every file:

  ```swift
  //
  //  FileName.swift
  //  ModuleName
  //
  //  Created by Premysl Vlcek on dd.MM.yyyy.
  //
  ```
- `public extension X {}` for public API in extensions. `MARK` sparingly.
- No `@unchecked Sendable`.
- HTTPS only: no `NSAppTransportSecurity` exceptions, and SwiftLint's `force_https` rule has no exceptions.

## Commits

- Small commits in the imperative mood. Each one builds and passes its tests.
- Plain messages: no `Co-Authored-By` trailers, no session links, no "Generated with" lines.
- Claude Code doesn't commit, push, tag or create repositories here. It leaves its changes in the working tree,
  shows `git status` and `git diff --stat`, and the maintainer reviews and commits.

## Where decisions are written down

- `README.md`: what the app does, how to run it, and the main trade-offs.
- `docs/DESIGN.md`: the test flow and its rules, the throughput contract, concurrency, the screen states, errors and
  testing. Change the code and this document together.

## Before calling something done

- The package tests pass on macOS and on the iOS simulator, and the app builds for iOS and macOS (commands above).
- `./swiftformat.sh && ./swiftlint.sh` are clean.
- New user-facing strings have an `en` and a `cs` translation.
- The UI test passes on the iOS simulator if the screen or its wiring changed (command above).

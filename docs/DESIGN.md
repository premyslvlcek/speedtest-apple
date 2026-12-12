# Design

The technical design behind Lopecast: how the app is structured, the rules the test follows, and why.

## 1. Principles

- **The reducer owns the flow.** Fetching servers, pinging, choosing, downloading and uploading are steps
  of the `SpeedTest` reducer. Each step's effect does one piece of I/O and sends the result back as an action; the
  reducer decides what happens next. Every decision is in one place and every step is visible in an exhaustive
  `TestStore` test.
- **A dependency wraps one piece of I/O, or one piece of concurrency that can't live in `State`.** The server
  catalog, the address lookup, the ping service and the history client are plain I/O. The transfer meter is the one exception:
  it holds the live connections, races the first byte against the stall timeout and owns the 250 ms tick, none of
  which is a value.
- **Take dependencies for broad, well-maintained infrastructure; write small, domain-critical code yourself when the
  options are unmaintained.** Hence our own ICMP, and TCA and swift-dependencies for the rest.
- **Typed throws pay off in closed, synchronous code where the caller handles every case.** At an async boundary built
  on `URLSession`, Network.framework and streams they add conversions and no safety. The code uses plain `throws` and
  maps every error to `SpeedTestError` in one place.
- **The newest released versions, and each library's current idioms.** Swift 6 language mode, TCA with its 2.0
  deprecations switched on, `@DependencyClient` and `@DependencyEntry`, the Swift 6.2 concurrency features
  `NonisolatedNonsendingByDefault` and `InferIsolatedConformances`.

## 2. Modules

```
App target (iOS universal + macOS)
  └─▶ LopecastFeature ──▶ LopecastKit ──▶ ICMP
          │                            └──▶ IPerf3
          ├─▶ ServersFeature ──▶ Persistence ──▶ sqlite-data (GRDB), LopecastKit
          ├─▶ ServeFeature ──▶ LopecastKit, ProFeature
          ├─▶ ProFeature ──▶ StoreKit
          ├─▶ HistoryFeature ──▶ Persistence
          └─▶ DesignSystem   (also used by HistoryFeature and ServersFeature)
```

| Module | Depends on | Purpose |
|---|---|---|
| `ICMP` | Darwin, Foundation | Sending and parsing ICMP echo requests, usable by any app. |
| `IPerf3` | Foundation, Network | An iperf3 client and server: the protocol's messages, pinned by captures from iperf 3.22.1; `ClientSession`, one TCP test on Network.framework; `IPerf3Listener` and `ServerSession`, the server side. |
| `LopecastKit` | ICMP, IPerf3, Network, swift-dependencies | The dependency clients of a run (live and scripted), the transfer meter, and the pure rules: server selection, throughput sampling, error mapping; `ServeService`, which serves iperf3 tests; `NearbyBrowser`, which finds the devices that do. No UI, no TCA. |
| `LopecastFeature` | LopecastKit, ICMP, HistoryFeature, DesignSystem, TCA | The reducer that drives a run, and the screen. It saves a finished run through `HistoryClient` and never sees where runs are kept. |
| `DesignSystem` | SwiftUI, Charts | Formatting, colors, the button and card styles, the animated number, the speed chart, the share card and its PNG. It takes plain values. |
| `HistoryFeature` | Persistence, ProFeature, LopecastKit, DesignSystem, TCA | The history, the `historyEntries` table read with `@FetchAll`, newest first, capped in the free version; `HistoryClient` (save a run), the reducer and the sheet; the Stream Details sheet, also used by the main screen. |
| `ProFeature` | DesignSystem, StoreKit, TCA | The Pro unlock: `PurchaseClient` (the product's price, purchase, restore, and the entitlement as a stream), the in-memory `isPro` flag, and the paywall sheet. |
| `Persistence` | LopecastKit, sqlite-data | The app's SQLite database: the tables (`savedServers`, `historyEntries`, `testOptions` (one row), all with UUID ids and synced through iCloud; a run's per-stream results are JSON columns) and their migrations, in plain SQL that never changes once shipped. `CloudSync` starts and stops the `SyncEngine`. A migration imports the history file from before the database (`history.json`) once and deletes it after the commit; a file that doesn't decode is left in place. On disk in Application Support; in memory for the scripted run, tests, and if the file can't be opened. |
| `ServeFeature` | LopecastKit, ProFeature, DesignSystem, TCA | The Serve screen (Pro): serving from Start until Stop, on screen and in the foreground, the addresses and the port (per device, not synced), the client's test live and the last one. |
| `ServersFeature` | Persistence, ProFeature, LopecastKit, DesignSystem, TCA | Saved servers and nearby devices: the form and its rules, the list that observes the table (`@FetchAll`), the remembered choice (Automatic or one saved server), the sidebar, the iPhone menu and sheet. |

The app target is thin: the scene and the localized Info.plist texts. The scene creates the root store once, and
prepares the dependencies right before it: the database; for the UI test, the scripted clients and an in-memory
history and database; with
`-iperf3Server <host>` (Debug builds only), a catalog of that one iperf3 server on port 5201; with `-proOwned` (Debug
builds only), Pro as if bought, for trying Pro features such as sync on a device. One
multiplatform SwiftUI target covers iPhone, iPad and native macOS (not Mac Catalyst). The Mac uses a single `Window`,
and the iPad has multiple scenes off, so one window going to the background can't stop a test running in another.

## 3. The test flow

Each numbered step is one effect and one action back into the reducer.

1. **Look up the address**, at the same time as the next step. `ClientIPLookup` asks our demo server for the public
   address (`GET https://iperf.silverden.cz/ip`, answering `{"ip":"…"}`) for the line under the card; it has its own
   effect, so a failed lookup only hides the line, and Stop doesn't cancel it.
2. **Load the servers.** `ServerCatalog` reads `https://iperf.silverden.cz/servers.json` with a 3 s timeout, so the
   hosted servers change without an app update. Anything else (offline, a timeout, a non-2xx answer, a file it can't
   read, or one with no usable server) means the list built into the app. Entries that don't decode, have an empty
   name or host, or ports that aren't a valid range are skipped, and so are repeats. It never fails.
3. **Pick the candidates.** Up to 10 servers in the catalog's order. A server is a name, a host and a range of ports
   (iperf3 runs one test per port, so a host that serves many clients runs a process on each). No servers at all is
   `.noServers`.
4. **Ping.** Each distinct host once, all hosts at once, 5 echo requests 100 ms apart with a 1 s timeout each. The
   result is the median round-trip time and the number of replies. Each host's result is an action, so the list fills
   in as replies arrive.
5. **Choose.** Once every host has answered: servers with at least 3 replies by lowest median, then servers with at
   least 1 reply, then the rest. Ties keep the catalog's order. If nothing replied, the first server is used, with the
   reason "ICMP blocked". The full order is kept for failover. The download starts at once on the first port of the
   chosen server's range.
6. **Download, 15 s** (section 4; Pro sets 5–60 s in Options). Every sample is an action; the stream's end is another.
7. **Upload, 10 s** (Pro: 5–60 s), only when "Measure upload too" is on (off by default, remembered in `@Shared(.appStorage)`). Same
   server, same port. If the upload can't start (another client took the port in between, say), the run still
   finishes, with upload marked unavailable.
   **Ping under load** (free): from each transfer's first byte until it ends, the server is pinged once per 250 ms
   over ICMP (`PingService.loadedPings`: one `Pinger` and one socket for the whole transfer,
   `pingContinuously`, each ping given up after 1 s), unless the server didn't answer the idle ping.
   Each transfer shows the median of its replies; lost ones don't count. The pings stop with their transfer (their own
   cancel ID per direction) and on Stop; a reply that comes back after its transfer has ended stops them too, since a
   transfer that ends right after its first byte can cancel the pings before they've started. **Jitter** is the idle
   ping's mean difference between consecutive replies (RFC 3550's idea, without its smoothing).
8. **UDP** (Pro), when "Measure UDP jitter and loss" is on (off by default, remembered in `@Shared(.appStorage)`;
   whether a run measures it is fixed at Start). After the transfers, whether the upload finished or couldn't start,
   `UDPMeter` runs iperf3's UDP test on the same server and port, 5 s downloading, then 5 s uploading when upload is
   measured, at a fixed rate (1, 10, 50 or 100 Mbps in Options; 1 by default). A download's loss arrives every 0.5 s
   from the phone's own count; an upload's comes at its end, per second, from the server's report
   (`get_server_output`). Each direction ends measured or failed, and neither fails the run: a server that never
   answers the UDP handshake is "Blocked", and its upload isn't tried. Stop during UDP (or the background on iOS)
   ends the run finished, as its transfers have: it is saved, without the UDP direction that hadn't ended.
9. **Save.** A finished run goes to `HistoryClient.save`, which puts it first in the shared history: the server's name
   and host, the median ping and its jitter, both averages, each transfer's ping under load, the UDP rate with each
   direction's jitter and loss, and the address. A
   stopped, interrupted or failed run isn't saved. The history is a JSON array in Application Support: it's small and
   never queried, so a file does what a database would, without the dependency. If it ever needs queries or sync,
   SQLiteData is the next step. The file keeps the keys from before iperf3 (`serverProvider`, `serverCity`), so older entries still read.

**Stop** cancels every effect of the run at once (one cancel ID); ending the meter's stream cancels the transfer, its
connections and the network watch. The partial result is the last sample of whichever transfer was running. Start
straight after Stop begins a clean run: the start effect uses `cancelInFlight: true`.

**Background.** On iOS, the scene going to the background interrupts the run the same way. `.inactive` doesn't:
Control Center and the system's permission prompts make the scene inactive. On the Mac nothing interrupts but Stop.

**Units.** Megabits per second in decimal (10⁶). Values of 100 and above are whole numbers, smaller ones get one
decimal. Ping in whole milliseconds, "<1 ms" below one. Numbers are formatted in the user's locale.

## 4. Measuring throughput

| Piece | Job |
|---|---|
| `ClientSession` (IPerf3) | One iperf3 test: the control conversation, the data connections, and the bytes they moved behind a lock. |
| `IPerf3Transfer` | One transfer as an iperf3 test: connects inside `firstByte()`, starting over while the server turns it away. |
| `TransferService` | The dependency that starts a transfer for a host, a port and a direction, and returns a handle. No clock of its own; the retries wait on the injected one. |
| `ThroughputSampler` | Pure code: turns (time, total bytes) readings into samples. |
| `TransferMeter` | Waits for the first byte against the stall timeout, then owns the 250 ms tick on its injected clock, reads the counter, runs the sampler, and yields samples as an `AsyncThrowingStream`. At the end it lets the transfer finish as its protocol does, for at most the stall timeout. |

- **Time and bytes start at the first byte.** The 15 s (10 s for upload) and every elapsed value count from there,
  and so do the bytes: what was counted before the clock started (the first chunk, and anything that arrived while the
  meter got going) is left out. Connection setup never counts. Before it the screen says "Connecting…".
- **A sample every 250 ms:** elapsed time, total bytes, the current speed over the last second (or over the time
  since the first byte, when that's shorter, so the first samples aren't under-reported), and the average since the
  first byte. Ticks are multiples of the interval from the first byte, so they don't drift; a late wake-up skips the
  ticks it missed instead of reporting them at once. The speeds use the time the bytes were read at, so a late last
  wake-up doesn't count extra bytes over the shorter time.
- **The upload's average leaves out its first second.** Upload bytes count when the network stack takes them (each
  connection keeps four 128 KiB writes in flight, on top of its socket buffer), ahead of what has actually left.
  Measured with the earlier HTTPS client, that head start made a 10 s upload read up to about 5 % high at 140 Mbps,
  and would be far more on a slow uplink. It stays about the same all along, so averaging from 1 s to 10 s cancels it.
  The meter reads during that second but sends no samples, so the screen says "Connecting…" a second longer instead
  of showing the head start as a spike (a 40 Mbps line read 296 Mbps in its first sample).
  The download needs none of this: its bytes are counted as they arrive, in chunks of tens of kilobytes.
- **The result** is the last sample, at exactly the duration. A partial result (Stop, an interruption) is defined the
  same way: the last sample's average.
- **Connections:** iperf3 with 4 data connections (`-P 4`; Pro sets 1–16), the server told a test 15 s longer than
  the transfer, which the meter ends itself.
  Connecting, the parameters and the data connections all happen inside `firstByte()`, so the stall timeout covers
  them, and a firewall that drops the connect is a stall like any other. A connection that fails after the first byte
  isn't retried.
- **The stall timeout is 10 s:** an iperf3 start takes about ten round trips (DNS, the control connection, the
  parameters, the data connections one after another, the test's start), about 6 s on a satellite link.
- **The end:** a transfer that ran its course ends with iperf3's `testEnd` exchange, so a server that takes one
  client at a time is free at once; the meter gives it at most the stall timeout. Stop and failures send
  `clientTerminate` instead.
- **Per-stream results:** the exchange returns the server's results, and the meter reports them after the last
  sample (`MeterEvent.streams`): each stream's average over the server's own test, and, when the server sent
  (download), its TCP retransmits. Upload has none: the app sends and can't read its own TCP counters. A server that
  doesn't answer the ending in time gives an empty list; the run's result stands either way.
- **UDP, the protocol:** a UDP test (`-u`) runs at a fixed rate (`bandwidth`, 1 Mbit/s by default) with one data
  stream. Its parameters add the rate and iperf3's segmentation offload fields, off. The data socket "connects" with
  the 4 bytes "9876" and the server answers "6789" (987654321 from servers before 3.17); there's no cookie. Each
  1400-byte datagram starts with a 12-byte header: the sender's time in seconds and microseconds and its number from
  1 (`UDPDatagramHeader`). The receiver counts by iperf3's rules (`UDPReceiveLedger`): a gap in the numbers is lost,
  a late datagram is out of order and takes a loss back, and jitter is RFC 1889's smoothed change in transit time.
  Each side reports its own counts in the results: the sender its packets, the receiver its packets, jitter and
  errors. All of it is pinned by captures of iperf 3.22.1 in both directions.
- **UDP, the client:** `ClientSession` runs a UDP test with `TestParameters.transport` `.udp`: the control
  conversation is the same, and in place of the data connections it opens one UDP socket and connects it. iperf3
  sends the connect once; the session tries 3 times, 1 s apart on the injected clock, and fails with `udpNoReply`
  when nothing comes back (UDP blocked). That recovers a lost connect, not a lost reply: iperf3's server answers the
  first connect it gets and never again. An upload sends every 1 ms as many datagrams as the time since the start
  allows at the rate, so a late wake-up catches up instead of slowing it. A download counts every datagram after the
  reply, including those that beat `testRunning` to the client (the server starts sending as it sends it), each
  timed when it arrived. Tested against a fake server on loopback and, opt-in, iperf3's own server.
- **A port between two tests:** iperf3 closes its port after every test and opens it again, so the upload that
  follows the download is turned away for a moment: refused, or accepted by the closing port and then reset or closed.
  Its start is tried up to 5 times, 250 ms apart on the injected clock; any other error (a busy server, a timeout) is
  not retried.
- **Failover, before the first byte:** a busy port (iperf3's "access denied": another client's test is running) moves
  to the next port of the same server, as many times as the range allows. Anything else, or a busy last port, moves
  to the next server in the order on another host, once per run (a second range of a host that just failed would
  most likely fail the same way). When there's nowhere left to go, the run fails with the last error: `.serverBusy`,
  `.transferFailed`, or `.offline` when the device is offline.
- **After the first byte:** a lost data connection means `.connectionLost`; a change of the primary network interface
  means `.networkChanged`. Both are interruptions with a partial result.

### Serving (Pro)

The device can be the iperf3 server: `iperf3 -c <address>` from any computer, and other Lopecast devices, test
against it. TCP, and UDP one way at a time, one test at a time, as iperf3's own server runs it.

- **The listener** (`IPerf3Listener`) listens on one port (5201 by default) of every interface and advertises it over
  Bonjour as `_lopecast._tcp` under the device's name. It reads the cookie that starts every connection: with no test
  going, the connection starts one (`ServerSession`); the running test's cookie, while it waits for its data
  connections, joins it; anything else gets iperf3's "server is busy". Unlike iperf3, the port stays open between
  tests. The same port number takes UDP: a UDP test's stream is a flow that starts with iperf3's handshake (no
  cookie), handed to the running test while it waits for one; anything else sent there is dropped. If the UDP port
  can't be opened, TCP tests still run.
- **UDP** (`-u`): the session answers each stream's handshake, and again if the client repeats it (its reply was
  lost). What the client sends is counted by the receiver's rules (§4, "UDP, the protocol"); with `-R` the server
  numbers its datagrams and paces them at the requested rate per stream, every 1 ms on the injected clock, as the
  client's upload does. Its results are the receiver's counts or the datagrams sent, and with `--get-server-output`
  a text report in iperf3's own columns, a line per stream per second (a last stretch under 0.1 s is left to the
  totals), which iperf3's client prints and this app's reads back for the upload's loss graph. The finished test
  keeps the receiving side's jitter, lost and packets: this server's, or the client's from its results.
- **The request** is checked before any data connection opens and refused with iperf3's own error number, so the
  client prints iperf3's message: SCTP, a byte or block count (`-n`, `-k`), omitted seconds (`-O`), a rate limit on
  what the server sends over TCP, UDP both ways at once (`-u --bidir`) and 64-bit datagram numbers are "not
  implemented yet"; UDP this device would send faster than 1 Gbit/s in all, or with no rate, is "larger than server
  limit"; a UDP datagram over 9216 bytes (what macOS and iOS send and receive by default; iperf3 asks for more only
  over loopback, 1460 bytes on Ethernet and Wi-Fi) is "block size invalid"; more than 80 s (the demo server's cap)
  or no time at all exceeds the maximum duration; streams outside 1–128 and TCP writes outside 1 B–1 MiB are
  iperf3's own limits.
- **Time limits** (`ServeMeasurement`, on the injected clock): no first byte within the stall timeout (10 s) after the
  request, or a test still going a stall timeout after the length it asked for, is ended, and the client is told
  (`SERVER_TERMINATE`).
- **Sampling** follows §4: every 250 ms from the first byte, each direction on its own (`--bidir` has two). What this
  device sends counts as the network stack takes it, so, as for an upload, its first second is left out of the
  samples and the average. The result is the average from the first byte (or the warm-up's end) to the client's
  `testEnd`.
- **Retransmits:** an app can't read them. The server reports each stream's as unknown (-1) and, when it sent,
  `sender_has_retransmits` 0, as iperf3 does where it can't read them, so the client shows no retransmits column
  instead of adding up the -1s.
- **Addresses shown:** Wi-Fi, Ethernet and hotspot (`en…`, `bridge…`), IPv4 first; not cellular, VPNs, self-assigned
  IPv4 or link-local IPv6.
- **The screen** (`ServeFeature`): a Test / Serve switch at the top, locked while a run or a client's test goes on.
  Serve listens only after Start Serving (the bottom button, like Start on the Test screen), and only with Pro
  (without it, the screen says what serving is and opens the paywall; buying Pro shows Start, it doesn't serve).
  It stops on Stop Serving, on leaving the screen and in the background, so a client is told at once rather than
  timing out; nothing restarts it on its own, and back in the app Start shows again. While serving, the iPhone and
  iPad stay awake, since a locked screen sends the app to the background. The port (5201) is per device and not
  synced: a port taken by another app, or a firewall rule, is that device's.
- **History:** a test that ran to its end is saved as a `historyEntries` row with `receivedMbps` and `sentMbps` (one
  or both set; a run has neither) and the client's address as `serverHost`. A test that ended early isn't. The run
  columns that must hold a value hold an empty name and a download of 0, which nothing shows for a served test.
  History shows runs or served tests, never both (their numbers mean different things), with a Tests / Served switch
  that opens on the main screen's mode; each kind has its own free limit, Clear and export. A UDP test also keeps
  its jitter and loss (`udpJitterMilliseconds`, `udpLossPercent`, none when no datagram arrived); the Serve screen's
  last test shows them as two rows, and History's served row on a line under its speeds.
- **Nearby** (free): the server list's Nearby section (the sidebar on iPad and Mac, the menu on iPhone) lists the
  devices advertising `_lopecast._tcp`, found with `NWBrowser` (`NearbyBrowser`). Each is resolved to its
  `Name.local` host and port with DNS-SD (`BonjourResolver`), which sends nothing to the device: Network.framework
  resolves a service only by connecting to it, which would be an iperf3 connection without a cookie. A picked device
  is measured like a saved server (pinged, then tested on its port) and isn't remembered between launches. The list
  looks only after the user taps Find Nearby Devices (`findsNearby`, remembered), so the local network prompt comes
  from that tap; a denial shows where to allow it.
- **macOS sandbox:** `ENABLE_INCOMING_NETWORK_CONNECTIONS` (the `network.server` entitlement). `NSBonjourServices`
  lists `_lopecast._tcp`, and the local network text covers serving.

## 5. Concurrency

- The hot path never goes through the reducer. `NWConnection` callbacks add to a counter behind `OSAllocatedUnfairLock`;
  the transfer meter reads it every 250 ms and the reducer gets one action per sample.
- The pinger and the transfer meter take a clock, so tests use a test clock and never wait for real time.
- The first-byte race is decided by what happened, not by which task finished first: a real connection error always
  wins, and a timeout counts only if it was the timeout that cancelled the connections.
- Cancellation is cooperative throughout. Each step is a structured effect; sockets are closed, requests cancelled
  and the path monitor stopped when the effect is cancelled, which tests verify with fakes that record it.
- Swift 6 language mode with no `@unchecked Sendable`.

## 6. The ICMP module

- `EchoMessage` builds echo requests (IPv4 type 8 with an RFC 1071 checksum; IPv6 type 128, checksum left to the
  kernel) and parses replies (IPv4: the IP header is stripped by its length nibble; IPv6: no header).
- `Pinger` resolves the host with `getaddrinfo` (`PF_UNSPEC`, `AI_DEFAULT`), opens a `SOCK_DGRAM` socket that is
  `connect()`ed to the target, picks a random identifier and payload token, and reads replies with a
  `DispatchSourceRead` that timestamps each one in the handler.
- `PingSession` is the matching and timeout logic as a pure value type, tested without any socket; the pinger is
  tested against a fake socket and against the real loopback on IPv4 and IPv6.
- `Pinger.pingContinuously` keeps one socket open and pings once per interval until its caller is cancelled,
  reporting each request as its reply arrives or as lost once its timeout has passed. The same session matches the
  replies; it forgets each request once its timeout has passed, so the 16-bit sequence numbers can wrap safely.

## 7. The screen

- A phase label in sentence case ("Pinging 5 servers…", "Connecting…", "Downloading · 7.4 s"), a big number with the
  live speed, and a Swift Charts area graph of the current transfer. When the test ends, the big number shows the
  download average and the graph the download with a dashed line at the average.
- The big number, the elapsed seconds and the Download and Upload rows count smoothly between samples (an `Animatable`
  view, linear over the sample interval), so the number and its row agree once each count ends. The graph's newest point
  grows the same way; the y axis steps through round values (1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10 × 10ⁿ), so it doesn't
  move with every sample. All of it is off under Reduce Motion.
- One card: server, ping, jitter, download, upload (shown only when upload is measured), and ping under load
  ("↓ 48 ms · ↑ 95 ms"; VoiceOver reads "48 ms during download, 95 ms during upload"). A run with UDP adds UDP jitter
  and UDP loss in the same form; a failed direction reads "Failed" in its place, and a server blocked both ways reads
  "Blocked" once.
- The graph shows speed while a run goes on, and the UDP loss while UDP runs. Once it has ended, a small
  Download | Upload | Ping | UDP switch above the graph,
  in a row kept empty until then (so nothing moves when it appears), shows either transfer with its own average, or the
  ping graph (Pro; without it the switch opens the paywall): every reply under load as a dot, the download's then the
  upload's on one axis in their colors, over a dashed line at the idle ping, labelled; or the UDP graph (Pro): the loss of every
  stretch as a bar, the download's 0.5 s ones then the upload's seconds, from 0 to at least 5 %, a stretch without loss
  a faint sliver so it reads as measured. It shows only what the run measured, and not at all with nothing to switch
  to.
- The Download (and Upload) row shows the current speed during its transfer and the average after it, as the brief
  describes the download field. At accessibility text sizes a row stacks its value under its title and wraps it.
- The "Measure upload too" switch sits below the card, then "Measure UDP jitter and loss" (Pro: without it, a lock, and
  the switch opens the paywall); both are disabled during a run.
- Start/Stop is pinned outside the scrolling content, so it's always in the same place. Its title follows the run:
  Start, Stop, then Run Again once a run has ended (finished or not), or Try Again after a failure. Button fills keep
  white text at 4.5:1 or more in light and dark mode.
- **Servers:** the next run measures **Automatic** (the hosted servers, fastest by ping) or one **saved server** the
  user picked; saved servers never join Automatic's ping race, where a server on the LAN would always win. A picked
  server skips the catalog: the run pings it and measures it. The choice is remembered between launches, and a choice
  whose server is gone counts as Automatic. A saved server is a name (the host when left empty), a host and one port
  (5201 by default); the form refuses a URL, a path, spaces or a port after the host, and a port outside 1–65535.
  Rows have UUID ids, ready for iCloud sync. The choice can't change during a run.
- **Layout:** one column in compact width (iPhone, iPad Split View), with a Server menu (Automatic, the saved servers,
  Manage Servers…) that opens a sheet to add, edit and delete; in regular width (iPad, an open iPhone Duo) and always
  on the Mac, a servers sidebar (choose a row; + to add, context menu or swipe to edit and delete) next to two panes:
  the measurement and the button on the left, the upload switch and the pinged servers on the right. The measurement pane takes the space; the servers pane stays at most 320 pt wide. The rule reads the
  horizontal size class, not the device type. On the Mac the button is a large prominent push button, and a Test menu
  mirrors it on ⌘R (Start Test, Stop Test, Run Test Again, Try Again) and opens History on ⌘Y. While the history sheet
  is open both are disabled, except that ⌘R still stops a run.
- Under the card, one quiet line: "Your IP 203.0.113.7", with " · provider" when the lookup knows it (ours doesn't).
- **Pro:** one non-consumable, `cz.silverden.lopecast.pro`, with Family Sharing. A "Pro" toolbar button opens the
  paywall (what Pro adds, Buy with the App Store's price, Restore) and hides once Pro is unlocked; a Pro limit opens
  it too. Never at launch. The screen follows StoreKit's entitlement for as long as it's open (current entitlements,
  then `Transaction.updates`), so a purchase on another device, a refund or Family Sharing turned off show up at
  once; `isPro` isn't stored, StoreKit is the source of truth. `Transaction.updates` never reports a purchase or a
  restore made in the app itself (StoreKit gives those only to their caller), so the paywall sets `isPro`: on after
  a purchase, and from the answer after a restore. A purchase that goes through closes the sheet; Ask to Buy says
  it's waiting; a cancel changes nothing; a failure says so in one line, no alert.
- **Free limits** (`ProLimits`, checked in the reducers that own them, never in views): one saved server and the
  newest 20 runs in History. + past the limit opens the paywall instead of the form; servers already saved (before a
  refund, say) stay usable. History stores every run and the free version shows the newest 20, with a last row
  "N older runs · Show with Pro" that opens the paywall; buying brings them back at once. Clear deletes the hidden
  runs too. A paywall opened by a limit says which one, above what Pro adds.
- **Options** (toolbar, slider icon; disabled during a run): parallel streams 1–16, download and upload length
  5–60 s each, stored as one row of the database (`StoredTestOptions`, a fixed id, clamped on read), so they sync
  like the rest and Reset reaches the other devices too. There's no row until the user first changes them; each
  change reads and writes the row in one transaction, so quick taps build on each other. Start fixes the run's
  options (`runOptions`): the stored ones with Pro, `TestOptions.standard` (4 streams, 15 s, 10 s) without, so
  options kept from before a refund don't apply. The free version sees the standard values, locked, and "Unlock with
  Pro". The chart's time axis and the upload switch's footnote follow the options. The sheet also holds the iCloud
  switch (below).
- **iCloud sync** (Pro): saved servers, history and the test options sync through the user's private iCloud database
  (`iCloud.cz.silverden.lopecast`) with sqlite-data's `SyncEngine`, made at launch and never started by itself.
  Sync runs when the user has Pro and the switch in Options is on (`syncsWithICloud`, on by default). The screen
  watches both (`Shared.publisher`) while it's there, so a purchase, a restore, a refund, Family Sharing ending or
  the switch starts or stops it at once (`CloudSync`). Stopping keeps everything on the device; edits made while
  stopped aren't sent later. Conflicts: the last edit of each column wins. The scripted run never syncs, and if
  the engine can't be made the app runs without it. Schema rules for synced tables: UUID primary keys, no
  `UNIQUE` columns, and every column added after release nullable or `NOT NULL ON CONFLICT REPLACE DEFAULT …`,
  since a device on an older version sends records without it; columns and tables are never removed or renamed.
- **Stream Details** (Pro): a finished run gets a Details button beside Share, and a History row with details opens
  them when tapped. A sheet lists each stream per direction: its speed, a bar against the fastest stream, and for
  download its retransmits, with the total in the footer. Every run records them, so buying Pro shows them for past
  runs too; without Pro both open the paywall. Runs from before they were recorded (and runs whose server didn't
  answer the ending) have none: no button, and their row doesn't react.
- **Export** (Pro): History's toolbar has Export, a menu with CSV and JSON that opens the share sheet
  (`HistoryExport`, a `Transferable` written only when the sheet asks). Every stored result of the kind on show,
  newest first, in a form a spreadsheet or a script reads in any locale: UTC ISO 8601 dates, dots for decimals,
  English column names. CSV (RFC 4180) has one row per result; JSON (`version` 1) adds each run's streams. Served
  tests have their own columns (date, client, received and sent Mbps, UDP jitter and loss) and JSON key
  (`servedTests`), so no file mixes
  the kinds. Without Pro the button opens the paywall.
- **Share:** a finished run gets a Share button beside Run Again, and every History row a Share action (context menu
  and leading swipe). It shares a square PNG, 1080 px a side, drawn only when the share sheet asks for it
  (`SharedResult`, a `Transferable`): the Lopecast mark, the date, the download big, the upload and the ping, and the
  server's name. Always dark, so it looks the same in every feed. No address or provider: a picture posted somewhere
  shouldn't say where it was taken. Free.
- A History button in the toolbar opens a sheet with the finished runs, newest first: server, date, download (and
  upload), ping, the higher of the two pings under load ("95 ms loaded"; the export keeps both and the jitter), the
  UDP test's higher loss and higher jitter of its directions on a line of their own (a served UDP test's, its one
  direction's) and the address. Swipe to delete a row; Clear asks first, then deletes every result of the kind on show (served tests are listed apart, see Serving). Done sits on the
  trailing side and Clear on the leading side, as the HIG places them. The main screen itself stays the brief's
  single screen.
- **Shortcuts and Siri** (free; App Intents in the app target, `LopecastShortcuts.swift`): **Run Speed Test** opens the
  app and starts a run as Start does, from the Test screen (`runRequested`); it leaves a run or a client's test going
  on alone. **Get Last Result** answers without opening the app: the newest finished run (`LastRun`) as a value for
  the next action (date, server, speeds in Mbps, ping in ms) and a sentence for Siri ("Download 412 Mbps, upload 88
  Mbps, ping 6 ms."); with Pro also the higher ping under load and the UDP test's higher loss and jitter, as History
  shows them. Both ask StoreKit for Pro first: the app's flag is set only once its screen has appeared, and a run
  started by a launch through the shortcut would otherwise leave out its Pro parts. Both
  have Siri phrases and Spotlight tiles (`AppShortcuts.xcstrings`); the app target's `Localizable.xcstrings` holds
  the actions' names.
- Below: the pinged servers, filling in live with their address and ping; the chosen one is marked.
- **States:** idle; loading servers and pinging; finished; interrupted, with the partial average and the reason; degraded,
  with an inline note (ICMP blocked); failed, with an inline message and Try Again.
  No modal alerts.
- On iOS the screen stays awake during a test and a haptic marks the end. VoiceOver reads values with units ("6 ms,
  3 of 5 replies" rather than "3/5") and announces the end of a run once: the averages, the reason it stopped with what
  was measured, or the error. Dynamic Type, light and dark mode are respected; numbers and units never split across
  lines.
- **Localization:** English (the default) and Czech. Strings live in each module's String Catalog under stable keys
  and are used through Xcode's generated symbols; plurals use the catalog's variants (Czech has one, few and other).
  The app target's own `InfoPlist.xcstrings` translates the permission texts and is what makes iOS offer Czech at
  all; its `Localizable.xcstrings` and `AppShortcuts.xcstrings` translate the Shortcuts actions and Siri phrases,
  which App Intents reads from the app's bundle.

## 8. Errors

| Kind | Cases | What the user sees |
|---|---|---|
| Degraded (the test goes on) | some pings time out; no ping replies at all | an inline note |
| Interrupted (partial result) | Stop; background on iOS; network changed; connection lost | the partial average and the reason |
| Failed | offline, no servers, server busy, transfer failed | an inline message and Try Again |

| Phase | What happened | Result |
|---|---|---|
| Server list | anything | the built-in list |
| Address lookup | anything | the address line stays hidden |
| Transfer, before the first byte | the port is busy | the next port, then another host once, then server busy |
| Transfer, before the first byte | refused, reset or closed while iperf3 reopens its port | retried up to 5 times, 250 ms apart |
| Transfer, before the first byte | any other error, or 10 s without data | another host once, then transfer failed |
| Transfer, after the first byte | a data connection fails | connection lost |
| Transfer, after the first byte | the primary interface changed | network changed |

## 9. Testing

- **ICMP:** packets against bytes captured from real replies; the matching logic as a pure type; the pinger against
  a fake socket and the real loopback, including three pingers running at once.
- **LopecastKit:** server selection tables (the candidates, ranking, ties, and failover: the next port of a busy
  server, another host once); the catalog file, and the catalog and address lookup through a stubbed `URLProtocol`,
  including every way the catalog falls back to the built-in list; the error mapping; the sampler; the transfer
  meter's sampling, the bytes before t0, failures, interruptions, and both rules of the first-byte race (a real error beats a coinciding timeout; a byte after the
  timeout cancelled the connections is a stall), against a test clock; the upload's warm-up on a clock that wakes
  late, as a real one does; the ending (finished before it's cancelled, a server that never answers it, none after a
  failure); and which errors the iperf3 connect retries.
- **IPerf3:** the codec against captures from iperf 3.22.1, and `ClientSession` against a fake server on loopback.
  Two opt-in suites run against a real `iperf3 -s` when `IPERF3_SERVER` names its host: the whole conversation in
  each direction, and a download then an upload at once on one port, which has to retry and whose endings return
  every stream's results.
- **LopecastFeature:** exhaustive `TestStore` tests for the run from Start to the chosen server, the transfers,
  failover to the next port and to another host, Stop while connecting, downloading and uploading, background, retry and the upload switch, with fakes
  for every dependency. A dependency a test didn't provide fails the test if the reducer calls it. The screen's text
  and the graph's data are tested as plain functions of the state. Which runs are saved, and what an entry holds, is
  recorded by a fake `HistoryClient`.
- **ServersFeature:** the form's rules as a pure function; saving a new server and editing one, choosing, and
  deleting the chosen server, against an in-memory database each test gets; a choice whose server is gone. The run on
  a picked server, with the catalog unimplemented, is a LopecastFeature test.
- **HistoryFeature:** the live client saving a run the list shows first (its streams included), deleting a row, Clear
  with its confirmation (of the kind on show only), the Tests / Served switch with each kind's own free limit, Done,
  and a row's Stream Details and Export with and without Pro, against the in-memory database every test gets; the
  export files of both kinds byte for byte.
- **Sync:** the sync engine accepts the schema (it rejects one it can't sync when it's made), and the screen starts
  and stops sync as Pro and the switch change, against a fake `CloudSync`. CloudKit itself is checked by hand on two
  devices.
- **ProFeature:** the paywall against a fake App Store: the price, no price, a purchase that goes through, pending,
  cancelled and failed, a restore that finds nothing and one that unlocks Pro. The main screen following the
  entitlement and opening the paywall are LopecastFeature tests; each free limit is tested in the feature that owns
  it (ServersFeature, HistoryFeature). StoreKit itself is checked by hand with
  `StoreKit/Lopecast.storekit`.
- **Persistence:** the history file imported once, with the keys from before iperf3, and deleted; a file that
  doesn't decode kept and nothing imported.
- **UI test:** one smoke test of the real app, launched with `-scriptedRun` (Debug builds only): the four dependency
  clients (servers, address, ping and the meter) are swapped for their scripted versions and the history is kept in memory, so a run takes a few seconds
  with no network or ICMP, and never touches the saved history. It checks only the wiring no package test
  can: a run fills the three fields and the address, and the run lands in the history. What a run
  does, Stop included, is pinned in the reducer tests.
- **Time:** tests never sleep or read the wall clock. They use `TestClock` on the main serial executor, so a slow CI
  machine can't make a test pass or fail.
- **CI:** the newest Xcode on the runner; the package tests on macOS and the iOS simulator, the iOS and macOS app builds,
  the UI test (its screenshot is kept as an artifact), and lint. Every job fails on a compiler warning in this
  repository's sources.

## 10. Smaller decisions

- **NAT64.** Addresses come from `getaddrinfo` with `PF_UNSPEC` and `AI_DEFAULT`, which synthesizes IPv6 addresses on
  IPv6-only networks; ICMPv6 is handled throughout, and `NWConnection` resolves iperf3 hosts the same way. If a
  carrier's NAT64 doesn't pass ICMPv6, no server answers and the app uses the first one, saying why.
- **HTTPS for everything but the test itself.** The server list and the address lookup go over HTTPS with no App
  Transport Security exception. iperf3 is plain TCP, as every iperf3 server speaks it.
- **Honest counters.** iperf3 sends random bytes that nothing compresses; the current speed is never shown below zero.
- **What the app doesn't do.** It doesn't send results anywhere, keeps no cookies or cache, and makes one server-list
  request and one IP lookup per run, with no automatic retries of either.
- **Upload is opt-in.** The brief's test is the 15 s download, so that's what Start runs; "Measure upload too" adds a
  10 s upload on the same server and is remembered (`@Shared(.appStorage)`).


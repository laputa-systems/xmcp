# XMCP-0: first modern stdio fixture

## Locked inputs

| Role | Exact revision | Notes |
| --- | --- | --- |
| Modern protocol | [2026-07-28 schema](https://github.com/modelcontextprotocol/modelcontextprotocol/blob/5f5440bb26a62e2cf3440b92da5a667efa03b267/schema/2026-07-28/schema.ts) | Normative [base protocol](https://modelcontextprotocol.io/specification/2026-07-28/basic), [stdio](https://modelcontextprotocol.io/specification/2026-07-28/basic/transports/stdio), and [discovery](https://modelcontextprotocol.io/specification/2026-07-28/server/discover). |
| Legacy protocol | [2025-11-25 schema](https://github.com/modelcontextprotocol/modelcontextprotocol/blob/38c84e9f93ad191d9eb26d92b945d17bd0efcaf3/schema/2025-11-25/schema.ts) | Not implemented. |
| Modern SDK comparator | [TypeScript SDK be37b5c](https://github.com/modelcontextprotocol/typescript-sdk/tree/be37b5cdb5842d3ba256162956489f1fdc06ab3a) | Preserve that checkout's [pnpm lock](https://github.com/modelcontextprotocol/typescript-sdk/blob/be37b5cdb5842d3ba256162956489f1fdc06ab3a/pnpm-lock.yaml); not executed in this slice. |
| Legacy SDK comparator | [TypeScript SDK v1.29.0, e12cbd7](https://github.com/modelcontextprotocol/typescript-sdk/tree/e12cbd7078db388152f6e839abdbe09ba01f3f32) | Dev-only, not executed. |
| Independent conformance | [42652fa integration guide](https://github.com/modelcontextprotocol/conformance/blob/42652fa94e5797dab97380c765564ecb2d4ccbbe/SDK_INTEGRATION.md) | Dev-only, not executed. |
| XSH products | [cab827e3 release](https://github.com/laputa-systems/xsh/releases/tag/release-cab827e3268a81ba44ec514440fc9846ed4002d0) | Exact asset URLs, lengths and SHA-256 for three native targets in [sources.lock.json](../sources.lock.json). |

## Slice and evidence

| Surface | Status |
| --- | --- |
| JSON-RPC object envelope, ID, result/error shape | Compiler-checked request and response helpers. No generic schema completeness claim. |
| Modern per-request version and capabilities | Fixture implemented. Unsupported revision returns `-32022`, missing metadata `-32602`. Server does not rely on earlier discovery. |
| Discover, ping, tools/list and tools/call | One synthetic echo tool; no feature advertisements for resources, prompts or extensions. |
| stdio server | Bounded 64 KiB input frame, incremental byte reads, UTF-8 validation and immediate output flush. Unfinished and oversized frames terminate with stderr only. |
| Client | Pure request/response helpers and fixed finite subprocess example. Persistent duplex transport, asynchronous cancellation, notifications to clients, timeout and cleanup policy beyond the fixture remain open. |
| HTTP, auth, legacy, full JSON Schema, parity benchmarks | Not implemented or measured. Do not infer SDK tier or qualification. |

On native Linux x86-64, the release's raw xsh and xsht matched their published
digests and inspected as static PIE executables. Its runtime executed a real local
subprocess smoke with the wire and server bodies concatenated for the read-only
executor: result flushed before EOF, tools listing before discovery, an ignored
notification, UTF-8 split across writes, unsupported version, malformed JSON,
legacy initialize refusal and clean EOF. Oversize and incomplete input each exited 1
without stdout. This isolates language and wire behavior; it is not a receipt
for the repository's multi-file formatting, lint or native test admission.

The exact multi-file candidate was then checked natively on Linux x86-64
with the locked musl binaries. Runtime admission, formatting, check and lint
passed (zero lint findings and one note on retaining independent test
deadlines). The four named stdio tests passed, without skips. The real example
client exercised its local server and printed `Hello from XSH`. Those initial commands were invoked directly. A separate Buildlib run then
verified merged main `4a0c24107fc90db6e9d0a1f03f801970121bac2e`
on Linux x86-64 musl with the locked XSH pair and the
[Buildlib runner release](https://github.com/laputa-systems/buildlib/releases/tag/release-7e4ac4b5bb2befca002e2af178f3319c637d27a1).
The runner ZIP SHA-256 was
`e7ac82d06ef216b5498212bfa74534119ee139e87c37be4ce9de5250abda889b`.
From the XMCP checkout, run:

```sh
XSH_MODULE_PATH='' XSH_PREPARED_CACHE=off xsh /path/to/buildlib.xsh check dev --json
```

That command returned exit 0, `ready: true` and five passed checks:
runtime admission, fmt, check, lint and stdio. The current stdio check selects
four exact tests and fails on skips. This is not hosted CI or a qualification
result for macOS or Linux arm64.

Next: use the verified Buildlib profile for hosted checks, and materialize the
locked TS comparator from an approved dev runtime. Run both directions over
local stdio before closing XMCP-1. Inspect the current XSH
API for a cross-platform, bounded, bidirectional child channel. The first pin
has byte stdin for finite child captures and explicit fd reads and writes; this
slice has not established an owned duplex spawn API. Do not use a shell shim
as the production transport. Defer other target claims until actual native runs.
No license is selected by this work; resolve project license before distribution.

## Exact SDK comparison handoff

Admit the owned Node 26.14.0 native asset and the upstream workspace's
pnpm 10.26.1 using the fleet's normal verified tool and locked package
process. The ambient Node/pnpm did not match these pins and no admitted
pnpm store was present. The comparator is a private workspace, not a
published runnable root package. Use its pinned lock and approved store
with frozen offline install and scripts disabled; don't use the upstream
public registry configuration or `npx`. Build only the needed core,
client, and server packages so their ESM stdio entry points are present.

1. Use the exact official client over stdio against the XSH server. Even
   this SDK v2 revision defaults to legacy initialization: explicitly set
   `versionNegotiation.mode = { pin: "2026-07-28" }` and assert
   `getProtocolEra() === "modern"`. Discover, list, then call echo with
   deterministic Unicode input and assert the exact response.
2. For the reverse leg use the official server's `serveStdio` and
   `McpServer.registerTool` with a fixed local echo fixture. Until a
   persistent XSH connection exists, send one bounded modern request per
   trusted child and validate the returned ID and result with the XSH wire
   helpers. Bound each child, close stdin, reap it and assert no extra
   stdout messages. This tests wire interoperability, not persistent
   duplex behavior.

Neither direction has been executed; the provider inputs above are still
required. The local native XSH fixture does not substitute for this gate.

## Native child I/O prerequisite

On the locked Linux x86-64 runtime, a plain owned child spawned and waited
successfully. Its `ProcessHandle` does not expose incremental stdin, separate
stdout/stderr streams, or stdin half-close; probes for those methods were
rejected by the XSH checker. The live
[XSH process contract](https://github.com/laputa-systems/xsh/blob/2608423fc1cfdc15974f9bc18dd0e9e65dcab843/docs/SPEC.md#117-spawn-wait-and-cancel)
also does not document those capabilities. `run.stream` is stdout-only;
`run.capture` accepts finite predetermined input. Neither is a persistent
request/response transport.

A native acceptance case should send a request, consume its reply before
sending the next request on the same child, drain stderr separately, then
half-close stdin and reap after final stdout/EOF. Broken pipes, blocked I/O,
timeouts, cancellation and scope exit must have bounded cleanup. Keep finite
reverse-direction SDK tests separate from this gate. Do not add a shell or
foreign-language production transport.

## Handoff 2026-12-20

On the #4 integration with main, the digest-verified Linux x86-64 musl pair
and the Buildlib runner above passed all five dev checks, all six named
native stdio tests with no skips, and the real example client printed
Hello from XSH. No hosted or cross-SDK checks ran.

XMCP is paused at the typed stdio slice. The deliverable in #4 is an explicit
application-owned registry with typed pure decode, invoke and encode
callbacks. It advertises input/output schemas and structured results; the
application decoder, not the schema, checks arguments. The two-tool example
imports the library, and the default echo example remains available. Do not
infer full JSON Schema support from the advertised metadata.

### Resume in this order

1. **External interoperability.** Keep the recorded source oracle
   be37b5cdb5842d3ba256162956489f1fdc06ab3a until a replacement has an actual
   equivalence receipt. The published official split client/server/core
   packages at 2.6.0 (source tag fae78de4, one commit behind) are a promising
   dev-only alternative to the monorepo. The one source change waits for
   asynchronous client extensions before discovery; the scope without
   extensions appears unaffected, but has not been executed. Pin the
   runtime and the complete package closure through the usual owned
   admission path before installing. At handoff, the owned mirror lacked
   the exact SDK packages and several pinned dependencies, including zod,
   OpenTelemetry API, cross-spawn, eventsource-parser and jose. The published
   route does not require pinning a monorepo pnpm or tsdown build. Force the
   modern protocol and assert the negotiated era. Execute the official
   client against XMCP and the XMCP client against the official server.
   A finite reverse probe is valid wire evidence but not persistent duplex.
2. **Generic owned child I/O.** Track
   [XSH #896](https://github.com/laputa-systems/xsh/issues/896). The proof
   must exchange a dynamic second request before EOF, keep stderr separate,
   half-close stdin explicitly, and fail/reap within a bound. Consume an
   exact qualified XSH release. Do not add a shell or foreign-language
   production shim.
3. **Application SDK.** Keep the pure registry usable without filesystem
   effects. A prototype split pure frame planning and result encoding from
   an explicit application procedure with filesystem/error effects. On the
   locked XSH runtime, a single native server handled six live requests
   before EOF against a fixed FsRoot-relative source lock (64 KiB cap, no
   client-controlled path), plus separate failure tests. That was a flattened
   source experiment, not an integrated split-module implementation or
   cross-SDK qualification. Rebuild that slice on top of the merged
   registry, wire the test into Buildlib, and investigate schema derivation
   only after a real tool shows which boilerplate is worth removing.

One separate native prototype accepted string and integer request IDs and
proved that "7" and 7 do not correlate, including an escaped Unicode ID
in an error response. It passed seven native tests on the same pinned
runtime; it is not part of this merge. Resume by extending the typed
request and response ID surface without coercing numeric or string IDs.

The current source remains XSH-only in production. Hosted CI, other native
targets, official cross-SDK tests, a persistent XSH-client dialogue, and
comparative performance are unqualified. Do not roll out a consumer based
on this handoff. Use the pinned development profile and the real examples
to re-establish the baseline before extending it.

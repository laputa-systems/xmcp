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
client exercised its local server and printed `Hello from XSH`. This invokes
the profile's commands directly; the Buildlib profile runner was not used.

Next: run the profile through an admitted Buildlib runner, then materialize the locked TS comparator from an approved dev runtime and run both
directions over local stdio before closing XMCP-1. Inspect the current XSH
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

# Roadmap

## Status

**Tier 2; paused after the typed stdio slice.** The bounded native fixture
and the application-owned pure tool registry from
[#4](https://github.com/laputa-systems/xmcp/pull/4) are the handoff baseline.
The pinned development profile covers native Linux x86-64 musl; it does not
establish official SDK interoperability or qualify other platforms.

Keep XMCP-1 open. When work resumes, start with the
[handoff](groundwork.md#handoff-2026-12-20): run both official TypeScript
interoperability directions, and consume the upstream owned child-I/O
capability from [XSH #896](https://github.com/laputa-systems/xsh/issues/896)
for a persistent XSH client. Keep genuinely useful application handlers
separate from pure wire processing. Defer HTTP, auth, legacy and extensions.
The [Fleet Creed](https://github.com/laputa-systems/stuff/blob/main/docs/charter.md)
governs decisions; this downstream work does not override Tier 1 XSH priorities.

## Campaign: native XSH MCP client and server

### Mission and boundaries

Build a small, general-purpose, open-source MCP SDK and executable server/client tooling in one repository. Own the wire protocol and idiomatic application interface in XSH; achieve core feature parity with the official TypeScript SDK without inheriting its framework, runtime or dependency architecture. Both client and server are first-class deliverables. Applications can embed the SDK without running a daemon or shelling out to a separate MCP process. A thin optional CLI uses the same SDK. An executable example server must be useful without Node, Python, a package manager, a database or an agent host.

- Normative authority: [MCP 2026-07-28 specification](https://modelcontextprotocol.io/specification/2026-07-28), its schema and applicable referenced RFCs. Preserve a version-specific adapter for [2025-11-25](https://modelcontextprotocol.io/specification/2025-11-25).
- Golden implementation: [official TypeScript SDK v2](https://github.com/modelcontextprotocol/typescript-sdk/tree/main), with v1.x as the legacy oracle; pin exact release/commit and lockfiles. A disagreement is investigated against the specification, never silently copied.
- Official independent gates: [conformance suite](https://github.com/modelcontextprotocol/conformance), [SDK integration guide](https://github.com/modelcontextprotocol/conformance/blob/main/SDK_INTEGRATION.md), [JSON-RPC 2.0](https://www.jsonrpc.org/specification), [JSON Schema](https://json-schema.org/specification), [MCP extensions](https://modelcontextprotocol.io/extensions). Audit upstream SDK tier criteria before claiming a tier. Fleet Tier 2 is independent of MCP SDK tiering.
- XSH runtime and standard library only in production, no npm/PyPI packages or foreign-language protocol backend. Dev-only oracle runtimes are allowed in a separately pinned fixture lane. Prefer existing fleet-owned primitives over new dependencies. No hand-rolled TLS, cryptography, HTTP parser, or OAuth identity provider.
- Target the fleet platform floor: native macOS arm64 and Linux x86-64/arm64 musl. Owned native Linux executable artifacts must be static musl. Do not claim native macOS qualification from Linux; defer macOS-only gates per fleet policy.
- Not goals: general agent orchestration, model inference, universal plugin registry, app rendering, web frameworks/middleware ecosystems, automatic arbitrary shell execution, bundled integrations, mandatory telemetry, persistence or containers. Do not automatically expose tools, start remote services or migrate production consumers.

### Architecture

Keep one shared typed protocol core with pure decoding, validation, version-specific routing, capability checks and result encoding. Separate transport effects from protocol state and application handlers. Use explicit bounded request contexts and cancellation/cleanup; application state belongs to consumers. Prefer simple explicit data and functions over reflection, DI, event buses, inheritance or general-purpose middleware. Keep compatibility isolated at the protocol boundary; the 2026-07-28 core is stateless on a per-request basis, not a reimplementation of the legacy session architecture.

Proposed module boundaries (adjust after real XSH API checks): protocol/version/schema, transport/stdio, transport/http, client, server, auth, CLI and test fixtures. In-memory transport is for deterministic tests and embedding where useful. No per-transport duplication of dispatch. Preserve unknown extensibility metadata where the spec allows it; distinguish absent/null fields, RPC IDs and results/errors precisely. Derive advertised schemas and validated typed arguments from one source where possible. Investigate build-time type-to-schema generation with xsht before requesting reflection or new syntax; support externally supplied schemas with the applicable dialect and explicit unsupported-feature diagnostics. Do not conflate XSH's structural JSON checks with full JSON Schema validation.

Public SDK should offer ergonomic registration of typed tools, resources, resource templates and prompts; explicit client discovery and invocation; structured and text content; low-level protocol access for valid extensions; explicit lifecycle and error handling. First prove a minimal greet/echo example, then a representative read-only fleet consumer. Document real, compiler-checked snippets, not pseudocode presented as a supported API.

### Parity ledger

At XMCP-0 generate a versioned matrix from normative requirements, wire methods/types, official SDK public feature surfaces and official conformance scenarios. Record spec section, revision, client/server applicability, transport, owner, status (unimplemented/implemented/qualified/not applicable), fixture and evidence. Do not mark omitted functionality N/A merely because it is hard. Distinguish protocol MUSTs, optional negotiated capabilities, SDK convenience and non-goals. Track known reference defects separately. Initial scope:

| Surface | Priority | Evidence |
| --- | --- | --- |
| JSON-RPC envelopes, IDs, errors, notifications and framing | P0 | deterministic and differential fixtures |
| Current revision discovery, per-request negotiation, capability metadata | P0 | cross-SDK lifecycle fixtures |
| stdio client and server, clean stdout, child lifecycle | P0 | real subprocess interoperability |
| Tools list/call, input/output validation, content and error semantics | P0 | typed tool round trip with TS client/server |
| Streamable HTTP client/server, media types, streaming and request lifecycle | P0 | loopback cross-SDK and conformance |
| Resources, templates, prompts, completion and pagination | P1 | feature/transport matrix |
| Progress, cancellation, subscriptions, caching, logging as revision specifies | P1 | lifecycle and bounded-load tests |
| Multi-round-trip requests and elicitation under explicit application consent | P1 | deterministic fixture and conformance |
| HTTP authorization and client OAuth flows per spec | P1 | local fake authorization/resource server, negative tests |
| Legacy 2025-11-25 initialization, negotiated sessions, notifications and legacy capabilities | P1 | separate v1 fixtures; verify exact legacy transport requirements |
| Optional tasks, skills and MCP Apps wire extensions | P2 | separately scoped, opt-in after core acceptance |

Do not assume a feature from v1 exists unchanged in v2. Inventory sampling, roots, server-initiated operations, session handling, logging and legacy SSE against the pinned revision before deciding their applicability. HTTP+SSE legacy transport is not a new default; support only where the compatibility matrix requires or named consumers justify it. No extension advertises capability until it is implemented and qualified.

### XMCP-0 — contracts, bootstrap and feasibility

- [ ] Adopt current Stuff policy, AGENTS instructions, buildlib XSH tasks and pinned XSH/xsht runtime acquisition; follow existing producer release/checksum and offline bootstrap contracts. Avoid enrolling the obsolete Python-wheel adapter merely to satisfy a name. Run scoped repomod lint, format/check/lint/test gates, and establish deterministic CI. Add appropriate license/NOTICE before distribution; respect upstream Apache-2.0/MIT terms for any copied fixtures or source.
- [ ] Pin current/legacy spec and oracle revisions, upstream schemas, conformance cases and dev-only dependencies with provenance. Inventory actual public SDK capabilities, not file counts. Keep the parity matrix and small reference client/server fixtures in the repo.
- [ ] Audit actual XSH signatures with xsht api and compiler-checked spikes: bounded incremental stdin/stdout, child processes/pipes, flushing, strict JSON/UTF-8, request IDs, HTTP serving/client streaming, timers, concurrent work, cancellation, cleanup, secure randomness, TLS and auth-related primitives. Record verified vs missing APIs and smallest reproductions. No speculative language features.
- [ ] Baseline minimal equivalent TS v2 and legacy scenarios; add Go/Rust reference if reproducible, not as a production dependency. Record cold/warm startup, RSS, process tree, byte/line counts, latency and throughput with versions, hardware and repetitions.
- [ ] Settle module/SDK contract and proof commands. File generic XSH deficiencies upstream with a minimal test, intended consumer, priority and independent acceptance. Use only released/pinned producer fixes; do not carry a permanent shadow runtime. Continue independent pure-protocol work while a runtime gate is blocked.

Gate: reproducible fixture harness, reviewed parity ledger, actual primitive feasibility report and working offline local check. Only the scoped fixture and its Linux check have been demonstrated so far.

### XMCP-1 — vertical slice

- [ ] Implement typed wire envelopes, revision dispatch and tool registration/validation. Define error mapping and exact serialization, including malformed input, ID correlation, and no response to notifications where required.
- [ ] Implement current-version stdio client/server, clean stdout and bounded framing; preserve stderr diagnostics; deterministic child shutdown and EOF behavior.
- [ ] Ship a compiler-checked minimal server executable and client example; prove TS client -> XSH server and XSH client -> TS server, as well as XSH -> XSH, with pinned fixtures.
- [ ] Add pure unit/property tests and transcript fixtures. Use synthetic inputs and local subprocesses only.

Gate: a complete cross-SDK tool discovery/call round trip, errors and lifecycle tests; no production foreign runtime. Do not market as full MCP parity.

### XMCP-2 — HTTP and runtime completeness

- [ ] Implement revision-correct Streamable HTTP over verified XSH primitives; stateless current requests, media-type/header handling, incremental response streams, transport errors and bounded concurrent requests.
- [ ] Verify cancellation propagation, deadlines, backpressure, body/frame limits, disconnect and graceful shutdown. No unbounded task queues or retained request data.
- [ ] Default network examples to loopback; explicit configuration for exposure and authentication. Validate origin/host as required, enforce configured authorization and scope, redact credentials, use maintained TLS and never treat tool descriptions as trusted policy.
- [ ] Exercise cross-SDK HTTP and relevant official conformance against local fixtures, including multi-client isolation and cleanup.

Gate: both sides and both current transports proven; local negative cases and bounded stress evidence. If server-side I/O is unavailable, record exact XSH blocker rather than substituting a hidden Node service.

### XMCP-3 — current core parity

- [ ] Close applicable resources, prompts, templates, structured content, completion, pagination, caching, subscriptions, progress/cancellation, elicitation and multi-round-trip requirements from ledger. Keep APIs capability-gated.
- [ ] Implement applicable client OAuth and resource-server authorization with maintained primitives and configurable trust/consent policy. Use local mock issuer and resource server; test denial, expiry, wrong audience/scope, redirect validation and credential redaction. No production credentials in fixtures; no token passthrough.
- [ ] Prove schema generation/validation behavior against independently generated fixtures, including unsupported schema vocabulary decisions.
- [ ] Execute all applicable current-version official conformance cases for client and server; record failures and unsupported/optional scope explicitly.

Gate: 100% applicable required core tests pass, public parity ledger reviewed, no skipped required functionality, documented optional capabilities. Distinguish SDK parity from formal upstream tier recognition.

### XMCP-4 — legacy interoperability and hardening

- [ ] Implement legacy version adapter using v1.x oracle; version-specific initialization/capabilities/session/transport semantics kept out of current core. Reject incompatible versions with appropriate protocol behavior.
- [ ] Run both version matrices across applicable transports and official suites. Exercise malformed data, schema boundary cases, bounded memory, cancellation races, abrupt disconnects and long-lived process cleanup using controlled local fixtures.
- [ ] Re-run baseline on same hardware and inputs; measure application source size, total deployed bytes including XSH, incremental SDK footprint, startup, peak/idle RSS (including child processes), throughput, p50/p95/p99, sustained RSS slope and resources after shutdown.
- [ ] Initial hypotheses: 5x faster cold start and 5x less idle RSS than equivalent Node baseline. These are aspirational, not measured or mandatory before baseline; no performance claim without comparable semantics, same workload and reproducible data. Seek competitiveness with native SDKs, but never weaken validation or interoperability for a benchmark.

Gate: current and legacy required scope qualified, no known correctness/security regressions, repeatable perf evidence and native-platform proof or explicitly pending platform gates.

### XMCP-5 — adoption and release

- [ ] Start a read-only buildlib or stats example against synthetic/local data; choose one based on actual existing consumer boundary. Prove useful integration and fewer dependencies before proposing migration.
- [ ] Inventory MCP clients/adapters across usr, fx, stuff, niceforge, stats and gdrive-fuse; identify real replacement candidates and feature gaps. Consumer changes require separate scoped approval/integration, no automatic Tier 1 migration.
- [ ] Document SDK imports, supported XSH release, complete server/client tutorials, transport/auth configuration, explicit host consent responsibilities, diagnostics and version/support policy.
- [ ] Qualify reproducible SDK/CLI packaging and release provenance using fleet conventions. Test a clean install without Node/Python or network access after pinned inputs are acquired.
- [ ] Retire redundant dependency paths only after caller inventory, parity, rollback and owner-approved consumer migration. Keep direct CLIs first-class.

Gate: at least one meaningful adopted workload, reproducible clean install and qualified required platform matrix; publish evidence separately from acceptance. Return to demand-driven maintenance when core objectives are met.

### XMCP-6 — optional extensions, only with a consumer

- [ ] Evaluate tasks, skills and MCP Apps protocol support individually against current extensions, security and actual consumer value. Explicit opt-in, capability negotiation, separate tests. Do not build a renderer, scheduler or agent framework by default.

### Execution and proof discipline

Run lanes serially where contracts overlap: XMCP-0 coordinator first; then pure protocol and fixture work can be disjoint, with transport work behind the verified I/O boundary. After XMCP-1, independent HTTP, resources/prompts, validation and legacy work can proceed on settled contracts; integrate and requalify before release. Assign bounded outcomes to Tier 2 workers using Stuff's existing readiness/claim workflow and usr's orchestration rules. Reserve difficult protocol/auth design and independent review for appropriate expert effort. No dispatch authority from this document alone. No production exposure, credentials or privileged consumer actions without separate authorization.

Unit tests dominate; property and deterministic transcript tests cover state/encoding boundaries; integration tests cover real transports; official conformance and TS differential tests are release gates; a real consumer is the adoption gate. Tests must not depend on live external services. Record commands, revisions, platform, pass/fail/skip counts and artifacts; unknowns remain unknown. Gate every change on pinned xsht check/fmt/lint/test and applicable fleet policy. Track performance relative to the frozen baseline; keep dev-only dependencies separate from runtime dependency census. Upstream refreshes must update the parity ledger and re-run both interoperability directions.

Resume: continue the pending XMCP-0 bootstrap and XMCP-1 acceptance items above. No cross-SDK, hosted CI, performance or SDK tier claim yet.

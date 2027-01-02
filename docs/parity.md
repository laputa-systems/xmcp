# What xmcp covers

This is the parity ledger: what the protocol and the official TypeScript SDK offer, what xmcp does about it,
and which check proves it. [Qualification](qualification.md) says how to run the checks and what they last
reported.

Evidence names:

- **conformance**: the official suite's scored scenarios for that revision
- **SDK v2**, **SDK v1**: the official TypeScript client or server on the other end of a real connection
- **tests**: `xsht test` in this repository

Every row below was checked again on 2026-12-25 against XSH release-93f6b993: the native tests, both official SDKs
in both directions, and the required conformance scenarios of both revisions pass on Linux x86-64, with the same
counts as before. Linux arm64 and macOS arm64 passed in hosted CI only.

## Protocol 2026-07-28

| Feature | Server | Client | Evidence |
| --- | --- | --- | --- |
| JSON-RPC framing, string and integer IDs, errors, notifications | yes | yes | tests, SDK v2 |
| Per-request version, client info and capabilities in `_meta` | yes | yes | conformance, SDK v2 |
| `server/discover`, `-32022` with the supported revisions | yes | yes | conformance, SDK v2 |
| stdio: concurrent calls, bounded frames, clean end of input | yes | yes | tests, SDK v2 |
| Streamable HTTP: JSON or event stream, disconnect cancels | yes | yes | conformance, SDK v2 |
| `MCP-Protocol-Version`, `Mcp-Method`, `Mcp-Name`, `Mcp-Param-*` | checked | sent | conformance |
| Host and Origin validation | yes | n/a | conformance, tests |
| Tools: list, call, annotations, all content kinds | yes | yes | conformance, SDK v2 |
| Structured output checked against the output schema | yes | yes | conformance, SDK v2 |
| Resources, templates, `-32602` with the URI when missing | yes | yes | conformance, SDK v2 |
| Prompts and argument completion | yes | yes | conformance, SDK v2 |
| Pagination with opaque cursors | yes | yes | conformance, tests |
| `ttlMs` and `cacheScope` | sent | passed on | conformance |
| Multi round-trip requests: elicitation, sampling, roots, state | yes | yes | conformance, SDK v2 |
| Tamper-evident, expiring `requestState` | yes | opaque | conformance, tests |
| Progress, logging at the requested level | yes | yes | conformance, SDK v2 |
| Cancellation | yes | yes | SDK v2, tests |
| `subscriptions/listen` | yes | yes | conformance, SDK v2 |

The client does not keep list or resource results between calls, so it has no use for `ttlMs`. An application
that caches finds it in the results.

## Authorization

| Feature | Server | Client | Evidence |
| --- | --- | --- | --- |
| Protected resource metadata, 401 and 403 challenges | yes | yes | conformance, tests |
| Authorization server metadata discovery, exact issuer match | n/a | yes | conformance |
| Authorization code with PKCE S256, `resource` always sent | n/a | yes | conformance, tests |
| Response `iss` checks (RFC 9207) | n/a | yes | conformance, tests |
| Client ID metadata document, dynamic registration, fixed client | n/a | yes | conformance |
| Refresh, scope choice, step-up with a retry limit | n/a | yes | conformance, tests |
| Credentials kept per issuer; HTTPS or loopback only | n/a | yes | conformance, tests |
| Token verification | the application's `verify` | n/a | tests |
| Tools listed and callable only with a scope | `mcp.tool(…, scope:)` | n/a | tests |

## Protocol 2025-11-25

`mcp/legacy.xsh` adapts this revision for servers. The current path does not depend on it.

| Feature | Server | Client | Evidence |
| --- | --- | --- | --- |
| `initialize`, negotiated revision and capabilities | yes | yes | conformance, SDK v1 |
| HTTP sessions, `DELETE`, server stream, reconnect with `Last-Event-ID` | yes, without replay | yes | conformance, SDK v1 |
| Questions to the client while a call runs | yes | yes | conformance, SDK v1 |
| `resources/subscribe`, `logging/setLevel`, `ping` | yes | via `client.listen` and options | conformance, SDK v1 |
| `-32002` for a missing resource, no 2026 fields in results | yes | yes | SDK v1 |

Not covered: revisions before 2025-11-25 other than the client acceptance below, the older HTTP+SSE transport,
JSON-RPC batches.

A server that answers `initialize` with `2025-06-18` (as usr's agent-mail server does) is accepted by the
client's legacy path (`mcp/legacy.xsh` `older`), because initialize, notifications, `tools/list` and
`tools/call` frame the same in both revisions; the connection reports the announced revision. Evidence: tests
(`test_stdio_server_announcing_older_revision`).

## JSON Schema

The whole of 2020-12 validation, with draft-07 schemas converted on reading because the v1 SDK declares them.

`format` is an annotation, as the specification makes it by default. A reference must lead to a schema, and a
value that takes unreasonable work to judge is refused. A schema is refused with an error, never
half enforced, when it refers to another document, uses `$dynamicRef`, or has a pattern XSH's regular
expressions cannot express.

A tool's input schema that is an object of required, typed or enumerated properties is compiled when the server is
prepared, and the call is checked without walking the schema. Any other schema, and any property of such a schema
that the compiled form cannot hold, goes to the general validator. Both give the same issues in the same order and
refuse the same work; `tests/schema.xsh` compares them.

## Official SDK features beyond the protocol

| SDK feature | Here |
| --- | --- |
| Schemas from Zod or another library | `json.schema(T)` from an XSH type, or any JSON Schema |
| `registerTool` and friends on a live server | Servers are values. `watch` announces changes the application makes |
| Express, Hono and Fastify adapters | None. `http.serve` takes a listener, and its `front:` answers other paths |
| In-memory transport | Call `dispatch.answer` with `link.Detached` |
| OAuth authorization server helpers | None. Use a real authorization server |
| Custom request methods on a server | None |
| Custom requests from a client | `client.request` |

## Extensions

None is implemented, advertised or accepted. Each waits for something that would use it.

| Extension | Disposition |
| --- | --- |
| Tasks | Deferred. It needs durable task storage, and no fleet server has work that outlives a call |
| Client credentials, enterprise-managed authorization, workload identity | Deferred. Fleet clients that run unattended use `--token-env` or a header |
| DPoP | Deferred until a server the fleet uses asks for it |
| MCP Apps | Rejected for now. xmcp has no user interface to render |
| Skills | Deferred. Resources already carry such documents |

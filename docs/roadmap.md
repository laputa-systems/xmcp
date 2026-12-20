# Roadmap

## Status

**Tier 2, campaign `xmcp-core`.** The SDK, the HTTP transport, authorization, the 2025-11-25 adapter and the
command line are implemented and pass the official SDKs and conformance suites on macOS arm64. See the
[parity ledger](parity.md) and the [qualification record](qualification.md).

The [Fleet Creed](https://github.com/laputa-systems/stuff/blob/main/docs/charter.md) governs decisions. This
work does not divert Tier 1 XSH priorities.

## What xmcp is for

A small general-purpose MCP library and command line, written in XSH, that does what the official TypeScript
SDK does without its runtime or dependencies. Servers and clients matter equally. Programs embed it; nothing
needs a daemon.

It is not an agent framework, a web framework, a plugin registry or a user interface. It never runs commands
it was sent, exposes a tool nobody registered, or migrates a consumer by itself.

- The specification decides. A difference in the TypeScript SDK is investigated, not copied.
- Production needs only the XSH runtime. Missing runtime pieces are built in XSH as general facilities, not
  worked around here.
- The protocol core holds no session. Compatibility with older revisions stays in its adapter.
- Supported hosts are macOS arm64 and Linux musl on x86-64 and arm64. Each is claimed only after native runs.

## Open work

1. **Consume an XSH release.** The code needs [xsh#903](https://github.com/laputa-systems/xsh/issues/903)
   (listeners shared by workers, streaming responses, request heads, HMAC, secure random) and
   [xsh#904](https://github.com/laputa-systems/xsh/issues/904) (`json.schema`). Both are in review. When a
   release carries them, pin it in `sources.lock.json`, pass CI on all three hosts, and merge.
2. **Publish a release archive** with its source revision stamped in, and test an offline install from it.
3. **Adopt it.** The first candidate is the mail server in `joshuarli/usr`, below. That change needs its
   owner's approval.

## Where the fleet uses MCP

Surveyed 2026-12-20. Nothing here changes without a separate decision in its own repository.

| Program | Today | Fit |
| --- | --- | --- |
| `usr/tools/mail/mail_mcp.xsh` | XSH stdio server, 6 tools, its own JSON-RPC | Best first adopter: same language, deletes the protocol half, gains schema validation and cancellation |
| `usr/tools/subagent-bridge` | TypeScript stdio servers, 8 tools and more, own JSON-RPC | Possible, but the value is in its process supervision, which is TypeScript |
| `discover` artists bridge | TypeScript, SDK 2.4.0, 105 lines: HTTP client to stdio server | Possible. xmcp has both halves |
| `discover` research server | TypeScript, SDK 2.4.0, 15 tools over HTTP | Poor. The handlers are TypeScript |
| `fx` client | Zig, four revisions | None. It is embedded in a Zig program |
| `pi-build` pi-muse bridge | TypeScript, SDK 1.32, tools supplied at run time | None. It lives in a Node.js host |

## Extensions

The [ledger](parity.md#extensions) lists each one and why it waits. Implement one when a named consumer needs
it, as an opt-in with its own conformance scenarios.

## Maintenance

After the open work, changes follow demand: a new protocol revision, a defect, or a consumer's need. To take
a new protocol revision, pin the new references in the qualification record, run `dev/qualify.xsh`, and update
the ledger with the code.

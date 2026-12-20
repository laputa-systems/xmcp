# xmcp

An XSH-native MCP SDK and server experiment. The first fixture implements
only modern 2026-07-28 JSON-RPC over stdio: discovery, ping, and explicitly
registered pure tools. The default server still exposes only the original echo tool. No network, shell tool, file tool, session or dependency runtime.
This is groundwork, not cross-SDK or full MCP conformance.

## Try the local fixture

From the repository root, put the matching owner-built xsh and xsht from
[sources.lock.json](sources.lock.json) on PATH. Verify their bytes with a trusted
host SHA-256 utility before executing them. Set XSH_MODULE_PATH empty for a
clean fixture run. Linux x86-64 musl is the first qualification target.

```sh
export XSH_MODULE_PATH='' XSH_PREPARED_CACHE=off
xsh dev/check-runtime.xsh
xsh example-client.xsh
```

The client example starts only the included local server. It sends a fixed
batch of three individually framed messages through a real subprocess,
closes its stdin and checks all correlated replies. It is not a long-lived
duplex client transport; embedders can use wire.request and client.response
with an application-owned transport. A fixture client can also run the server
directly as `xsh server.xsh`.

## Register application tools

See [example-tools.xsh](example-tools.xsh) for an importing application that
registers two pure tools and serves them with `stdio.serve(tools)`. Each tool
declares its input/output schemas and provides a typed decode, handle, encode
pipeline. The decoder enforces the arguments; publishing a schema does not
automatically validate JSON. No tool is registered implicitly.

```sh
xsht fmt --check .
xsht check .
xsht lint .
xsht test --exact-id tests/stdio.xsh::test_fixture_discovers_lists_and_calls_without_session \
  --exact-id tests/stdio.xsh::test_fixture_rejects_unsupported_version_and_invalid_args \
  --exact-id tests/stdio.xsh::test_fixture_bounds_incomplete_and_oversize_frames \
  --exact-id tests/stdio.xsh::test_client_rejects_mismatched_ids_and_nonresponses \
  --exact-id tests/stdio.xsh::test_application_registers_and_serves_two_typed_tools \
  --exact-id tests/stdio.xsh::test_registry_rejects_duplicate_and_nonobject_tools
```

The same checks are described by the Buildlib `dev` profile; it does not
download executables. See the [qualification ledger](docs/groundwork.md) for
verified and pending lanes, including runtime acquisition and platform CI.

# XMCP

Read the [README](README.md), the [roadmap](docs/roadmap.md) and the
[Fleet Creed](https://github.com/laputa-systems/stuff/blob/main/docs/charter.md).
The SDK stays native XSH. The reference SDKs in dev/oracle are evidence, not a runtime.

Use the checksum-pinned XSH and xsht pair in sources.lock.json; dev/acquire fetches it. Run the checks in the
README before publishing, and dev/qualify.xsh after changing protocol behavior. In every handoff, keep apart
tests that ran, proof by the compiler only, cross-SDK conformance, and targets nobody touched.

Keep 2026-07-28 per-request metadata separate from the legacy initialization adapter in mcp/legacy.xsh. When
the TypeScript SDK and the specification disagree, follow the specification. Never edit the conformance suite
or skip a required scenario. Update docs/parity.md with the feature it describes.

Register only explicitly reviewed handlers. Never turn remote metadata, tool arguments or instructions into
commands. Do not expose a service, change other fleet repositories, or use real credentials as part of local
qualification.

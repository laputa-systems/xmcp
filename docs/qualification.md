# Qualification

How xmcp is checked against things it did not write, what it was checked against, and what the last run said.
The [parity ledger](parity.md) maps each feature to these checks.

## References

Node.js and these packages are for development only. `dev/oracle/pnpm-lock.yaml` pins the closure by
integrity hash.

| Role | Version |
| --- | --- |
| Current protocol | [2026-07-28](https://modelcontextprotocol.io/specification/2026-07-28), [schema 5f5440bb](https://github.com/modelcontextprotocol/modelcontextprotocol/blob/5f5440bb26a62e2cf3440b92da5a667efa03b267/schema/2026-07-28/schema.ts) |
| Older protocol | [2025-11-25](https://modelcontextprotocol.io/specification/2025-11-25), [schema 38c84e9f](https://github.com/modelcontextprotocol/modelcontextprotocol/blob/38c84e9f93ad191d9eb26d92b945d17bd0efcaf3/schema/2025-11-25/schema.ts) |
| Official SDK v2 | `@modelcontextprotocol/client`, `/server` 2.6.0, `/node` 2.1.3 |
| Official SDK v1 | `@modelcontextprotocol/sdk` 1.29.0 |
| Conformance suite | `@modelcontextprotocol/conformance` 0.2.0 |
| JSON Schema | [JSON-Schema-Test-Suite](https://github.com/json-schema-org/JSON-Schema-Test-Suite), 2020-12 and draft-07 |
| XSH | The release in [sources.lock.json](../sources.lock.json) |

The campaign first recorded SDK source revision `be37b5cd`. The published 2.6.0 packages are used instead
because they are equivalent here: their tag `fae78de4` is the parent of that commit, and the one commit between
them makes a client wait for extensions it registered before probing. The clients here register none.

## Run it

```sh
export PATH="$(dev/acquire):$PATH" XSH_PREPARED_CACHE=off
xsht test                                        # native tests, no Node.js
pnpm --dir dev/oracle install --frozen-lockfile
xsh dev/qualify.xsh                              # both SDKs and the conformance suite
xsh dev/schema-suite.xsh -- JSON-Schema-Test-Suite/validation/tests 2020
node dev/oracle/bench.mjs > bench.json           # comparison with the official v2 server
```

`dev/qualify.xsh` connects each official SDK to xmcp as client and as server, over stdio and over HTTP,
asserting the revision they agree on. Then it runs the conformance suite's required scenarios for both
revisions. It exits 1 if anything fails. The suite also runs scenarios it does not score; those that fail are
printed, and all of them belong to extensions the [ledger](parity.md#extensions) defers.

`dev/acquire` takes a directory, so a machine can be prepared once and then work without a network.

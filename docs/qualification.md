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
| JSON Schema | [JSON-Schema-Test-Suite](https://github.com/json-schema-org/JSON-Schema-Test-Suite), revision `b529d5fb`, 2020-12 and draft-07 |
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

## Last run

2026-12-20, with the pinned XSH release. Each host ran natively.

| Host | Native tests | Official SDKs and conformance |
| --- | --- | --- |
| macOS arm64 | 54 pass | pass, locally and in hosted CI |
| Linux arm64, musl build | 54 pass | pass, in an Alpine container and in hosted CI |
| Linux x86-64, musl build | 54 pass | pass, in hosted CI |

| Suite | Checks passed | Checks failed |
| --- | --- | --- |
| Server, 2026-07-28 | 164 | 30, all in the Tasks extension, not scored |
| Client, 2026-07-28 | 484 | 15, all in authorization extensions, not scored |
| Server, 2025-11-25 | 80 | 0 |
| Client, 2025-11-25 | 333 | 15, all in authorization extensions, not scored |
| JSON Schema 2020-12 | 1053 | 0, and 71 schemas refused |
| JSON Schema draft-07 | 781 | 0, and 37 schemas refused |

A refused schema uses something xmcp does not enforce, such as a remote reference. It is an error, never a
silent pass.

The read-only fleet workload is `examples/pins.xsh`, which answers from the `sources.lock.json` files of real
checkouts: it listed 12 projects and 1,747 pinned inputs under `~/repos/laputa-systems`.

The release archive installs offline. In an Alpine container without a network, Node.js or Python, the archive and
the pinned `xsh` served and called tools over stdio and HTTP. On macOS the same held over stdio with the network
denied.

Not tried: a public network, a real authorization server, and the browser step of `--login` with a person.

## Performance

`dev/oracle/bench.mjs` drives the same one-tool server written with xmcp and with the official v2 SDK, through
a client that uses neither. Medians of seven alternating rounds on a busy host, so compare the pairs, not the
absolute values. Linux is an arm64 virtual machine on the same Mac.

Over stdio:

| | macOS xmcp | macOS official | Linux xmcp | Linux official |
| --- | --- | --- | --- | --- |
| Ready, ms | 34 | 110 | 7.3 | 123 |
| Idle memory, MiB | 30 | 116 | 18 | 111 |
| Memory under load, MiB | 32 | 232 | 33 | 263 |
| Calls one at a time, per s | 2,510 | 16,110 | 2,232 | 8,154 |
| Same, p99 ms | 0.6 | 0.2 | 0.7 | 0.5 |
| Calls 32 at a time, per s | 9,163 | 29,560 | 8,919 | 17,140 |
| Same, p99 ms | 4.1 | 2.4 | 4.7 | 5.2 |
| CPU per call, µs | 718 | 65 | 348 | 115 |

Over HTTP:

| | macOS xmcp | macOS official | Linux xmcp | Linux official |
| --- | --- | --- | --- | --- |
| Ready, ms | 32 | 128 | 7.3 | 145 |
| Idle memory, MiB | 31 | 119 | 21 | 115 |
| Memory under load, MiB | 34 | 339 | 22 | 357 |
| Calls one at a time, per s | 2,563 | 3,313 | 2,991 | 2,448 |
| Same, p99 ms | 0.6 | 1.5 | 0.5 | 2.1 |
| Calls 32 at a time, per s | 9,850 | 6,654 | 9,020 | 5,013 |
| Same, p99 ms | 5.5 | 12 | 7.2 | 21 |
| CPU per call, µs | 718 | 280 | 670 | 430 |

- **xmcp is better** at startup, memory, HTTP throughput with many callers, and HTTP tail latency.
- **The official SDK is better** at calls over stdio and at CPU time per call. One stdio call takes xmcp about
  0.4 ms.
- **The startup figures use XSH's cache of prepared programs**, which is on by default. A first run, or one with
  the cache off, is ready in 81 ms with 60 MiB on macOS, and in 67 ms with 53 MiB on Linux.
- **Memory stays flat.** Over 20,000 further calls, xmcp stayed under 40 MiB on both hosts and the official
  server grew to between 291 and 374 MiB.

| To deploy | xmcp | Official SDK |
| --- | --- | --- |
| Library | 47 KB archive, 3,500 lines of XSH | 33 MiB, 18 packages |
| Runtime | XSH, one 23 to 33 MB file | Node.js, 147 MB on macOS |

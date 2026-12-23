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
node dev/oracle/bench.mjs > bench.json           # comparison with the official v2 server; --subjects FILE names others
```

`dev/qualify.xsh` connects each official SDK to xmcp as client and as server, over stdio and over HTTP,
asserting the revision they agree on. Then it runs the conformance suite's required scenarios for both
revisions. It exits 1 if anything fails. The suite also runs scenarios it does not score; those that fail are
printed, and all of them belong to extensions the [ledger](parity.md#extensions) defers.

`dev/acquire` takes a directory, so a machine can be prepared once and then work without a network.

## Last run

2026-12-23, with XSH release-547ec45af98d0bb3c66563b7d1bc0f740ea268ff, the pair [sources.lock.json](../sources.lock.json)
pins. Its six tool assets matched their sidecar digests and GitHub's asset digests before the pin moved, and the lock takes
its sizes from the downloaded files. The previous record used release-fefd5975. The release carries
[XSH #1125](https://github.com/laputa-systems/xsh/pull/1125), which changes a collection in place where it was copied, and
[XSH #1197](https://github.com/laputa-systems/xsh/pull/1197), which runs small functions without the scheduler. No xmcp code
changed.

| Host | Native tests | Official SDKs and conformance | Where it ran |
| --- | --- | --- | --- |
| Linux x86-64, musl build | 65 pass | pass | this host, and hosted CI |
| Linux arm64, musl build | pass, hosted CI only | pass, hosted CI only | hosted CI on the pull request that moved the pin |
| macOS arm64 | pass, hosted CI only | pass, hosted CI only | hosted CI on the pull request that moved the pin |

Nothing was built or run on a Mac or on arm64 hardware for this record. Linux x86-64 ran `xsht fmt --check`, `check` and
`lint` (no findings), `xsht test` (65 pass), all of `dev/qualify.xsh`, and both JSON Schema suites at revision
`b529d5fb`, with Node.js 26.14.0. Hosted CI ran the same native tests and `dev/qualify.xsh` on all three hosts, and
every job passed. On Linux x86-64 the whole run had no network beyond loopback.

| Suite | Checks passed | Checks failed |
| --- | --- | --- |
| Server, 2026-07-28 | 164 | 30, all in the Tasks extension, not scored |
| Client, 2026-07-28 | 484 | 15, all in authorization extensions, not scored |
| Server, 2025-11-25 | 80 | 0 |
| Client, 2025-11-25 | 333 | 15, all in authorization extensions, not scored |
| JSON Schema 2020-12 | 1053 | 0, and 71 schemas refused |
| JSON Schema draft-07 | 781 | 0, and 37 schemas refused |

Every count equals the previous run's.

The previous record, on release-fefd5975, also unpacked the archive built by `dev/package.xsh` in an Alpine 3.20 x86-64
container with no network, Node.js, Python or curl. There the pinned `xsh` served and called a tool over stdio and over
HTTP on loopback. This run did not repeat that.

An earlier record, on release-763c36a8, also installed the release archive offline. In an Alpine 3.22 container on arm64 with no network, Node.js, Python or
curl, the archive built by `dev/package.xsh` and the pinned `xsh` served and called tools over stdio and HTTP.
On x86-64 the same archive was built and a tool called over stdio in a network namespace with no interface.

Not repeated: the read-only fleet workload (`examples/pins.xsh` over real checkouts), which `xsht test` still covers
on a small tree. Not tried: a public network, a real authorization server, and the browser step of `--login` with a
person.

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

### Linux x86-64, XSH 6a1d52c9, 2026-12-23

The same xmcp tree (fc258e13) ran on XSH 547ec45a and on 6a1d52c9, measured as below: 1,194,057 instructions per stdio call on
547ec45a and 1,181,711 on 6a1d52c9, 1.0% fewer. Starting and stopping the server with the prepared-program cache off went from
747 to 766 million instructions, 2.5% more. CPU time, throughput and memory were not measured again.

### Linux x86-64, XSH 547ec45a, 2026-12-23

The same xmcp tree (6be309a) ran on XSH fefd5975 and on 547ec45a. Callgrind around the server alone, 256 serial stdio calls
minus a run of none, on a 4-core cloud VM: 1,206,148 instructions per call on fefd5975 and 1,193,837 on 547ec45a, 1.0% fewer.
What [XSH #1125](https://github.com/laputa-systems/xsh/pull/1125) and [#1197](https://github.com/laputa-systems/xsh/pull/1197)
speed up is not on this path. CPU time, throughput and memory were not measured again.

### Linux x86-64, XSH fefd5975, 2026-12-22

The same xmcp tree (5c5d957) ran on XSH 915295bf and on fefd5975, which carries [XSH #982](https://github.com/laputa-systems/xsh/pull/982).
The host is a 4-core cloud VM without hardware counters, so instructions come from Valgrind's callgrind around the server
alone, 256 serial calls minus a run of none: 1,407,549 per call on 915295bf and 1,204,815 on fefd5975, 14.4% fewer.
Callgrind's counts are not comparable with the `perf` counts below.

`dev/oracle/bench.mjs --rounds 9 --calls 1500 --soak 3000 --subjects` alternated both releases with the official v2 SDK, with
nothing else running and the prepared-program cache off. Medians:

| | stdio 915295bf | stdio fefd5975 | stdio official | HTTP 915295bf | HTTP fefd5975 | HTTP official |
| --- | --- | --- | --- | --- | --- | --- |
| CPU per call, µs | 813 | 700 | 280 | 747 | 667 | 1,223 |
| Calls one at a time, per s | 765 | 806 | 2,535 | 892 | 929 | 650 |
| Same, p99 ms | 2.0 | 1.9 | 1.2 | 1.8 | 1.8 | 5.9 |
| Calls 32 at a time, per s | 6,093 | 7,396 | 8,143 | 3,718 | 3,942 | 1,273 |
| Same, p99 ms | 8.4 | 6.9 | 10.3 | 22 | 18 | 155 |
| Peak memory, MiB | 57 | 58 | 208 | 62 | 61 | 289 |

The median per-pair ratios, new over old, were 0.87 for CPU per call over stdio (range 0.83 to 0.97), 1.07 for calls one at
a time (1.00 to 1.16) and 1.17 for calls 32 at a time (1.03 to 1.44). Over HTTP they were 0.85 (0.84 to 0.93), 1.05 (0.92 to
1.21) and 1.09 (0.99 to 1.23), so the HTTP throughput change is not claimed. Over stdio xmcp still spends 2.5 times the
official SDK's CPU per call and serves about a third as many calls one at a time.

### Linux x86-64, XSH 915295bf, 2026-12-21

The same xmcp tree (6a1a4e6) ran on XSH 6c3cd5e9 and on 915295bf, which carries [XSH #970](https://github.com/laputa-systems/xsh/pull/970).
User instructions per call over stdio, counted with `perf stat -e instructions:u` around the server alone on
`fixtures/bench.xsh`, with a serial driver, 2,048 calls minus a run of none, five runs each, alternating, inside the bench
admission class and with the prepared-program cache off: 1,303,686 to 1,303,828 on 6c3cd5e9 and 1,207,719 to 1,207,761 on
915295bf, 7.4% fewer. The ratio was 0.926 in every run. A run with no calls cost 705.0 million on the old release and
705.1 million on the new, so startup did not move. The count is deterministic to 0.01%.

`dev/oracle/bench.mjs --subjects` ran both releases in 15 alternating rounds on a host with a load average of 6 to 7 on 32
cores, without the cache and without the official SDK. Over stdio the median per-pair ratios were 0.95 for CPU per call
(range 0.82 to 1.06), 1.09 for calls one at a time (0.94 to 1.79) and 1.01 for calls 32 at a time (0.73 to 1.22); over HTTP
1.02, 0.96 and 0.98. Each is inside its range, so only the instruction count decides this record, and the timing does not
confirm or contradict it. Peak memory did not move: 57.4 and 57.7 MiB over stdio.

### Linux x86-64, dispatch cost, 2026-12-21

A profile of the stdio path on the shipped XSH 6c3cd5e9 put about 80% of the 1.7 million user instructions per call in xmcp's
own code, and showed that an XSH call that takes a record or a map costs ten times a scalar call and that record
construction costs 12,000 to 29,000 instructions (see [FB-20 to FB-22](https://github.com/laputa-systems/big-pile-of-xsh/blob/main/docs/feedback-index.md)).
This change cuts the calls on the request path. `protocol.decode` and `metadata_refusal` read members with `get`
and `require` in place of two nested helper calls. `route` reads each optional member only when the request has it,
`call_tool` skips the output check for a tool with no output schema and skips `conclude` unless the reply asks
for input, `complete` builds the envelope itself, the schema plan checks a typed member without building an issue
list, `mcp.text` builds its block directly, and the stdio loop checks its cancel marker in place. Behavior is the
same: the native tests, both JSON Schema suites and every conformance count above are unchanged.

User instructions per call over stdio, counted with `perf stat -e instructions:u` on `fixtures/bench.xsh` with a
serial driver, 2,048 calls minus a run of none, three runs each: 1,715,535, 1,715,694 and 1,715,794 before; 1,304,334,
1,304,364 and 1,304,376 after, 24.0% fewer. The count is deterministic to 0.01%.

`dev/oracle/bench.mjs --subjects` ran xmcp at 8ea07d1, this change, and the official v2 server in 15 alternating rounds
of 2,000 calls one at a time and 2,000 calls 32 at a time per transport, inside the bench admission class, on XSH
6c3cd5e9. The load average was 2.6 to 3.9 on 32 cores. The run used no prepared-program cache, so startup and memory are not
compared. Figures are medians; the ratio column holds the median of the 15 per-pair ratios and, in brackets, their range.

Over stdio:

| | Before: dispatch as of 8ea07d1 | After: this change | After over before, per pair | Official SDK |
| --- | --- | --- | --- | --- |
| Calls one at a time, per s | 5,759 | 7,002 | 1.22 (1.04–1.37) | 13,755 |
| Same, p50 ms | 0.166 | 0.136 | 0.82 (0.70–0.97) | 0.0566 |
| Same, p99 ms | 0.281 | 0.247 | 0.87 (0.74–1.12) | 0.22 |
| Calls 32 at a time, per s | 21,519 | 28,273 | 1.32 (1.02–1.47) | 20,240 |
| Same, p99 ms | 2.09 | 1.75 | 0.82 (0.65–0.98) | 3.73 |
| CPU per call, µs | 245 | 190 | 0.77 (0.72–0.94) | 95 |

Over HTTP:

| | Before: dispatch as of 8ea07d1 | After: this change | After over before, per pair | Official SDK |
| --- | --- | --- | --- | --- |
| Calls one at a time, per s | 3,646 | 3,974 | 1.13 (0.95–1.40) | 2,641 |
| Same, p50 ms | 0.259 | 0.231 | 0.88 (0.70–1.12) | 0.296 |
| Same, p99 ms | 0.424 | 0.403 | 0.95 (0.67–1.10) | 1.97 |
| Calls 32 at a time, per s | 12,433 | 13,071 | 1.08 (0.95–1.26) | 3,918 |
| Same, p99 ms | 4.75 | 5 | 1.02 (0.58–1.24) | 28.9 |
| CPU per call, µs | 370 | 298 | 0.80 (0.73–0.86) | 435 |

- **Over stdio** CPU per call falls 23% (245 to 190 µs) and throughput rises 22% one at a time and 32% at 32 at a time.
  Against the official SDK, xmcp now has 1.9 times fewer calls per second one at a time (2.3 before),
  2.0 times the CPU per call (2.5 before), and
  1.39 times its throughput at 32 at a time (1.06 before).
- **Over HTTP** the same code paths run, so CPU per call falls 20% and throughput rises 13% one at a time and 8% at 32 at a time.
- **The shipped XSH had not changed.** [XSH #970](https://github.com/laputa-systems/xsh/pull/970), which shares the environment
  between `par-map` items, was merged and not yet in a release; with it, a profiling build counted a further 7% fewer
  instructions per call, so these figures do not include it. [XSH 915295bf](#linux-x86-64-xsh-915295bf-2026-12-21) carries it.
- **What remains** is mostly XSH's cost per call: the stdio path still makes about 30 calls and constructs several records per
  request, and each `par-map` item costs about 40,000 to 60,000 instructions to start.

### Linux x86-64, XSH 6c3cd5e9, 2026-12-21

`dev/oracle/bench.mjs --subjects` ran xmcp at 196338b on the previous XSH pin (763c36a8), the same xmcp on the new pin
(6c3cd5e9, which carries [XSH #959](https://github.com/laputa-systems/xsh/pull/959)), and the official v2 server in 15
alternating rounds of 2,000 calls one at a time and 2,000 calls 32 at a time per transport, inside the bench admission
class. The first server of each round rotates. The host was shared: the one-minute load average sampled every 20 seconds
was 3.2 to 5.9 on 32 cores, and the fifteen-minute average 6.1 to 6.2. The run took about 90 seconds, so this is a short
window; compare per-pair ratios. Figures are medians, and the ratio columns hold the median of the 15 per-pair ratios and,
in brackets, their range. The driver verifies every reply and uses neither SDK's client.

Over stdio:

| | Before: XSH 763c36a8 | After: XSH 6c3cd5e9 | After over before, per pair | Official SDK |
| --- | --- | --- | --- | --- |
| Ready, ms | 8.38 | 7.88 | 0.98 (0.71–1.08) | 138 |
| Idle memory, MiB | 20.1 | 20.1 | 1.00 (1.00–1.02) | 113 |
| Peak memory, MiB | 32.9 | 28.4 | 0.85 (0.80–1.00) | 219 |
| Calls one at a time, per s | 3,680 | 4,746 | 1.34 (0.87–1.40) | 11,784 |
| Same, p50 ms | 0.26 | 0.20 | 0.77 (0.72–0.87) | 0.06 |
| Same, p99 ms | 0.50 | 0.37 | 0.71 (0.60–3.79) | 0.27 |
| Calls 32 at a time, per s | 13,532 | 18,394 | 1.36 (1.09–1.48) | 18,529 |
| Same, p99 ms | 2.87 | 2.41 | 0.86 (0.65–0.94) | 4.17 |
| CPU per call, µs | 420 | 293 | 0.69 (0.63–0.81) | 108 |

Over HTTP:

| | Before: XSH 763c36a8 | After: XSH 6c3cd5e9 | After over before, per pair | Official SDK |
| --- | --- | --- | --- | --- |
| Ready, ms | 8.09 | 8.01 | 0.99 (0.67–1.18) | 149 |
| Idle memory, MiB | 22.5 | 22.4 | 1.00 (0.99–1.00) | 118 |
| Peak memory, MiB | 23.9 | 23.9 | 1.00 (1.00–1.00) | 307 |
| Calls one at a time, per s | 3,019 | 2,996 | 0.99 (0.85–1.27) | 2,261 |
| Same, p50 ms | 0.32 | 0.31 | 1.00 (0.78–1.22) | 0.34 |
| Same, p99 ms | 0.54 | 0.50 | 1.01 (0.55–1.28) | 2.22 |
| Calls 32 at a time, per s | 10,839 | 11,060 | 1.01 (0.86–1.28) | 3,389 |
| Same, p99 ms | 6.25 | 5.47 | 0.95 (0.50–1.18) | 33.7 |
| CPU per call, µs | 408 | 408 | 1.01 (0.93–1.07) | 498 |

- **The new XSH helps stdio only.** Each stdio call runs through a one-item `par-map` for crash isolation, and the
  release keeps that stage's worker thread instead of starting one per call. CPU per call falls 31%, and throughput one
  at a time and 32 at a time rises 34% and 36%. HTTP accepts connections on its own workers and does not pass through
  the stage per request, so it did not move. [XSH #959](https://github.com/laputa-systems/xsh/pull/959) measured
  468 to 360 µs on the same fixture, on another run of the host.
- **Against the official SDK over stdio**, xmcp now has 2.5 times fewer calls per second one at a time (3.2 times before
  #959) and 2.7 times the CPU per call (3.9 times before). At 32 at a time it reaches 0.97 of the SDK's throughput
  with a 0.60 times p99. Over HTTP it has 1.3 times the throughput one at a time and 3.1 times at 32 at a time, with
  0.80 times the CPU per call.
- **Memory is flat.** After 20,000 calls the resident size had stopped growing: 26.5 MiB over stdio on the new pin
  (33.0 on the old) and 24 over HTTP, against 278 and 338 MiB for the official server.
- **Not measured here:** instructions per call, which the previous section recorded with `perf stat`; the
  top of the stdio p99 range, 3.79, is a single pair.

### Linux x86-64 on the production host, 2026-12-21

`dev/oracle/bench.mjs --subjects` ran xmcp on the previous XSH pin, xmcp on the new pin, and the official v2 server
in 15 alternating rounds of 2,000 calls one at a time and 2,000 calls 32 at a time per transport, inside the
bench admission class. The first server of each round rotates. The host was shared with other work (load average
5 to 10 on 32 cores), so compare per-pair ratios; the figures are medians. The tables hold the ratio's median and, in
brackets, its range over the 15 pairs. Every reply was verified by the driver, which uses neither SDK's client.

Over stdio:

| | Before: XSH 8a71ca7d | After: XSH 763c36a8 | After over before, per pair | Official SDK |
| --- | --- | --- | --- | --- |
| Ready, ms | 7.93 | 7.68 | 0.97 (0.76–1.23) | 141 |
| Idle memory, MiB | 19.4 | 19.9 | 1.02 (1.02–1.02) | 112 |
| Peak memory, MiB | 35.9 | 34.3 | 0.96 (0.90–1.01) | 189 |
| Calls one at a time, per s | 2,038 | 2,696 | 1.29 (1.14–1.46) | 11,300 |
| Same, p50 ms | 0.46 | 0.34 | 0.76 (0.67–0.84) | 0.07 |
| Same, p99 ms | 0.80 | 0.71 | 0.89 (0.71–1.22) | 0.28 |
| Calls 32 at a time, per s | 8,958 | 10,210 | 1.13 (1.06–1.23) | 17,160 |
| Same, p99 ms | 4.34 | 3.84 | 0.90 (0.56–1.04) | 4.32 |
| CPU per call, µs | 738 | 628 | 0.84 (0.79–0.89) | 128 |
| Context switches per call | 2.56 | 5.90 | 2.32 (2.23–2.42) | 0.98 |

Over HTTP:

| | Before: XSH 8a71ca7d | After: XSH 763c36a8 | After over before, per pair | Official SDK |
| --- | --- | --- | --- | --- |
| Ready, ms | 7.37 | 7.68 | 1.02 (0.68–1.26) | 145 |
| Idle memory, MiB | 21.6 | 22.1 | 1.03 (1.02–1.03) | 115 |
| Peak memory, MiB | 23.4 | 23.9 | 1.02 (1.02–1.03) | 215 |
| Calls one at a time, per s | 2,375 | 2,595 | 1.00 (0.71–1.09) | 2,419 |
| Same, p50 ms | 0.40 | 0.36 | 1.00 (0.88–1.35) | 0.33 |
| Same, p99 ms | 0.64 | 0.66 | 1.01 (0.77–1.64) | 1.95 |
| Calls 32 at a time, per s | 9,435 | 9,231 | 0.97 (0.89–1.46) | 3,607 |
| Same, p99 ms | 5.82 | 6.13 | 1.08 (0.63–1.28) | 30.3 |
| CPU per call, µs | 565 | 563 | 1.01 (0.95–1.50) | 505 |
| Context switches per call | 2.49 | 2.23 | 0.90 (0.72–0.93) | 1.85 |

User-space instructions per call, from `perf stat -e instructions:u` over 2,000 calls minus a run with none, seven
runs each, which are deterministic to under 1%:

| | One at a time | 32 at a time |
| --- | --- | --- |
| xmcp, XSH 8a71ca7d | 2,742 k | 2,520 k |
| xmcp, XSH 763c36a8 | 2,570 k | 2,406 k |
| xmcp at 16e8ce6, XSH 763c36a8 | 2,615 k | 2,452 k |
| Official SDK | 1,081 k | 1,058 k |

- **The new XSH helps stdio most.** One call costs 16% less CPU time and 6% fewer instructions, and one-at-a-time
  throughput rises 29%. The threads created per call fall from 3 to 1 and the system calls per call from 62 to 31,
  five of which are the removed file lock.
- **The context switch rows are not comparable across XSH releases.** `bench.mjs` summed `ctxt_switches` over the
  threads alive when it sampled. Before XSH #925, work-list items ran on threads that exited, so their switches were
  never counted; since #925 the workers stay alive and their waits count. Whole-process counts from `wait4` show
  1.06 times as many switches on a work-list loop and 0.96 times on this bench fixture between the two pins
  ([XSH #959](https://github.com/laputa-systems/xsh/pull/959)). `bench.mjs` no longer reports the column.
- **`unix.write_all_fd` is worth 1.7% of the instructions** and two file operations per reply, with no change in
  latency beyond the spread.
- **HTTP is unchanged.** Its workers accept connections and do not pass through a work list per request.
- **Startup and memory are unchanged.** Ready takes 7 to 8 ms with the prepared cache and about 110 ms (90 to 170) without
  it, on both pins. After 20,000 calls the resident size had stopped growing: 33 MiB over stdio and 24 MiB over
  HTTP for xmcp, 154 and 170 MiB for the official server.
- **The official SDK still wins on stdio**, by 4.2 times in calls one at a time and 4.9 times in CPU per call,
  while xmcp idles in 5.6 times less memory. Over HTTP xmcp matches it one at a time and has 2.6 times its
  throughput 32 at a time.

### Per-call reductions, Linux x86-64, 2026-12-21

Five changes inside xmcp, with no change to what a server answers or to the per-call crash isolation: the server
capabilities and identity are computed once per registry, tools are found in an index, a plain object input schema is
compiled when it is checked, and the stdio loop passes typed work items. `dev/oracle/bench.mjs --subjects` ran xmcp
at b3199126 (before), xmcp with the changes (after) and the official v2 server in 9 alternating rounds of 2,000
calls one at a time and 2,000 calls 32 at a time per transport, inside the bench admission class, on a host with a
load average of 7 to 10. Read the per-pair ratios: median and, in brackets, the range over the pairs. The first
round of each subject fills the prepared cache, which is why the ready range starts so low.

Over stdio:

| | Before | After | After over before, per pair | Official SDK |
| --- | --- | --- | --- | --- |
| Ready, ms | 7.62 | 7.42 | 0.96 (0.28–1.10) | 136 |
| Idle memory, MiB | 19.8 | 20.2 | 1.02 (1.02–1.03) | 110 |
| Peak memory, MiB | 34.4 | 33.5 | 0.98 (0.93–1.01) | 136 |
| Calls one at a time, per s | 2,647 | 3,630 | 1.32 (1.23–1.57) | 11,459 |
| Same, p50 ms | 0.35 | 0.25 | 0.76 (0.62–0.82) | 0.06 |
| Same, p99 ms | 0.72 | 0.55 | 0.77 (0.62–0.84) | 0.60 |
| Calls 32 at a time, per s | 10,225 | 13,969 | 1.35 (1.27–1.43) | 16,596 |
| Same, p99 ms | 3.99 | 2.86 | 0.71 (0.55–0.81) | 4.22 |
| CPU per call, µs | 618 | 418 | 0.68 (0.62–0.71) | 143 |
| Context switches per call | 5.99 | 6.04 | 1.01 (1.00–1.02) | 1.13 |

Over HTTP:

| | Before | After | After over before, per pair | Official SDK |
| --- | --- | --- | --- | --- |
| Ready, ms | 7.17 | 7.22 | 0.97 (0.63–1.12) | 144 |
| Idle memory, MiB | 22.2 | 22.6 | 1.02 (1.01–1.02) | 113 |
| Peak memory, MiB | 23.9 | 24.0 | 1.01 (1.00–1.01) | 158 |
| Calls one at a time, per s | 2,137 | 3,121 | 1.32 (1.09–1.78) | 2,162 |
| Same, p99 ms | 0.86 | 0.61 | 0.69 (0.46–1.03) | 1.44 |
| Calls 32 at a time, per s | 8,862 | 10,290 | 1.14 (1.00–1.41) | 3,372 |
| Same, p99 ms | 6.70 | 5.04 | 0.82 (0.55–0.99) | 31.7 |
| CPU per call, µs | 588 | 400 | 0.71 (0.65–0.77) | 603 |
| Context switches per call | 2.27 | 2.23 | 0.99 (0.89–1.12) | 2.37 |

User-space instructions per call do not depend on the load. The in-process figure drives `dispatch.answer` from
`.work/tmp/inproc.xsh` over 2,000 calls minus a run with none, with one tool and with 31, and counts allocations with
`xsht profile`, whose hooks inflate the counts but not the differences. The last row is the whole server over stdio.

| After each change | 1 tool, k instructions | 31 tools, k instructions | Allocations |
| --- | --- | --- | --- |
| Before | 1,755.2 | 1,825.8 | 725 |
| Capabilities once per registry | 1,693.3 | 1,770.9 | 709 |
| Tools found in an index | 1,695.3 | 1,696.9 | 706 |
| Input schema compiled when checked | 1,071.3 | 1,072.1 | 401 |
| Server identity once per registry | 1,029.1 | 1,029.9 | 376 |
| Whole server, one at a time, before and after | 2,578 | 1,804 | |
| Whole server, 32 at a time, before and after | 2,417 | 1,661 | |

- **The compiled input schema is most of it.** `schema.violations` for `{name: Str}` falls from 787 k to 156 k
  instructions and from 384 to 67 allocations. An object schema of required, typed or enumerated properties is
  compiled; anything else, and any member the plan cannot hold, goes to the general validator. A test compares the two
  on a table of schemas and values, including the work limit, and the JSON Schema suites pass the same 1,053 and 781
  checks.
- **The tool index costs 0.1% with one tool** and saves 4.2% with 31.
- **Typed work items save 2.1% one at a time and 0.8% 32 at a time.** A key cannot stand in for the request,
  because the workers share nothing with the loop. The rest of the loop, about 740 k instructions per call, is
  XSH's work list and the per-call isolation workers, which this change leaves alone.
- **Against the official SDK**, xmcp over stdio now has 3.2 times fewer calls per second (4.3 before) and 2.9 times
  the CPU per call (4.3 before). The instructions of the official server per call, measured on the previous pin, were
  1,081 k.

##! Run the official SDKs and the conformance suite against XMCP, both ways.
##!
##!   pnpm --dir dev/oracle install --frozen-lockfile
##!   xsh dev/qualify.xsh
##!
##! Node.js runs only the reference peers. Exits 1 when anything fails.

use fixtures.support
use process

type Step = {name: Str, command: List[Str]}

const suite = "dev/oracle/node_modules/@modelcontextprotocol/conformance/dist/index.js"
const revisions = ["2026-07-28", "2025-11-25"]

## Run one step; print its output only when it fails.
proc attempt(step: Step) -> Result[Bool] {
  let command = step.command
  let output = run.capture --text --timeout=20m @command
  let passed = output.status.exited_with(0)
  let verdict = if passed { "ok  " } else { "FAIL" }
  print --flush f"{verdict} {step.name}"
  if ! passed { print --flush f"{output.stdout}\n{output.stderr}" }
  for line in output.stdout.lines() {
    if passed and rx"^(Total:|Not scored|  ✗|[0-9]+ checks passed)".matches(line) { print --flush f"       {line}" }
  }

  passed
}

proc main() {
  let xsh = process.which("xsh")?
  var outcomes = []
  tempdir state {
    let everything = support.start(xsh, "everything", [f"{state}", "0"])?
    let modern = support.launch(["node", "dev/oracle/server.mjs", "http", "0"])?
    let legacy = support.launch(["node", "dev/oracle/legacy-server.mjs", "http", "0"])?
    let local = [f"{xsh}", "fixtures/everything.xsh", "--", f"{state}"]
    let against = [f"{xsh}", "dev/client-against-oracle.xsh", "--"]
    let steps: List[Step] = collect {
      for script in ["client-against-xmcp.mjs", "legacy-client-against-xmcp.mjs"] {
        yield @[
          {name: f"{script} over stdio", command: ["node", f"dev/oracle/{script}", @local]},
          {name: f"{script} over HTTP", command: ["node", f"dev/oracle/{script}", everything.address]},
        ]
      }

      for revision in ["auto", @revisions] {
        let command = [@against, revision, "node", "dev/oracle/server.mjs", "stdio"]
        yield {name: f"XMCP client, SDK v2 over stdio, {revision}", command}
      }

      yield @[
        {
          name: "XMCP client, SDK v2 over HTTP",
          command: [
            @against,
            "auto",
            modern.address,
          ],
        },
        {
          name: "XMCP client, SDK v1 over stdio",
          command: [
            @against,
            "auto",
            "node",
            "dev/oracle/legacy-server.mjs",
            "stdio",
          ],
        },
        {
          name: "XMCP client, SDK v1 over HTTP",
          command: [
            @against,
            "auto",
            legacy.address,
          ],
        },
      ]
      for revision in revisions {
        let required = ["--requirements", revision]
        let driven = f"{xsh} fixtures/conformance-client.xsh --"
        yield @[
          {
            name: f"server conformance {revision}",
            command: [
              "node",
              suite,
              "server",
              "--url",
              everything.address,
              @required,
            ],
          },
          {
            name: f"client conformance {revision}",
            command: [
              "node",
              suite,
              "client",
              "--command",
              driven,
              @required,
            ],
          },
        ]
      }
    }

    for step in steps { outcomes += [attempt(step)?] }
  }?
  exit 1 when false in outcomes
}

##! Replay the native CI commands on the Darwin pair, retaining every command's result.

use json

type Receipt = {action_sha: Str, runtime_digest: Str, fallback_count: Int, runtime_usable: Bool, eval_marker: Str}

let launcher = e"LAUNCHER"?
let revision = (run.text git rev-parse HEAD).trim()
assert revision == e"GITHUB_SHA"?
let report = run.text $launcher receipt
let receipt = json.decode(report)?.require(Receipt)?
assert receipt.action_sha == e"MACOS27_ACTION_SHA"?
assert receipt.runtime_digest == "sha256:9a712cc983e1d5a6fb8137a7db63574d899bbe538b36d3162a87d9aee6673084"
assert receipt.runtime_usable and receipt.fallback_count == 0 and receipt.eval_marker == "source_pinned"
print (json.encode({revision, receipt})?)
const commands = [
  ["./xsh", "dev/check-runtime.xsh"],
  ["./xsht", "check", "."],
  ["./xsht", "lint", "."],
  ["./xsht", "test"],
]
tempdir staging {
  let root = staging / "case"
  root.mkdir()
  let archive = staging / "source.tar"
  run git archive --output $archive HEAD
  run tar -xf $archive -C $root
  let directory = (run.text dev/acquire $staging --darwin-arm64).trim()
  run cp f"{directory}/xsh" f"{directory}/xsht" $root
  cd (root) {
    var passed = true
    for command in commands {
      print --flush (json.encode(command)?)
      let result = run.capture --text $launcher run --mode nonroot --timeout 240 --env "PATH=.:/usr/bin:/bin" --env "XSH_PREPARED_CACHE=off" "--" @command
      print --flush f"{result.stdout}{result.stderr}"
      let complete = command != ["./xsht", "test"] or rx"[1-9][0-9]* passed; 0 failed; 0 skipped".matches(result.stdout + result.stderr)
      passed = passed and result.status.ok and complete
    }
    assert passed, "Darwin CLI shadow failed"
  }
}

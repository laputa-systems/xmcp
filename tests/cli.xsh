##! The command line and the example servers, as a user runs them.

use json

type Reply = {structuredContent: Map[Any], isError: Bool}

type Outcome = {status: Status, stdout: Str, stderr: Str}

proc xmcp(xsh: Path, ...words: List[Str]) -> Result[Outcome, Error] {
  let output = run.capture --text --timeout=30s $xsh xmcp.xsh @words
  Ok(Outcome(...output))
}

test test_help_is_complete_and_usage_errors_exit_2 { |ctx|
  let bare = xmcp(ctx.xsh_bin)?
  let help = xmcp(ctx.xsh_bin, "--help")?
  assert bare.status.exited_with(0) and help.status.exited_with(0) and bare.stdout == help.stdout
  assert "Maintained by Joshua Li: https://github.com/laputa-systems/xmcp" in help.stdout
  for command in ["info", "tools", "call", "resources", "read", "prompts", "prompt", "listen"] {
    assert f"\n  {command} " in help.stdout and f"      xmcp {command} " in help.stdout
    let page = xmcp(ctx.xsh_bin, command, "--help")?
    assert page.status.exited_with(0)
    assert "default: 60000ms" in page.stdout and "(default 60s)" in help.stdout
    for option in ["--timeout", "--revision", "--token-env", "--login"] {
      assert option in page.stdout and option in help.stdout
    }
  }

  assert xmcp(ctx.xsh_bin, "--version")?.stdout.starts_with("xmcp 0.1.0 (git ")
  for words in [["nonsense"], ["tools"], ["call", "x"], ["tools", "--nope"], ["tools", "--login", "--", "xsh"]] {
    let refused = xmcp(ctx.xsh_bin, @words)?
    assert refused.status.exited_with(2) and refused.stdout == "" and refused.stderr != ""
  }
}

test test_greeter { |ctx|
  let server = [f"{ctx.xsh_bin}", "examples/greeter.xsh"]
  let greeted = xmcp(ctx.xsh_bin, "call", "greet", "{\"name\":\"Ada\"}", "--", @server)?
  assert greeted.status.exited_with(0) and "Hello, Ada!" in greeted.stdout
  let wrong = xmcp(ctx.xsh_bin, "call", "greet", "{}", "--", @server)?
  assert wrong.status.exited_with(1) and "missing required property name" in wrong.stdout
  let missing = xmcp(ctx.xsh_bin, "call", "nope", "{}", "--", @server)?
  assert missing.status.exited_with(1) and missing.stdout == "" and missing.stderr.starts_with("xmcp: ")
}

test test_pins_reads_only_its_tree { |ctx|
  let tree = ctx.temp_root / "tree"
  fp"{tree}/one".mkdir()
  fp"{tree}/two".mkdir()
  fp"{tree}/one/data".write("hello\n")
  fp"{tree}/secret".write("hello\n")
  let digest = "5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"
  let lock = {schema_version: 1, inputs: [{name: "data", version: "1", sha256: digest, role: "source"}]}
  fp"{tree}/one/sources.lock.json".write(json.encode(lock)?)
  let server = [f"{ctx.xsh_bin}", "examples/pins.xsh", f"{tree}"]

  let projects = xmcp(ctx.xsh_bin, "call", "projects", "{}", "--", @server)?
  let listed = json.decode(projects.stdout)?.require(Reply)?
  assert json.encode(listed.structuredContent)? == "{\"projects\":[{\"inputs\":1,\"name\":\"one\"}]}"

  let good = "{\"project\":\"one\",\"input\":\"data\",\"file\":\"data\"}"
  let verdict = json.decode(xmcp(ctx.xsh_bin, "call", "verify_file", good, "--", @server)?.stdout)?.require(Reply)?
  assert verdict.structuredContent.get("matches")? == true

  let escape = "{\"project\":\"one\",\"input\":\"data\",\"file\":\"../secret\"}"
  let refused = xmcp(ctx.xsh_bin, "call", "verify_file", escape, "--", @server)?
  assert refused.status.exited_with(1) and digest not in refused.stdout

  let read = xmcp(ctx.xsh_bin, "read", "pins://one", "--", @server)?
  assert read.status.exited_with(0) and digest in read.stdout
  assert xmcp(ctx.xsh_bin, "read", "pins://two", "--", @server)?.status.exited_with(1)
}

test test_invalid_json_is_usage_error_before_starting_server { |ctx|
  let started = ctx.temp_root / "started"
  let server = [f"{ctx.xsh_bin}", "fixtures/cli-arguments.xsh", f"{started}"]
  for command in ["call", "prompt"] {
    for invalid in ["{", "[]", "null", "42"] {
      let refused = xmcp(ctx.xsh_bin, command, "unused", invalid, "--", @server)?
      assert refused.status.exited_with(2), refused.stderr
      assert refused.stdout == "" and "arguments must be a JSON object" in refused.stderr
      assert ! started.exists()?
    }
  }
  for invalid in ["{\"project\":123}", "{\"project\":null}", "{\"project\":[]}"] {
    let refused = xmcp(ctx.xsh_bin, "prompt", "review", invalid, "--", @server)?
    assert refused.status.exited_with(2), refused.stderr
    assert refused.stdout == "" and "expected Str" in refused.stderr
    assert ! started.exists()?
  }
  let greeted = xmcp(ctx.xsh_bin, "call", "greet", "{\"name\":\"Ada\"}", "--", @server)?
  assert greeted.status.exited_with(0) and "Hello, Ada!" in greeted.stdout, greeted.stderr
  assert started.read_text()? == "started"

  let prompted = xmcp(ctx.xsh_bin, "prompt", "review", "{\"project\":\"demo\"}", "--", @server)?
  assert prompted.status.exited_with(0) and "demo" in prompted.stdout, prompted.stderr
}

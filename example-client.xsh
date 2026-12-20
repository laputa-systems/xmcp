##! Drive only the local XMCP echo fixture with the selected XSH executable.

use bytes
use client
use process
use wire

pure result(frame: Bytes, id: Int) -> Result[Map[Any]] {
  let received = client.response(frame, id)?
  if let body = received.result {
    return Ok(body)
  }

  Err(error.failure("xmcp: fixture returned an RPC error"))
}

let discovery = wire.request(1, "server/discover", {})?
let list = wire.request(2, "tools/list", {})?
let call = wire.request(3, "tools/call", {name: "echo", arguments: {text: "Hello from XSH"}})?
let input = bytes.from_text(f"{discovery}\n{list}\n{call}\n")
let runtime = process.which("xsh")?
let script = p"server.xsh".resolve()?
let output = run.capture --bytes --timeout=5s $runtime $script < $input
assert output.status.ok
assert output.stderr == b""
let frames = output.stdout.split(b"\n")
assert frames.len() == 4 and frames[3] == b""
let discovered = result(frames[0], 1)?
assert discovered.get("supportedVersions")? == [wire.protocol_version()]
let listed = result(frames[1], 2)?
let tools = listed.get("tools")?.require(List[Map[Any]])?
assert tools[0].get("name")? == "echo"
let called = result(frames[2], 3)?
let content = called.get("content")?.require(List[Map[Any]])?
assert content[0].get("text")? == "Hello from XSH"
print "Hello from XSH"

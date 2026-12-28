##! XMCP's client against XMCP's server, over real processes and sockets.

use fixtures.support
use json
use mcp.client
use mcp.protocol
use mcp.url
use net
use time

proc answer(request: Map[Any]) -> Result[Map[Any], Error] {
  match request.get("method")? {
    "sampling/createMessage" => Ok({role: "assistant", model: "test", content: {type: "text", text: "Paris"}})
    "roots/list" => Ok({roots: []})
    else => Ok(client.accept(request, {response: "yes", name: "Ada"}))
  }
}

proc stop(note: Map[Any]) -> Result[Bool, Error] {
  Ok(note.get("method")? != "notifications/progress")
}

pure describe(revision: Str?) -> client.Options {
  client.options(
    "tests",
    "1.0.0",
    capabilities: {elicitation: {form: {}}, sampling: {}, roots: {}},
    answer:,
    revision:,
    quiet: 10s,
  )
}

pure first_text(result: Map[Any]) -> Result[Str] {
  result.get("content")?.require(List[Map[Any]])?[0].get("text")?.require()
}

proc exercise(connection: client.Connection) {
  assert client.tools(connection)?.len() > 10
  assert first_text(client.call(connection, "test_simple_text")?)? == "This is a simple text response for testing."
  assert client.call(connection, "test_error_handling")?.get("isError")? == true
  assert first_text(client.call(connection, "test_sampling", {prompt: "Capital?"})?)? == "LLM response: Paris"
  let asked = first_text(client.call(connection, "test_elicitation", {message: "Well?"})?)?
  assert "action=accept" in asked and "yes" in asked
  assert client.call(connection, "test_tool_with_progress", notice: stop) is Err(client.Fault.Canceled {..})
  assert client.read(connection, "test://static-text")?[0].get("mimeType")? == "text/plain"
  if let Err(client.Fault.Replied {code: code, ..}) = client.read(connection, "test://nowhere") {
    assert code in [protocol.invalid_params, -32002]
  } else {
    fail "a missing resource was found"
  }

  assert client.resources(connection)?.len() == 3
  assert client.templates(connection)?.len() == 1
  assert client.prompts(connection)?.len() > 3
  let prompt = client.prompt(connection, "test_prompt_with_arguments", arguments: {arg1: "a", arg2: "b"})?
  assert prompt.get("messages")?.require(List[Any])?.len() == 1
  let reference: Map[Any] = {type: "ref/prompt", name: "test_prompt_with_arguments"}
  let _ = client.complete(connection, reference, "arg1", "par")?
  client.close(connection)
}

test test_stdio_current_revision { |ctx|
  let connection = client.start(support.everything(ctx.xsh_bin, ctx.temp_root)?, describe(null))?
  assert connection.revision == "2026-07-28"
  exercise(connection)
}

test test_stdio_older_revision { |ctx|
  let connection = client.start(support.everything(ctx.xsh_bin, ctx.temp_root)?, describe("2025-11-25"))?
  assert connection.revision == "2025-11-25"
  exercise(connection)
}

test test_http_both_revisions { |ctx|
  let running = support.start(ctx.xsh_bin, "everything", [f"{ctx.temp_root}", "0"])?
  for revision in ["2026-07-28", "2025-11-25"] {
    let connection = client.connect(running.address, describe(revision))?
    assert connection.revision == revision
    exercise(connection)
  }
}

proc status(address: Str, method: Str, headers: List[url.Header], body: Bytes) -> Result[Int] {
  Ok(net.request({method, url: address, headers, body, timeout: 10s})?.status)
}

test test_http_refuses_what_it_must { |ctx|
  let running = support.start(ctx.xsh_bin, "everything", [f"{ctx.temp_root}", "0"])?
  let address = running.address
  let json_type = {name: "Content-Type", value: "application/json"}
  assert status(address, "GET", [], b"")? == 405
  assert status(address, "POST", [{name: "Content-Type", value: "text/plain"}], b"{}")? == 415
  assert status(address, "POST", [json_type], b"{")? == 400
  assert status(address, "POST", [json_type, {name: "Host", value: "evil.example"}], b"{}")? == 403
  assert status(address, "POST", [json_type, {name: "Origin", value: "https://evil.example"}], b"{}")? == 403
  assert status(address.replace("/mcp", with: "/other"), "POST", [json_type], b"{}")? == 404
}

proc think(request: Map[Any]) [fs, net, process, env, time, error, io] -> Result[Map[Any], Error] {
  time.sleep(1500ms)
  Ok(client.accept(request, {response: "yes"}))
}

test test_the_time_an_answer_takes_is_not_the_servers { |ctx|
  let options = client.options(
    "tests",
    "1",
    capabilities: {elicitation: {}},
    answer: think,
    revision: "2025-11-25",
    quiet: 1s,
    longest: 1200ms,
  )
  let server = support.start(ctx.xsh_bin, "everything", [f"{ctx.temp_root}", "0"])?
  for connection in [
    client.start(support.everything(ctx.xsh_bin, ctx.temp_root)?, options)?,
    client.connect(server.address, options)?,
  ] {
    assert "yes" in json.encode(client.call(connection, "test_elicitation", {message: "?"})?)?
    client.close(connection)
  }
}

test test_stdio_server_announcing_older_revision { |ctx|
  let command = support.command(ctx.xsh_bin, "older", [])?
  let connection = client.start(command, describe(null))?
  assert connection.revision == "2025-06-18"
  let tools = client.tools(connection)?
  assert tools.len() == 1
  assert tools[0].get("name")? == "echo"
  let reply = client.call(connection, "echo", {text: "hi"})?
  assert first_text(reply)? == "ECHO:hi"
  client.close(connection)
}

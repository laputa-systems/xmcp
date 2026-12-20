##! Drive an official server with XMCP's client.
##!
##! Usage: xsh dev/client-against-oracle.xsh -- REVISION URL
##!        xsh dev/client-against-oracle.xsh -- REVISION COMMAND [ARGS...]

use mcp.client
use mcp.protocol

proc answer(request: Map[Any]) -> Result[Map[Any], Error] {
  assert protocol.field(request, "method") == "elicitation/create"
  Ok(client.accept(request, {name: "Ada"}))
}

proc count_up(note: Map[Any]) [error, io] -> Result[Bool, Error] {
  let params = protocol.object(note, "params")
  print "progress" (protocol.field(params, "progress").require(Int)?)
  Ok(true)
}

proc stop(note: Map[Any]) -> Result[Bool, Error] {
  Ok(protocol.field(note, "method") != "notifications/progress")
}

pure first_text(result: Map[Any]) -> Result[Str] {
  let blocks = result.get("content")?.require(List[Map[Any]])?
  Ok(blocks[0].get("text")?.require()?)
}

proc drive(revision: Str, target: List[Str]) {
  let options = client.options(
    "xmcp",
    "0.1.0",
    capabilities: {elicitation: {form: {}}},
    answer:,
    revision: if revision == "auto" {
      null
    } else {
      revision
    },
  )
  let connection = if target[0].starts_with("http") {
    client.connect(target[0], options)?
  } else {
    client.start(target, options)?
  }
  print "revision" $connection.revision
  assert connection.server.get("instructions")? == "reference peer"
  let tools = client.tools(connection)?
  assert tools.len() == 5
  let sum = client.call(connection, "add", {a: 2, b: 3})?
  assert protocol.object(sum, "structuredContent").get("sum")? == 5
  assert client.call(connection, "fail")?.get("isError")? == true
  let broken = client.call(connection, "add", {a: "two", b: 3})
  assert broken is Err(client.Fault.Replied {..}) or broken?.get("isError")? == true
  assert first_text(client.call(connection, "ask")?)? == "hello Ada"
  assert first_text(client.call(connection, "count", notice: count_up)?)? == "done"
  assert client.call(connection, "hang", notice: stop) is Err(client.Fault.Canceled {..})
  assert client.read(connection, "memo://note")?[0].get("text")? == "remember"
  assert client.resources(connection)?.len() == 1
  assert client.read(connection, "memo://none") is Err(client.Fault.Replied {..})
  let greeting = client.prompt(connection, "greet", arguments: {name: "Ada"})?
  assert greeting.get("messages")?.require(List[Map[Any]])?.len() == 1
  for i in range(50) {
    let next = client.call(connection, "add", {a: i, b: 1})?
    assert protocol.object(next, "structuredContent").get("sum")? == i + 1
  }

  client.close(connection)
  print "ok"
  Ok(())
}

drive(args[0], args[1..])

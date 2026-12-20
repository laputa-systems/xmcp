##! The client the official conformance suite drives. Arguments: SERVER_URL.

use env
use json
use mcp.client
use mcp.oauth
use mcp.protocol
use net

const document = "https://conformance-test.local/client-metadata.json"

proc visit(address: Str) -> Result[Str, Error] {
  let response = net.request({method: "GET", url: address, redirects: 0, redirect_limit: "return", timeout: 10s})?
  for header in response.headers {
    return Ok(header.value) when header.name.lower() == "location"
  }

  Err(error.failure(f"authorization answered {response.status} without a redirect"))
}

proc answer(request: Map[Any]) -> Result[Map[Any], Error] {
  let content: Map[Any] = if e"MCP_CONFORMANCE_SCENARIO"? == "sep-2322-client-request-state" {
    {confirmed: true}
  } else {
    {}
  }
  Ok(client.accept(request, content))
}

proc notice(note: Map[Any]) -> Result[Bool, Error] {
  Ok("method" in note)
}

proc argument(name: Str, property: Map[Any], listed: Map[Any]) -> Any {
  return protocol.field(listed, "inputSchema") when name == "schema"
  return property.get("default") ?? null when "default" in property
  match protocol.field(property, "type") {
    "integer" | "number" => if name == "b" { 3 } else { 5 }
    "boolean" => true
    "object" => ({})
    "array" => []
    else => "test"
  }
}

proc identities(address: Str, context: Map[Any]) -> Result[List[oauth.Identity]] {
  return Ok([]) unless "client_id" in context
  let empty: Map[Str] = {}
  let known = oauth.locate(address, empty)?
  let secret = if "client_secret" in context { context.get("client_secret")?.require(Str)? } else { null }
  Ok([oauth.Identity(issuer: known.issuers[0], client_id: context.get("client_id")?.require()?, secret:)])
}

proc exercise(connection: client.Connection, context: Map[Any]) {
  var planned = protocol.field(context, "toolCalls").require(List[Map[Any]]) ?? []
  let listed = client.tools(connection)?
  for tool in listed {
    let name = tool.get("name")?.require(Str)?
    var arguments: Map[Any] = {}
    let properties = protocol.object(protocol.object(tool, "inputSchema"), "properties")
    for key in properties.keys() { arguments[key] = argument(key, protocol.object(properties, key), listed[0]) }
    if planned.is_empty() {
      let _ = client.call(connection, name, arguments, notice:)?
    }
  }

  for call in planned {
    let _ = client.call(connection, call.get("name")?.require()?, protocol.object(call, "arguments"))?
  }

  let offered = protocol.object(connection.server, "capabilities")
  if "resources" in offered {
    for resource in client.resources(connection)? {
      let _ = client.read(connection, resource.get("uri")?.require()?)?
    }
  }

  if "prompts" in offered {
    for prompt in client.prompts(connection)? {
      let _ = client.prompt(connection, prompt.get("name")?.require()?)?
    }
  }

  Ok(())
}

proc drive(address: Str) {
  let empty: Map[Any] = {}
  let given = env.get_or("MCP_CONFORMANCE_CONTEXT", "")?
  let context = if given == "" { empty } else { json.decode(given)?.require(Map[Any])? }
  let login = oauth.login(
    visit,
    "http://localhost:3000/callback",
    clients: identities(address, context)?,
    document:,
  )
  let connection = client.connect(
    address,
    client.options(
      "xmcp-conformance",
      "0.1.0",
      capabilities: {elicitation: {form: {applyDefaults: true}}},
      answer:,
      login:,
    ),
  )?
  exercise(connection, context)
  client.close(connection)
}

drive(args[0])

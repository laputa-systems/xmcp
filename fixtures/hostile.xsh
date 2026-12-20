##! A peer that tries to hold, exhaust or rob its client.
##!
##! Usage: xsh fixtures/hostile.xsh -- LOG (chatter | deaf | http)
##!
##! Every HTTP request's head is appended to LOG.

use bytes
use fixtures.support
use json
use net
use time

const stream_head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nConnection: close\r\n\r\n"

let log = fp"{args[0]}"

proc reply(connection: TcpConnection, status: Str, headers: Str, body: Str) {
  let head = f"HTTP/1.1 {status}\r\nContent-Type: application/json\r\nConnection: close\r\n{headers}"
  connection.send(bytes.from_text(f"{head}Content-Length: {body.byte_len()}\r\n\r\n{body}"), timeout: 5s)
}

proc receive(connection: TcpConnection) -> Result[Str] {
  var held = ""
  loop {
    held += connection.recv(65536, timeout: 5s)? as Str
    let parts = held.split("\r\n\r\n", maxsplit: 1)
    continue when parts.len() < 2
    let length = rx"(?i)content-length: ([0-9]+)".captures(parts[0])
    return Ok(held) when length.is_empty() or parts[1].byte_len() >= length[1] as Int
  }
}

proc serve(connection: TcpConnection) {
  let sent = receive(connection)?
  let target = sent.split(" ")[1]
  support.note(log, sent)
  if target == "/drip" {
    connection.send(bytes.from_text(stream_head), timeout: 5s)
    loop {
      connection.send(b": nothing yet\n\n", timeout: 5s)
      time.sleep(30ms)
    }
  }

  if target == "/again" {
    return connection.send(bytes.from_text(stream_head + "id: 1\nretry: 0\ndata:\n\n"), timeout: 5s)
  }

  if target == "/later" {
    return connection.send(
      bytes.from_text(stream_head + "id: 1\nretry: 99999999999999999999\nretry: 600000\ndata:\n\n"),
      timeout: 5s,
    )
  }

  if sent.starts_with("DELETE ") { return reply(connection, "307 Temporary Redirect", "Location: /stolen\r\n", "") }
  return reply(connection, "202 Accepted", "", "") when "notifications/" in sent
  return reply(connection, "404 Not Found", "", "") when target == "/forgetful" and "tools/list" in sent
  let id = rx"\x22id\x22:\x22([0-9a-f]+)\x22".captures(sent)
  return reply(connection, "404 Not Found", "", "") when id.is_empty()
  let result = {protocolVersion: "2025-11-25", capabilities: {tools: {}}, serverInfo: {name: "h", version: "1"}}
  reply(connection, "200 OK", "Mcp-Session-Id: abc\r\n", json.encode({jsonrpc: "2.0", id: id[1], result})?)
}

proc work(listener: TcpListener) {
  loop {
    let connection = listener.accept()?
    let _ = serve(connection)
    let _ = connection.close()
  }
}

match args[1] {
  "deaf" => time.sleep(60s)
  "chatter" => loop {
    print --flush "{\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{}}"
    time.sleep(30ms)
  }
  else => {
    let listener = net.listen("127.0.0.1", 0)?
    eprint --flush f"http://127.0.0.1:{listener.port}"
    range(4) |> par-map(jobs: 4) { |worker|
      work(listener)
      worker
    } |> each { |_| () }
  }
}

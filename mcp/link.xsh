##! The way back to whoever is waiting for one running call.

use bytes
use fs
use json
use mcp.protocol
use net
use unix

## A connection whose response becomes an event stream with the first message.
## `opened` is a path that exists once the stream has started. `wanted`, when
## given, is a path that exists until the client cancels the call.
export type Channel = {connection: TcpConnection, opened: Path, wanted: Path? = null}

## Where a call's notifications go. Stdio carries the path that appears when
## the call is canceled, inside the directory that serializes writes.
export enum Link { Detached, Stdio(Path), Http(Channel) }

const send_timeout = 30s
const stream_head = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nCache-Control: no-store\r\nX-Accel-Buffering: no\r\nConnection: close\r\n\r\n"

proc write_all(data: Bytes) {
  var rest = data
  while ! rest.is_empty() {
    let written = unix.write_fd(1, rest)?
    rest = rest.slice(written, rest.len() - written)
  }

  Ok(())
}

## Start the event stream before there is a message to send.
export proc open(channel: Channel) -> Result[Unit, Error] {
  channel.opened.write("")
  channel.connection.send(bytes.from_text(stream_head), timeout: send_timeout)
}

## Write one message to the peer. Concurrent calls never interleave frames.
export proc send(link: Link, message: Map[Any]) -> Result[Unit, Error] {
  let frame = json.encode(message)?
  match link {
    Detached => Ok(())
    Stdio(marker) => {
      let turn = fs.lock(marker.parent())?
      write_all(bytes.from_text(frame + "\n"))
      fs.unlock(turn)
    }
    Http(channel) => {
      var text = f"data: {frame}\n\n"
      if ! channel.opened.exists() {
        channel.opened.write("")
        text = stream_head + text
      }

      channel.connection.send(bytes.from_text(text), timeout: send_timeout)
    }
  }
}

## True once the peer canceled the call or went away.
export proc canceled(link: Link) -> Result[Bool, Error] {
  match link {
    Detached => Ok(false)
    Stdio(marker) => marker.exists()
    Http(channel) => {
      let wanted = channel.wanted
      return Ok(true) when wanted != null and ! wanted.exists()
      match channel.connection.recv(1, timeout: 0ms) {
        Ok(received) => Ok(received.is_empty())
        Err(.Timeout {..}) => Ok(false)
        Err(_) => Ok(true)
      }
    }
  }
}

## Replace a small file so that other workers see the old or the new text. It
## need not survive a crash, so nothing is synced.
export proc publish(path: Path, text: Str) -> Result[Unit, Error] {
  let staged = fs.temp_sibling(path)?
  staged.write(text)
  staged.rename(to: path, overwrite: true)
}

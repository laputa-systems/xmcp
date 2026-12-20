##! Bounded, synchronous stdio transport for explicit tool registrations.

use bytes
use io
use wire

proc emit(frame: Bytes, tools: List[wire.Tool]) {
  let response = wire.handle_frame(frame, tools)?
  if let text = response {
    io.write_stdout(text + "\n")
    io.flush_stdout()
  }
}

## Validate the application registrations and serve bounded stdin until EOF.
export proc serve(tools: List[wire.Tool]) {
  wire.check_tools(tools)
  let max_frame = 65536
  var pending = b""
  loop {
    let chunk = io.stdin_read(4096)?
    if chunk.is_empty() {
      guard pending.is_empty() else {
        io.write_stderr("xmcp: incomplete stdio frame\n")
        exit 1
      }
      return
    }

    let pieces = chunk.split(b"\n")
    for index in range(0, pieces.len()) {
      let piece = pieces[index]
      if pending.len() + piece.len() > max_frame {
        io.write_stderr("xmcp: stdio frame exceeds 65536 bytes\n")
        exit 1
      }

      pending = bytes.concat([pending, piece])
      if index + 1 != pieces.len() {
        emit(pending, tools)
        pending = b""
      }
    }
  }
}

##! Bounded, synchronous stdio transport for the echo fixture.

use bytes
use io
use wire

proc emit(frame: Bytes) {
  let response = wire.handle_frame(frame)?
  if let text = response {
    io.write_stdout(text + "\n")
    io.flush_stdout()
  }
}

proc serve() {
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
        emit(pending)
        pending = b""
      }
    }
  }
}

serve()

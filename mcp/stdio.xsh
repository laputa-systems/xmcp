##! Serve one client over standard input and output.
##!
##! Calls run concurrently, so a slow call never delays another or its own
##! cancellation. Handlers must not print: stdout belongs to the protocol.

use bytes
use fs
use io
use json
use mcp
use mcp.dispatch
use mcp.legacy
use mcp.link
use mcp.protocol
use random

const at_end = "end of input"

type Job = {request: protocol.Frame, marker: Path, key: Str}

enum Work { Read(Bytes), Perform(Job), Follow(Path, Str) }

enum Done {
    Reading(List[protocol.Frame], Bytes),
    Finished(Str),
    Ended,
}

type Settings = {registry: dispatch.Registry, session: Path, max_frame: Int}

proc read_frames(rest: Bytes, max_frame: Int) -> Result[Done] {
  var pending = rest
  loop {
    let chunk = io.stdin_read(65536)?
    if chunk.is_empty() {
      return Err(error.failure("stdin closed inside a frame")) unless pending.is_empty()
      return Ok(Ended)
    }

    let pieces = chunk.split(b"\n")
    let frames: List[protocol.Frame] = collect {
      for index in range(pieces.len()) {
        if pending.len() + pieces[index].len() > max_frame {
          return Err(error.failure(f"a frame exceeds {max_frame} bytes"))
        }

        pending = if pending.is_empty() { pieces[index] } else { bytes.concat([pending, pieces[index]]) }
        if index + 1 < pieces.len() {
          yield protocol.decode(pending.utf8() ?? "") unless pending.trim().is_empty()
          pending = b""
        }
      }
    }

    return Ok(Reading(frames, pending)) unless frames.is_empty()
  }
}

proc reply_to(settings: Settings, request: protocol.Frame, to: link.Link) -> Result[Map[Any]] {
  let meta: Map[Any] = if "_meta" in request.params {
    (request.params.get("_meta") ?? null).require(Map[Any]) ?? { |_| {} }
  } else {
    {}
  }
  let modern = protocol.version_key in meta
  if ! modern and settings.session.exists() {
    return legacy.answer(settings.registry, settings.session, request, to)
  }

  protocol.metadata_refusal(request) ?? dispatch.answer(settings.registry, request, to)?
}

proc perform(settings: Settings, work: Work) -> Result[Done] {
  match work {
    Read(rest) => read_frames(rest, settings.max_frame)
    Follow(marker, key) => {
      let ended = [link.Stdio(marker)] |> par-map(jobs: 1, settle: true) { |out|
        legacy.follow(settings.registry, settings.session, out)?
      }
      if let Err(problem) = ended[0] {
        eprint --flush f"mcp: {problem.message}"
      }

      Ok(Finished(key))
    }
    Perform(call) => {
      # A marker appears when its call should stop: empty when the client canceled the
      # call, and `at_end` when input ended and a reply may still be read.
      let to = link.Stdio(call.marker)
      let request = call.request
      return Ok(Finished(call.key)) when call.marker.exists() and call.marker.read_text()? == ""
      let replies = [request] |> par-map(jobs: 1, settle: true) { |asked| reply_to(settings, asked, to)? }
      let reply = replies[0] ?? { protocol.failure(request.id, protocol.internal_error, .message) }
      if ! (call.marker.exists() and call.marker.read_text()? == "") { link.send(to, reply) }
      Ok(Finished(call.key))
    }
  }
}

## Serve until stdin closes and every accepted call has finished. At most
## `jobs` calls run at once. `waiting` bounds those and the ones in the queue, and
## calls beyond it are refused.
export proc serve(server: mcp.Server, jobs = 8, waiting = 1024, max_frame = 4194304) -> Result[Unit, Error] {
  let registry = dispatch.prepare(server, random.secure_bytes(32)?)?
  tempdir markers {
    let settings = Settings(registry:, session: markers / "session", max_frame:)
    let output = link.Stdio(markers / "0")
    let first: List[Work] = [Read(b"")]
    let queue = first.to_queue()
    var running: Map[Path] = {}
    var listening = []
    var accepted = 0
    for done in queue |> par-map(jobs: jobs + 2) { |work| perform(settings, work)? } {
      let frames = match done {
        Finished(key) => {
          running = running.remove(key)
          if key in listening { listening = listening |> where . != key }
          continue
        },
        Reading(frames, rest) => {
          queue.push(Read(rest))
          frames
        },
        Ended => {
          for marker in running.values() {
            if ! marker.exists() { link.publish(marker, at_end) }
          }

          []
        },
      }

      for frame in frames {
        match frame.kind {
          protocol.Refused => link.send(output, frame.body)
          protocol.Answered => if settings.session.exists() { legacy.deliver(settings.session, frame) }
          protocol.Told => {
            let key = json.encode(protocol.field(frame.params, "requestId"))?
            if frame.method == "notifications/cancelled" and key in running { (running.get(key)?).write("") }
          }
          protocol.Asked => {
            let key = json.encode(frame.id)?
            if key in running {
              link.send(output, protocol.failure(frame.id, protocol.invalid_request, "Request ID is in use"))
              continue
            }

            if legacy.opens(frame) and ! settings.session.exists() {
              settings.session.mkdir()
              link.send(output, legacy.open(registry, settings.session, frame)?)
              running["follow"] = markers / "follow"
              listening += ["follow"]
              queue.push(Follow(markers / "follow", "follow"))
              continue
            }

            if running.len() >= waiting {
              link.send(output, protocol.failure(frame.id, protocol.internal_error, "Too many calls are waiting"))
              continue
            }

            if frame.method == "subscriptions/listen" {
              if listening.len() + 1 >= jobs {
                link.send(output, protocol.failure(frame.id, protocol.internal_error, "Too many subscriptions"))
                continue
              }

              listening += [key]
            }

            accepted += 1
            let marker = markers / f"{accepted}"
            running[key] = marker
            queue.push(Perform(Job(request: frame, marker:, key:)))
          }
        }
      }
    }
  }?
  Ok(())
}

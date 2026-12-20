##! Start fixture programs from tests.

use fs
use process

## One running fixture and the address it printed.
export type Running = {child: ProcessHandle, address: Str}

## Start a server that prints its address as the first line of standard error.
## The caller's scope stops it.
export proc launch(command: List[Str]) -> Result[Running, Error] {
  let child = process.spawn_duplex(process.command_argv(command[0], command), 120s)?
  var line = ""
  while ! line.ends_with("\n") {
    let part = child.read_stderr(1, timeout: 10s)?
    return Err(error.failure(f"{command[0]} printed no address: {line}")) when part == null
    line += part as Str
  }

  Ok(Running(child:, address: line.trim()))
}

## Start a server from this directory.
export proc start(xsh: Path, script: Str, arguments: List[Str]) -> Result[Running, Error] {
  launch(command(xsh, script, arguments)?)
}

## The command that runs one fixture.
export proc command(xsh: Path, script: Str, arguments: List[Str]) -> Result[List[Str], Error] {
  Ok([f"{xsh}", f"{fp"fixtures/{script}.xsh".resolve()?}", "--", @arguments])
}

## The command that serves fixtures/everything.xsh over stdio.
export proc everything(xsh: Path, state: Path) -> Result[List[Str], Error] {
  command(xsh, "everything", [f"{state}"])
}

## Add one line to a file that several workers write.
export proc note(path: Path, line: Str) -> Result[Unit, Error] {
  let turn = fs.lock(path.parent())?
  path.write((path.read_text() ?? "") + line + "\n")
  fs.unlock(turn)
}

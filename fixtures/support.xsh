##! Start fixture programs from tests.

use process

## One running fixture and the address it printed.
export type Running = {child: ProcessHandle, address: Str}

## Start a fixture that prints its address as the first line of standard error.
## The caller's scope stops it.
export proc start(xsh: Path, script: Str, arguments: List[Str]) -> Result[Running, Error] {
  let command = [f"{xsh}", f"{fp"fixtures/{script}.xsh".resolve()?}", "--", @arguments]
  let child = process.spawn_duplex(process.command_argv(command[0], command), 120s)?
  var line = ""
  while ! line.ends_with("\n") {
    let part = child.read_stderr(1, timeout: 10s)?
    return Err(error.failure(f"{script} printed no address: {line}")) when part == null
    line += part as Str
  }

  Ok(Running(child:, address: line.trim()))
}

## The command that serves fixtures/everything.xsh over stdio.
export proc everything(xsh: Path, state: Path) -> Result[List[Str], Error] {
  Ok([f"{xsh}", f"{p"fixtures/everything.xsh".resolve()?}", "--", f"{state}"])
}

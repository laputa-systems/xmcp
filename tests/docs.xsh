##! The programs in the documentation compile, and quoted files are quoted exactly.

proc programs(text: Str) -> Result[List[Str]] {
  let parts = text.split("```xsh\n")
  [parts[index].split("\n```")[0] + "\n" for index in range(1, parts.len())]
}

test test_readme_programs_compile { |ctx|
  let found = programs(p"README.md".read_text()?)?
  assert found.len() >= 3
  assert p"examples/greeter.xsh".read_text()?.ends_with(found[0])
  let xsht = ctx.xsh_bin.parent() / "xsht"
  let root = p".".resolve()?
  for index in range(found.len()) {
    let program = ctx.temp_root / f"program-{index}.xsh"
    program.write(found[index])
    let checked = env ({XSH_MODULE_PATH: root}) { run.capture --text --timeout=60s $xsht check $program }?
    assert checked.status.exited_with(0), checked.stderr
  }
}

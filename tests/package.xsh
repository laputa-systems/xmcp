##! The release archive works on its own, away from this repository.

use archive
use hash
use process

const revision = "0123456789abcdef0123456789abcdef01234567"

test test_archive_is_reproducible_and_runs_from_anywhere { |ctx|
  let xsh = ctx.xsh_bin
  let first = ctx.temp_root / "first"
  let second = ctx.temp_root / "second"
  for directory in [first, second] { run --timeout=60s $xsh dev/package.xsh $revision $directory }
  assert hash.sha256(first / "xmcp.tar.xz")? == hash.sha256(second / "xmcp.tar.xz")?
  assert hash.sha256(first / "xmcp.tar.xz")?.hex() in (first / "SHA256SUMS").read_text()?

  let home = ctx.temp_root / "home"
  let elsewhere = ctx.temp_root / "elsewhere"
  elsewhere.mkdir()
  archive.extract(first / "xmcp.tar.xz", home, .Tar)
  let installed = home / "xmcp"
  fp"{elsewhere}/server.xsh".write((installed / "examples/greeter.xsh").read_text()?)
  cd (elsewhere) {
    env ({XSH_MODULE_PATH: ""}) {
      let told = run.capture --text --timeout=30s $xsh (installed / "xmcp.xsh") --version
      assert told.status.exited_with(0), told.stderr
      assert told.stdout == f"xmcp 0.1.0 (git {revision})\n"
      let listed = run.capture --text --timeout=30s $xsh (installed / "xmcp.xsh") tools -- \
        $xsh (installed / "examples/pins.xsh") $installed
      assert listed.status.exited_with(0), listed.stderr
      assert "verify_file" in listed.stdout
    }

    env ({XSH_MODULE_PATH: installed}) {
      let greeted = run.capture --text --timeout=30s $xsh (installed / "xmcp.xsh") call greet "{\"name\":\"Ada\"}" -- \
        $xsh server.xsh
      assert greeted.status.exited_with(0), greeted.stderr
      assert "Hello, Ada!" in greeted.stdout
    }
  }?
}

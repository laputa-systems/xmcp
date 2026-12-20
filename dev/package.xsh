##! Build the release archive of one source revision.
##!
##!   xsh dev/package.xsh REVISION DIRECTORY
##!
##! Writes xmcp.tar.xz and SHA256SUMS. The same files give the same bytes.

use archive
use hash

const contents = [
  p"LICENSE",
  p"README.md",
  p"docs/parity.md",
  p"docs/qualification.md",
  p"docs/roadmap.md",
  p"dev/acquire",
  p"sources.lock.json",
  p"xsht-config.ini",
  p"mcp.xsh",
  p"xmcp.xsh",
]

proc main(revision: Str, directory: Path) {
  guard rx"^[0-9a-f]{40}$".matches(revision) else { return Err(error.failure("REVISION must be a full commit hash")) }
  let modules = [fp"mcp/{child.path.name()}" for child in fs.children(p"mcp")?]
  let examples = [fp"examples/{child.path.name()}" for child in fs.children(p"examples")?]
  let sources = [@contents, @modules, @examples]
  directory.mkdir()
  let packed = directory / "xmcp.tar.xz"
  let part = directory / ".xmcp.tar.xz.part"
  tempdir staging {
    for source in sources {
      let target = staging / "xmcp" / source
      target.parent().mkdir()
      source.copy(to: target)
    }

    let program = staging / "xmcp/xmcp.xsh"
    let text = program.read_text()?
    let stamped = text.replace("const source = \"unreleased\"", with: f"const source = \"{revision}\"")
    return Err(error.failure("xmcp.xsh has no revision to stamp")) when stamped == text
    program.write(stamped)
    archive.create(staging / "xmcp.tar.xz", staging, [fp"xmcp/{source}" for source in sources], .Tar)
    (staging / "xmcp.tar.xz").copy(to: part)
  }?
  part.rename(to: packed, overwrite: true)
  fp"{directory}/SHA256SUMS".write_atomic(f"{hash.sha256(packed)?.hex()}  xmcp.tar.xz\n")
}

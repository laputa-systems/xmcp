##! Answer questions about the inputs a tree of repositories has pinned.
##!
##! Reads every PROJECT/sources.lock.json under a directory, in the format
##! laputa-systems/buildlib defines, and changes nothing.
##!
##!   xsh xmcp.xsh call projects '{}' -- xsh examples/pins.xsh ~/repos
##!   xsh xmcp.xsh read pins://python-build -- xsh examples/pins.xsh ~/repos

use hash
use json
use mcp
use mcp.stdio

type Input = {name: Str, version: Str, sha256: Str, role: Str?, target: Str?, license: Str?, size: Int?}

type Lock = {schema_version: Int, inputs: List[Input]}

type Project = {name: Str, inputs: Int}

type Projects = {projects: List[Project]}

type Search = {project: Str, name: Str?, role: Str?, target: Str?}

type Found = {inputs: List[Input]}

type Verify = {project: Str, input: Str, file: Str}

type Verdict = {matches: Bool, expected: Str, actual: Str}

let read_only: Map[Any] = {annotations: {readOnlyHint: true, openWorldHint: false}}
let base = fp"{args.get(0) ?? "."}".resolve()?

proc projects() -> Result[List[Str]] {
  with root = fs.open_root(base)? {
    [child.name() for child in root.children(p".")?.children if root.exists(fp"{child}/sources.lock.json") ?? false]
  }
}

proc load(project: Str) -> Result[Lock] {
  return Err(error.failure(f"no project named {project}; call projects")) unless project in projects()?
  with root = fs.open_root(base)? {
    json.decode(root.read_text(fp"{project}/sources.lock.json".require()?)?)?.require(Lock)?
  }
}

proc list_projects(call: mcp.Call) -> Result[Map[Any], Error] {
  mcp.structured(Projects([{name, inputs: load(name)?.inputs.len()} for name in projects()?]))
}

proc find_inputs(call: mcp.Call) -> Result[Map[Any], Error] {
  let wanted = call.args.require(Search)?
  let inputs = [
    input
    for input in load(wanted.project)?.inputs
    if wanted.name == null or input.name == wanted.name
    if wanted.role == null or input.role == wanted.role
    if wanted.target == null or input.target == wanted.target
  ]
  mcp.structured(Found(inputs:))
}

proc verify_file(call: mcp.Call) -> Result[Map[Any], Error] {
  let wanted = call.args.require(Verify)?
  let pinned = load(wanted.project)?.inputs |> where .name == wanted.input
  return Ok(mcp.failed(f"{wanted.project} pins no input named {wanted.input}")) when pinned.is_empty()
  let data = with root = fs.open_root(base / wanted.project)? { root.read_bytes(fp"{wanted.file}".require()?)? }?
  let actual = hash.sha256(data).hex()
  mcp.structured(Verdict(matches: actual == pinned[0].sha256, expected: pinned[0].sha256, actual:))
}

proc read_lock(call: mcp.Call) -> Result[Map[Any], Error] {
  let project = call.args.get("project")?.require(Str)?
  return Err(mcp.Refusal.Missing(uri: call.name)) unless project in projects()?
  Ok(mcp.contents([mcp.text_contents(call.name, json.encode(load(project)?)?, mime: "application/json")]))
}

proc complete_project(ask: mcp.Completing) -> Result[List[Str], Error] {
  Ok(projects()? |> where .starts_with(ask.value))
}

proc review(call: mcp.Call) -> Result[Map[Any], Error] {
  let project = call.args.get("project")?.require(Str)?
  let lock = mcp.text_contents(f"pins://{project}", json.encode(load(project)?)?, mime: "application/json")
  let request = f"Review the pinned inputs of {project}. Name any without a license and any outdated version."
  Ok(
    mcp.messages([mcp.message(mcp.FromUser, mcp.text_block(request)), mcp.message(mcp.FromUser, mcp.resource_block(lock))]),
  )
}

stdio.serve(
  mcp.server(
    "pins",
    "1.0.0",
    instructions: "Pinned build inputs of local repositories. Start with the projects tool.",
    tools: [
      mcp.tool("projects", "List projects with a lock file.", list_projects, output: json.schema(Projects), more: read_only),
      mcp.tool(
        "find_inputs",
        "Find a project's pinned inputs by name, role or target triple.",
        find_inputs,
        input: json.schema(Search),
        output: json.schema(Found),
        more: read_only,
      ),
      mcp.tool(
        "verify_file",
        "Compare a file in a project with the SHA-256 pinned for an input.",
        verify_file,
        input: json.schema(Verify),
        output: json.schema(Verdict),
        more: read_only,
      ),
    ],
    templates: [
      mcp.resource_template(
        "pins://{project}",
        "Lock file",
        read_lock,
        complete: complete_project,
        more: {
          mimeType: "application/json",
        },
      ),
    ],
    prompts: [
      mcp.prompt(
        "review",
        "Review a project's pins.",
        review,
        arguments: [
          mcp.Argument(name: "project", required: true),
        ],
        complete: complete_project,
      ),
    ],
  ),
)

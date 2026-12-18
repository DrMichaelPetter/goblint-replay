# goblint-replay

Explore Goblint's local TD3 decisions in a self-contained HTML file. The OCaml
executable reads traces and renders per-function CFGs with Graphviz. The embedded
JavaScript viewer runs locally without a server or a build step of its own.

See the [roadmap](ROADMAP.md) for ideas on tracing individual CFG transfers,
watching domain values and explaining solver updates.

## Build

Use an OCaml 4.14+ switch with Dune 3.8+, `yojson`, `re` and `ppx_blob`.
Install Graphviz (`dot`) on your PATH. Goblint is a separate executable.

If `../analyzer` has a compatible local opam switch, you can reuse it without
installing any packages. From `goblint-replay/`, link it once (skip this if
`_opam` already exists) and refresh the current shell:

```sh
opam switch link ../analyzer .
eval "$(opam env)"
```

Alternatively, in a separate compatible switch, run `opam install . --deps-only`.
Then build and test:

```sh
dune build
dune runtest
```

If Dune reports missing `re` or `ppx_blob`, compare `opam switch show` with
`command -v ocamlc`. Run `eval "$(opam env)"` if your shell still points to a
different switch. Check that `../analyzer/goblint --version` says `Dune profile:
trace` before recording a run.

## Try it

```sh
dune exec goblint-replay -- ../analyzer/goblint \
  --trace set --trace branch --trace solchange \
  --enable ana.int.interval --disable ana.int.def_exc examples/loop.c
```

Open `replay.html` in a browser. Enter `i ->` in **Watch lines** and select
the first widening at the loop head. Compare the old value, equation result and
new value. On Goblint `82ae77c24` this is decision 5 of 12. The next visit
computes `[0,10]` but leaves the stored interval unchanged. The following
narrowing reuses that result. Click **Reused from step 7** to see its messages.

To try calls with different argument values:

```sh
dune exec goblint-replay -- -o calls.html ../analyzer/goblint \
  --trace combine --trace set examples/calls.c
```

Select `increment` and compare the two contexts. Expand **Equation stack &
context** to inspect the printed input context. This stack describes recursive
equation evaluation, which may run against the direction of control flow.

All options after the Goblint executable go to Goblint. The wrapper prepends
the capture options shown below, leaves stdout alone and captures stderr in a
temporary file. It deletes the file after successful parsing and prints its
location if Goblint or parsing fails. Goblint writes `cfgs/` in the current
directory. The wrapper uses DOT files created or rewritten during this run.
Avoid running concurrent analyses in that directory.

## Saved traces

To keep the raw log, run Goblint yourself in a directory with no old `cfgs/`:

```sh
../analyzer/goblint --enable exp.cfgdot --enable dbg.trace.context \
  --trace sol --trace sol2 --trace postsolver \
  --trace branch --trace set examples/loop.c 2>trace.txt

dune exec goblint-replay -- --trace-file trace.txt --cfg-dir cfgs \
  --json replay.json -o replay.html
```

`--json` optionally writes the same data embedded in the page, including SVGs.
Without matching graphs the timeline and inspectors still work. Node IDs are
run-specific; never combine the log with graphs from another run. Use trusted
DOT files, as they are passed to `dot`. Reports can contain source paths, code,
values and diagnostic messages; review before sharing.

## Navigation

| Action | Control |
|---|---|
| Previous / next matching decision | ← / → |
| Previous / next matching change | Shift + ← / → |
| Previous / next visit to the current node and context | ↑ / ↓ |
| First / last matching decision | Home / End |
| Play / pause | Space |
| Search recorded messages | `/` |
| Inspect another node at the current decision | Click its CFG node |
| Watch matching lines across visited nodes | Enter a JavaScript regex, e.g. `i ->` or `lockset:` |

Navigation filters leave the full history intact. Blue marks the active node,
green marks nodes with an earlier decision in the current context, and an
orange outline marks a node selected for inspection. Use the buttons below the
graph to jump between its visits. The timeline shows up to 101 surrounding
decisions; the slider covers all matches. Filled circles denote changes.

The channel checkboxes toggle message visibility. Choose which channels to
record with Goblint's `--trace` options. Search matches message text and
subsystem names. Highlighting compares trimmed lines between adjacent value
panels; it does not implement a domain's abstract equality.

## Scope and assumptions

- Targets fresh, sequential, default TD3 runs with space optimization off.
  `sol2: eq` opens a nested frame; `sol: Var:` completes it; `sol: Changed`
  identifies a change. Each step is a local decision in completion order.
  Phase and `wp` labels assume the default phased widening/narrowing strategy.
- Ordinary trace records belong to the innermost active evaluation. An
  evaluation may include several incoming edges. The log does not identify
  every intermediate edge state. Initialization, global/entry writes and
  postsolving are outside this timeline.
- Context IDs are assigned to normalized printed contexts. Distinct contexts
  with identical text cannot be distinguished. Values and watches use pretty
  output, including any omissions in the domain's printer.
- The parser depends on Goblint's text conventions. It stops at postsolving or
  an unmatched decision and reports unfinished frames. Truncation inside a
  value or immediately before a `Changed` marker can go undetected.
- Intended for focused debugging runs. The input is read record by record;
  completed steps and all embedded report data must fit in memory.

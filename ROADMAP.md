# Future extensions

The main debugging question is **where did this abstract value lose precision?**
The [current replay](README.md#scope-and-assumptions) shows the old value, the
equation result and the new value at each local TD3 decision. A single equation
can evaluate several incoming CFG edges. To explain the result, we want to
inspect each contribution and the messages emitted while computing it.

Keep the OCaml postprocessor and offline JavaScript viewer independent of
Goblint. Retain the text importer for existing traces. The ideas below are
proposals; the suggested next milestone is per-edge tracing.

## Improvements using existing traces

- **Compare two visits.** Pin a decision and compare it with another visit
  to the same node, including visits in a different context. Show both sets
  of messages alongside the values.
- **Navigate by watch.** Jump to the next or previous visit where the lines
  matched by a regex changed. Label this as a textual comparison: printers
  may omit data or change the order of bindings.
- **Navigate nested evaluations.** Use the recorded parent IDs to jump to
  the enclosing equation, step over a nested evaluation or inspect its
  children. Distinguish the solver's evaluation stack from the C call stack.
- **Link source and CFG.** Select a source line to find all corresponding
  nodes and visits. Optionally bundle the source from the recorded run so
  later edits cannot change what the replay shows.
- **Open saved reports.** Let a generic local webpage load the existing
  `--json` export. Keep the self-contained HTML option for sharing small cases.

## Phase 2: Inspect individual transfers

Start with a small, opt-in Goblint change. Add a `transfer` trace subsystem
around the individual transfer in `src/framework/constraints.ml`, where
Goblint already sets and restores the current and next source locations.
Record the input after the predecessor read and the output before joining
it with other predecessor contributions.

The first implementation could emit machine-readable begin/end markers into
the existing trace stream. The postprocessor would group ordinary `M.trace`
messages using a stack of open scopes. Existing analysis-specific trace calls
would stay unchanged.

Record enough information to distinguish:

- The parent equation, transfer ID and nesting of calls. Close scopes on
  exceptional exits and flag incomplete scopes in truncated traces.
- Source and destination `Node.show_id`, edge kind, source span and position
  within a chain of transfers on a minimized CFG edge.
- A run-local context ID based on Goblint's context equality. Keep printed
  contexts for inspection.
- Initialization, solving and postsolving. Verification can repeat the same
  transfer after convergence.

**First test:** in [the loop example](examples/loop.c), select the widening
decision that changes `i` from `0` to `[0,2147483647]`. The viewer should show
the initialization contribution `0`, the back-edge contribution `1`, the
joined result `[0,1]` and the widened value. Clicking either incoming edge
should reveal only its own trace messages. Use [the calls example](examples/calls.c)
to check that callee messages stay separate from the caller's messages.

### Structured values and messages

If text markers prove too fragile, add an optional JSON Lines output mode in
Goblint. A callback at `src/util/tracing/goblint_tracing.ml:printtrace` could
capture each complete document after subsystem filtering. Include a format
version, sequence number, phase, scope ID, subsystem and message text. Keep
the event format separate from the viewer's report JSON.

Reuse domain `to_yojson` implementations and the analysis names provided by
`src/analyses/mCPRegistry.ml`. Preserve path alternatives and fall back to
pretty text for components with missing or incomplete serializers. This would
allow a watch such as `base → value domain → i` to follow a binding across the
CFG. Domain-internal temporaries still need an explicit trace or watch point.
Viewer filters can only reveal messages enabled during recording.

## Phase 3: Explain solver updates

- Record start values, reads, side-effect contributions and committed writes
  for local and global unknowns. Include the first write from bottom. A
  contribution alone does not tell us what the solver stored.
- Link each read to the last recorded write, each equation to its incoming
  transfers, and each call to the chosen callee context. Show which readers
  were destabilized and why an equation ran again.
- Record the actual update operation and solver equality decision, including
  reused results. Use these events to jump to the first widening or a change
  in a watched component when the domain exposes that information.
- Cross-check the reconstructed final values against Goblint's `node_state`
  and `global-state` results for retained, reachable unknowns. Distinguish
  unrecorded values from bottom and from states removed during pruning.
- Extend coverage to space optimization, incremental restarts and other
  solvers once their cache, reset and reuse behavior can be represented.

## Larger runs and integrations

Keep full history available when applying navigation filters. For large
recordings, consider capture filters by function, node or analysis, value
deduplication, compressed chunks and lazy loading. Mark gaps caused by capture
filters explicitly. Emit the CFG before solving so a timeout can still leave
a usable partial report.

Possible integrations:

- [Voblint](https://github.com/ManuelLerchner/Voblint-Verification-Master-Thesis/blob/main/pages/replay_state.js):
  use its event reducer and periodic checkpoints as a reference if replaying
  dependencies and stability becomes expensive.
- [GobView](https://github.com/goblint/gobview): embed the replay alongside
  its function graph and state inspector.
- [GobPie](https://github.com/goblint/GobPie): explore source breakpoints and
  reverse stepping over recorded decisions. Evaluating arbitrary C expressions
  at historical steps would require more than serialized display values.
- [Perfetto](https://ui.perfetto.dev/): export nested evaluation and transfer
  spans with searchable arguments, complementing Goblint's timing traces.

open Trace

type local = { node: string; label: string; location: string; context: int }
type frame = {
  id: int;
  parent: int option;
  var: local;
  phase: string;
  reused: bool;
  mutable messages: record list;
}
type step = {
  frame: frame;
  wp: bool;
  old: string;
  rhs: string;
  value: string;
  mutable changed: bool;
}
type run = { steps: step list; contexts: string list; warnings: string list }

let node = regex {|^node (-?[0-9]+) "(.*?)"(?:, |$)|}
let fn = regex {|^(call of|entry state of) .*? \((-?[0-9]+)\)|}
let location = regex {|^(.*) on (.*)$|}
let operation = regex {|, phase: (?:[^,]*\.)?(Widen|Narrow), called:|}

let substring_from s i = String.sub s i (String.length s - i)

(* Context documents have different indentation in eq, solve and Var records. *)
let normalize s =
  String.split_on_char '\n' s |> List.map String.trim |> String.concat " "

let parse_local intern raw =
  let raw = normalize raw in
  let with_context = String.starts_with ~prefix:"L:(" raw in
  let m = Re.exec location (substring_from raw (if with_context then 3 else 2)) in
  let body = Re.Group.get m 1 in
  let id, stop =
    match Re.exec_opt node body with
    | Some m -> Re.Group.get m 1, Re.Group.stop m 2 + 1
    | None ->
      let m = Re.exec fn body in
      let prefix = if Re.Group.get m 1 = "call of" then "ret" else "fun" in
      prefix ^ Re.Group.get m 2, Re.Group.stop m 0
  in
  let context =
    if with_context then intern (String.sub body (stop + 2) (String.length body - stop - 3))
    else 0
  in
  {node = id; label = String.sub body 0 stop; location = Re.Group.get m 2; context}

let field name = Re.compile (Re.str ("\n" ^ name ^ ": "))
let old_field = field "Old value" and rhs_field = field "Eqd" and new_field = field "New value"
let wp_field = regex {| \(wp: (true|false)\)$|}

let split_at re text =
  let m = Re.exec re text in
  String.sub text 0 (Re.Group.start m 0), substring_from text (Re.Group.stop m 0)

let parse ic =
  let contexts = Hashtbl.create 32 and names = ref [] in
  let intern s =
    match Hashtbl.find_opt contexts s with
    | Some id -> id
    | None ->
      let id = Hashtbl.length contexts + 1 in
      Hashtbl.add contexts s id;
      names := s :: !names;
      id
  in
  let local = parse_local intern in
  let stack = ref [] and serial = ref 0 and phase = ref "Unknown" in
  let steps = ref [] and pending = ref None and warnings = ref [] in
  let warn msg = warnings := msg :: !warnings in
  let attach frame record = frame.messages <- record :: frame.messages in
  let begin_eq reused text =
    let var = local text in
    let parent = match !stack with [] -> None | f::_ -> Some f.id in
    incr serial;
    stack := {id = !serial; parent; var; phase = !phase; reused; messages = []} :: !stack
  in
  let finish text =
    let head, tail = split_at old_field text in
    let old, tail = split_at rhs_field tail in
    let rhs, value = split_at new_field tail in
    let m = Re.exec wp_field head in
    let wp = Re.Group.get m 1 = "true" in
    let var = local (String.sub head 5 (Re.Group.start m 0 - 5)) in
    match !stack with
    | frame :: rest when frame.var = var && value <> "" ->
      stack := rest;
      let step = {frame; wp; old; rhs; value; changed = false} in
      steps := step :: !steps;
      pending := Some step
    | _ -> raise Not_found
  in
  let consume ({system; text; line} as r) =
    let starts prefix = String.starts_with ~prefix text in
    try
      match system with
      | "postsolver" -> raise Exit
      | "sol2" ->
        pending := None;
        if starts "solve L:" then
          phase := (match Re.exec_opt operation text with
              | Some m -> Re.Group.get m 1 | None -> "Unknown")
        else if starts "eq reused L:" then begin_eq true (substring_from text 10)
        else if starts "eq L:" then begin_eq false (substring_from text 3)
      | "sol" when starts "Var: L:" -> finish text
      | "sol" when starts "Changed" -> Option.iter (fun s -> s.changed <- true) !pending
      | "sol" -> ()
      | _ ->
        (* cache, solchange and domain comparisons may follow Var before
           control returns to the enclosing equation. *)
        match !pending, !stack with
        | Some s, _ -> attach s.frame r
        | None, f::_ -> attach f r
        | _ -> ()
    with Not_found | Invalid_argument _ ->
      warn (Printf.sprintf "Stopped at line %d: incomplete or unmatched TD3 record." line);
      raise Exit
  in
  (try Trace.iter ic consume with Exit -> ());
  if !stack <> [] then
    warn (Printf.sprintf "%d unfinished equations omitted." (List.length !stack));
  if !steps = [] then
    failwith "No completed local TD3 decisions. Use a trace build with --trace sol --trace sol2.";
  if !names = [] then warn "Contexts absent: visits may be combined. Record with --enable dbg.trace.context.";
  {steps = List.rev !steps; contexts = List.rev !names; warnings = List.rev !warnings}

let step_json {frame=f; wp; old; rhs; value; changed} =
  let message {line; system; text} =
    `Assoc ["line", `Int line; "system", `String system; "text", `String text]
  in
  `Assoc [
    "id", `Int f.id; "parent", (match f.parent with None -> `Null | Some i -> `Int i);
    "node", `String f.var.node; "context", `Int f.var.context;
    "label", `String f.var.label; "location", `String f.var.location;
    "phase", `String f.phase; "wp", `Bool wp; "reused", `Bool f.reused;
    "old", `String old; "rhs", `String rhs; "value", `String value; "changed", `Bool changed;
    "messages", `List (List.rev_map message f.messages)
  ]

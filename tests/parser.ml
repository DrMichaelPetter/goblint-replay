open Replay
open Td3

let parse text =
  let path, oc = Filename.open_temp_file "td3-test" ".txt" in
  Fun.protect ~finally:(fun () -> Sys.remove path) (fun () ->
      output_string oc text;
      close_out oc;
      In_channel.with_open_text path Td3.parse)

let nested = {|[Info] banner
%%% sol2: solve L:(call of f (42), [base:()]) on test.c:1, phase: Td3.Base.Widen, called: false
%%% sol2: eq L:(call of f (42), [base:()]) on test.c:1
%%% combine: before
%%% sol2: solve L:(node -3 "i++", [base:(),
           other:()]) on test.c:2, phase: Td3.Base.Narrow, called: false
%%% sol2: eq L:(node -3 "i++", [base:(),
                other:()]) on test.c:2
  %%% foo-bar: first
     second
%%% sol: Var: L:(node -3 "i++", [base:(),
                                other:()]) on test.c:2 (wp: true)
Old value: {x -> top}
Eqd: {x ->
         [0,10]}
New value: {x -> [0,10]}
%%% cache: size 0
%%% sol: Changed
%%% solchange: changed x
%%% sol2: destabilize L:node -3
%%% combine: after
%%% sol: Var: L:(call of f (42), [base:()]) on test.c:1 (wp: false)
Old value: bot
Eqd: bot
New value: bot
|}

let () =
  let result = parse (nested ^ "%%% postsolver: one_var\n%%% combine: ignored\n" ^ nested) in
  assert (result.warnings = []);
  assert (result.contexts = ["[base:()]"; "[base:(), other:()]"]);
  match result.steps with
  | [child; parent] ->
    assert (child.changed && not parent.changed);
    assert (child.frame.parent = Some parent.frame.id);
    assert (child.frame.var.node = "-3" && parent.frame.var.node = "ret42");
    assert (child.frame.phase = "Narrow" && child.wp && parent.frame.phase = "Widen");
    assert (child.rhs = "{x ->\n         [0,10]}");
    let messages s = List.rev_map (fun r -> r.Trace.text) s.frame.messages in
    assert (messages child = ["first\n     second"; "size 0"; "changed x"]);
    assert (messages parent = ["before"; "after"])
  | _ -> assert false

let () =
  let result = parse {|%%% sol2: eq reused L:node 5 "i < 10" on test.c:2
%%% sol: Var: L:node 5 "i < 10" on test.c:2 (wp: true)
Old value: [0,max]
Eqd: [0,10]
New value: [0,10]
%%% sol: Changed
%%% sol2: eq L:node 6 "i++" on test.c:3
%%% sol: Var: L:node 6 "i++" on test.c:3 (wp: false)
Old value: bot|} in
  assert (List.length result.steps = 1);
  assert ((List.hd result.steps).frame.reused);
  assert (List.length result.warnings >= 2)

let () =
  match parse "%%% branch: no TD3 trace" with
  | exception Failure _ -> ()
  | _ -> assert false

let () =
  let path, oc = Filename.open_temp_file "html-test" ".html" in
  Report.html oc {|{"text":"</script><script>window.injected = true</script>"}|};
  close_out oc;
  let html = In_channel.with_open_bin path In_channel.input_all in
  Sys.remove path;
  assert (not (Re.execp (Re.compile (Re.str "<script>window.injected")) html))

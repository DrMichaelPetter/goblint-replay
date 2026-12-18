module Nodes = Set.Make (String)

let rec dot_files path =
  match (Unix.lstat path).st_kind with
  | S_DIR -> Sys.readdir path |> Array.to_list |> List.sort String.compare
             |> List.concat_map (fun name -> dot_files (Filename.concat path name))
  | S_REG when Filename.check_suffix path ".dot" -> [path]
  | _ -> []

let files dir = if Sys.file_exists dir then dot_files dir else []

(* exp.cfgdot always writes into ./cfgs. A second invocation in the same
   directory may leave graphs from an unrelated program with reused node IDs. *)
let fresh_graphs dir =
  let before = Hashtbl.create 32 in
  let stamp path =
    let s = Unix.stat path in
    s.st_ino, s.st_size, s.st_mtime, s.st_ctime
  in
  List.iter (fun path -> Hashtbl.add before path (stamp path)) (files dir);
  fun () -> files dir |> List.filter (fun path ->
      Hashtbl.find_opt before path <> Some (stamp path))

let node_decl = Trace.regex {|^[ \t]*((?:ret|fun)?-?[0-9]+) \[|}

let graph_nodes path =
  In_channel.with_open_text path (fun ic ->
      let rec loop acc =
        match input_line ic with
        | exception End_of_file -> acc
        | line ->
          match Re.exec_opt node_decl line with
          | None -> loop acc
          | Some m -> loop (Nodes.add (Re.Group.get m 1) acc)
      in loop Nodes.empty)

let render path =
  let args = [|"dot"; "-Tsvg"; "-Nfontname=Helvetica"; "-Efontname=Helvetica";
               "-Efontsize=11"; "-Nfontsize=12"; Unix.realpath path|] in
  let ic = Unix.open_process_args_in "dot" args in
  let svg = In_channel.input_all ic in
  match Unix.close_process_in ic with
  | WEXITED 0 -> svg
  | _ -> failwith ("Graphviz failed to render " ^ path)

let strings xs = `List (List.map (fun x -> `String x) xs)

let data (run : Td3.run) paths =
  let visited = List.fold_left (fun set (s : Td3.step) -> Nodes.add s.frame.var.node set)
      Nodes.empty run.steps in
  let remaining = ref visited and warnings = ref run.warnings in
  let graph path =
    let nodes = graph_nodes path in
    if Nodes.disjoint nodes visited then None else
      let name = Filename.remove_extension (Filename.basename path) in
      if not (Nodes.subset (Nodes.inter nodes visited) !remaining) then
        failwith "Overlapping CFG node IDs. Use a clean cfgs directory from a single run.";
      let svg = try render path with
        | Failure msg -> warnings := msg :: !warnings; ""
      in
      remaining := Nodes.diff !remaining nodes;
      Some (`Assoc ["name", `String name; "nodes", strings (Nodes.elements nodes); "svg", `String svg])
  in
  let graphs = List.filter_map graph paths in
  if not (Nodes.is_empty !remaining) then
    warnings := Printf.sprintf "Missing CFG for %d nodes. Use --enable exp.cfgdot and the same run's cfgs directory."
        (Nodes.cardinal !remaining) :: !warnings;
  `Assoc [
    "version", `Int 1; "contexts", strings run.contexts; "warnings", strings !warnings;
    "graphs", `List graphs; "steps", `List (List.map Td3.step_json run.steps)
  ]

let html oc json =
  let write = output_string oc in
  write "<!doctype html><html lang=\"en\"><meta charset=\"utf-8\"><style>";
  write [%blob "../viewer/style.css"];
  write "</style>";
  write [%blob "../viewer/index.html"];
  write "<script id=\"data\" type=\"application/json\">";
  (* Even inside an inert script tag, a C string may contain </script>. *)
  write (Re.replace_string (Re.compile (Re.char '<')) ~by:"\\u003c" json);
  write "</script><script>";
  write [%blob "../viewer/replay.js"];
  write "</script></html>\n"

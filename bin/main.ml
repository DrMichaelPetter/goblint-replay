open Replay

let trace = ref "" and cfg = ref "cfgs" and output = ref "replay.html" and json = ref ""
let command = ref []
let usage = "Usage: goblint-replay [OPTIONS] --trace-file TRACE\n\
             \       goblint-replay [OPTIONS] GOBLINT [GOBLINT_OPTIONS] SOURCE..."

let options = [
  "--trace-file", Arg.Set_string trace, "FILE Read captured TD3 stderr";
  "--cfg-dir", Arg.Set_string cfg, "DIR Read per-function .dot files (default: cfgs)";
  "-o", Arg.Set_string output, "FILE Standalone HTML report (default: replay.html)";
  "--json", Arg.Set_string json, "FILE Also save the data embedded in the report";
]

let parse path = In_channel.with_open_text path Td3.parse

let run program args =
  let flags = ["--enable"; "exp.cfgdot"; "--enable"; "dbg.trace.context";
               "--trace"; "sol"; "--trace"; "sol2"; "--trace"; "postsolver"] in
  let path, oc = Filename.open_temp_file "goblint-replay" ".log" in
  let pid =
    try Unix.create_process program (Array.of_list (program :: flags @ args))
          Unix.stdin Unix.stdout (Unix.descr_of_out_channel oc)
    with exn -> close_out_noerr oc; Sys.remove path; raise exn
  in
  close_out oc;
  match snd (Unix.waitpid [] pid) with
  | WEXITED 0 ->
    let result = try parse path with exn ->
        Printf.eprintf "Captured stderr: %s\n" path; raise exn in
    Sys.remove path;
    result
  | _ -> failwith ("Goblint failed. Captured stderr: " ^ path)

let main () =
  (* Leave every argument after the executable untouched, including --trace. *)
  Arg.parse options (fun program ->
      command := program :: Array.to_list (Array.sub Sys.argv (!Arg.current + 1)
                                            (Array.length Sys.argv - !Arg.current - 1));
      Arg.current := Array.length Sys.argv - 1) usage;
  if !output = !json || (!trace <> "" && (!trace = !output || !trace = !json)) then
    failwith "Choose different paths for the input trace, HTML report and JSON export.";
  let result, paths = match !command, !trace with
    | [], "" -> Arg.usage options usage; exit 2
    | [], path -> parse path, Report.files !cfg
    | program :: args, "" when !cfg = "cfgs" ->
      let graphs = Report.fresh_graphs !cfg in
      let result = run program args in
      result, graphs ()
    | _ -> failwith "Use --trace-file and --cfg-dir for existing runs, or supply a Goblint command."
  in
  let data = Report.data result paths in
  let encoded = Yojson.Safe.to_string data in
  if !json <> "" then Out_channel.with_open_bin !json (fun oc -> output_string oc encoded);
  Out_channel.with_open_bin !output (fun oc -> Report.html oc encoded);
  let open Yojson.Safe.Util in
  data |> member "warnings" |> to_list |> List.iter (fun w -> prerr_endline (to_string w));
  Printf.printf "%s: %d decisions, %d changes\n" !output (List.length result.steps)
    (List.length (List.filter (fun (s : Td3.step) -> s.changed) result.steps))

let () =
  try main () with
  | Sys_error msg | Failure msg -> prerr_endline msg; exit 1
  | Unix.Unix_error (err, op, path) ->
    Printf.eprintf "%s %s: %s\n" op path (Unix.error_message err); exit 1

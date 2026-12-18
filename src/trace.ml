(** Goblint writes a whole pretty-printed document per marker, often multiline. *)
type record = { line: int; system: string; text: string }

let regex s = Re.compile (Re.Perl.re s)
let marker = regex {|^[ \t]*%%% ([^:\n]+): ?|}
let ansi = regex {|\x1b\[[0-9;]*m|}

let iter ic emit =
  let buf = Buffer.create 512 and current = ref None in
  let flush () =
    Option.iter (fun (line, system) ->
        emit { line; system; text = Buffer.contents buf }
      ) !current;
    Buffer.clear buf
  in
  let rec loop n =
    match input_line ic with
    | exception End_of_file -> flush ()
    | s ->
      let s = if String.contains s '\027' then Re.replace_string ansi ~by:"" s else s in
      begin match Re.exec_opt marker s with
        | Some m ->
          flush ();
          current := Some (n, Re.Group.get m 1);
          let start = Re.Group.stop m 0 in
          Buffer.add_substring buf s start (String.length s - start)
        | None when Option.is_some !current ->
          Buffer.add_char buf '\n';
          Buffer.add_string buf s
        | None -> ()
      end;
      loop (n + 1)
  in
  loop 1

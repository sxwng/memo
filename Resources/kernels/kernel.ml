(* Memo's OCaml session: a script for OCaml's own toplevel that runs code blocks one after another. See PROTOCOL.md. *)
#load "unix.cma";;
#load "str.cma";;

module Memo_session = struct
  exception Leave of int
  let leave code = raise (Leave code)

  let token = Sys.getenv "MEMO_TOKEN" and folder = Sys.getenv "MEMO_DIR"
  let files = ref 0

  let frame kind argument =
    Format.print_flush ();
    print_string (Printf.sprintf "\x1e%s\t%s\t%s\x1e" token kind argument);
    flush stdout

  let send kind text =
    incr files;
    let path = Filename.concat folder (Printf.sprintf "ml%d" !files) in
    let file = open_out_bin path in
    output_string file text;
    close_out file;
    frame kind path

  let text print =
    let buffer = Buffer.create 256 in
    let ppf = Format.formatter_of_buffer buffer in
    print ppf;
    Format.pp_print_flush ppf ();
    Buffer.contents buffer

  let print_outcome = !Toploop.print_out_phrase
  (* The exception that stopped the block, and what to say about it. *)
  let stopped : (exn * string) option ref = ref None

  (* Takes the place of what the toplevel prints after each phrase: values show, definitions don't. *)
  let show outcome =
    let printed () = text (fun ppf -> print_outcome ppf outcome) in
    match outcome with
    | Outcometree.Ophr_eval _ -> (match printed () with "- : unit = ()\n" -> () | value -> send "result" value)
    | Outcometree.Ophr_signature _ -> ()
    | Outcometree.Ophr_exception (problem, _) ->
      stopped := Some (problem, match problem with
        | Sys.Break -> "Stopped."
        | Leave code -> Printf.sprintf "exit %d" code
        | _ -> String.trim (printed ()))

  (* `File "…/block-c1", line 2, characters 3-5:` is `Line 2, characters 3-5:` in a note. *)
  let without_file said =
    let named = Str.regexp (Printf.sprintf "File \"%s/block-[^\"]*\", " (Str.quote folder)) in
    String.concat "" (List.map (function Str.Text t -> t | Str.Delim _ -> "") (Str.full_split named said))
    |> Str.global_replace (Str.regexp "^line") "Line" |> String.trim

  (* The lines of the note's own code that led to an exception, from OCaml's trace. *)
  let places path trace =
    let called = Str.regexp "^\\(Raised at\\|Raised by primitive operation at\\|Called from\\) \\(.*\\) in file \"\\(.*\\)\".*, lines? \\([0-9]+\\)" in
    let place line =
      if not (Str.string_match called line 0) then None
      else
        let name = Str.matched_group 2 line and file = Str.matched_group 3 line and number = Str.matched_group 4 line in
        let inside = if name = "<unknown>" then "" else ", in " ^ name in
        if file = path then Some (Printf.sprintf "    line %s%s" number inside)
        else if Filename.dirname file = folder then Some (Printf.sprintf "    an earlier block, line %s%s" number inside)
        else if Filename.dirname file = Sys.getcwd () then Some (Printf.sprintf "    %s, line %s%s" (Filename.basename file) number inside)
        else None
    in
    let once lines line = match lines with last :: _ when last = line -> lines | _ -> line :: lines in (* recursion *)
    List.filter_map place (String.split_on_char '\n' trace) |> List.fold_left once [] |> List.rev |> List.filteri (fun i _ -> i < 12)

  (* Loading a file runs its phrases without showing any values. So they run here, where the file has been read to its
     end and nothing has run yet, and none are left to run after it. What goes wrong is still explained by the toplevel. *)
  let parse = !Toploop.parse_use_file
  let running showing ppf lexbuf =
    List.iter (fun phrase -> if not (Toploop.execute_phrase showing ppf (Toploop.preprocess_phrase ppf phrase)) then raise Exit) (parse lexbuf);
    []

  let silent = ref false
  let quiet_phrase code =
    let good = ref false and before = !Toploop.parse_use_file in
    silent := true;
    Fun.protect ~finally:(fun () -> silent := false; Toploop.parse_use_file := before) (fun () ->
      ignore (text (fun ppf ->
        Toploop.parse_use_file := running false ppf;
        good := try Toploop.execute_phrase false ppf (!Toploop.parse_toplevel_phrase (Lexing.from_string code)) with Sys.Break -> raise Sys.Break | _ -> false)));
    !good

  let run path =
    stopped := None;
    (* So #use finds the files beside the note. OCaml remembers what a folder held, and there may be new ones. *)
    let here = Sys.getcwd () in
    ignore (quiet_phrase (Printf.sprintf "#remove_directory %S;;" here) && quiet_phrase (Printf.sprintf "#directory %S;;" here));
    let good = ref false and said = ref "" in
    (try
       said := text (fun ppf ->
         Toploop.parse_use_file := running true ppf;
         good := Toploop.use_input ppf (Toploop.File path))
     with _ ->
     (* OCaml's own way of saying that it has said what was wrong, such as a file that isn't there. *)
       said := "The block stopped here.");
    match !stopped with
    | Some (Leave 0, _) -> true
    | Some ((Sys.Break | Leave _), message) -> send "error" message; false
    | Some (_, message) -> send "error" (String.concat "\n" (message :: places path !said)); false
    | None ->
      (match without_file !said with
       | "" -> ()
       | "Interrupted." -> send "error" "Stopped."
       | said -> send (if !good then "result" else "error") said);
      !good

  (* #require is ocamlfind's. It is looked for when first needed, and takes this one's place. *)
  let require name =
    if not (List.mem name [ "unix"; "str" ]) then
      if quiet_phrase "#use \"topfind\";;" then ignore (quiet_phrase (Printf.sprintf "#require %S;;" name))
      else begin
        stopped := Some (Exit, Printf.sprintf "#require needs ocamlfind, which isn't installed. With opam, run this in the Terminal app: opam install ocamlfind %s" name);
        raise Exit
      end

  let finish good =
    Format.print_flush ();
    Format.pp_print_flush Format.err_formatter ();
    prerr_string (Printf.sprintf "\x1e%s\tdone\t\x1e" token);
    flush stderr;
    frame "done" (if good then "ok" else "error")

  let rec uninterrupted work = try work () with Sys.Break -> uninterrupted work

  let start () =
    Unix.putenv "MEMO_TOKEN" "";
    Sys.catch_break true;
    Out_channel.set_buffered stdout false; (* what a long loop prints shows while it runs *)
    Toploop.print_out_phrase := (fun _ outcome -> show outcome);
    Toploop.add_directive "require" (Toploop.Directive_string require) { section = "Memo"; doc = "Loads a package." };
    (* Warnings go through here. *)
    let warnings = Buffer.create 256 in
    Format.pp_set_formatter_output_functions Format.err_formatter (Buffer.add_substring warnings) (fun () ->
      let said = Buffer.contents warnings in
      Buffer.clear warnings;
      let shown = without_file said in
      if not !silent && said <> "\n" then prerr_string (if String.trim said = shown then said else shown ^ "\n");
      flush stderr);
    Printexc.record_backtrace true;
    let opening = Printf.sprintf "\x1e%s\trun\t" token in
    let size = String.length opening in
    try
      while true do
        let line = uninterrupted (fun () -> input_line stdin) in
        if String.length line > size && String.sub line 0 size = opening then begin
          let good = try run (String.sub line size (String.length line - size)) with Sys.Break -> send "error" "Stopped."; false in
          uninterrupted (fun () -> finish good)
        end
      done
    with End_of_file -> ()
end;;

let exit = Memo_session.leave;;
Memo_session.start ();;

(lang dune 3.8)
(name goblint-replay)
(maintainers "goblint-replay developers")
(generate_opam_files true)
(package
 (name goblint-replay)
 (synopsis "Offline replay of Goblint TD3 traces")
 (depends (ocaml (>= 4.14)) (yojson (>= 2.0)) re ppx_blob))

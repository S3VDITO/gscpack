# Vendored: gsc-tool.exe

This directory ships an **unmodified** build of
[xensik/gsc-tool](https://github.com/xensik/gsc-tool) (v1.6.2, `iw5/pc`),
the IW-engine GSC compiler/decompiler that `gscpack` drives as an external
tool for the GSC source <-> bytecode half of the pipeline.

- License: **GPL-3.0** — see `LICENSE` (full text) and the upstream repo
  for the source code: https://github.com/xensik/gsc-tool
- This binary is redistributed verbatim, as permitted by GPL-3.0 §6.
- All credits for gsc-tool belong to xensik and contributors.

`gscpack` itself is independent of gsc-tool for everything container-side
(fastfile parsing, hash tables, zone scanning, patching, rebuilding) —
gsc-tool is only invoked as a subprocess for `comp` / `decomp`.

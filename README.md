# gscpack

**IW5 (Call of Duty: Modern Warfare 3 / TeknoMW3) GSC fastfile recompiler.**

Decompile *every* GSC script out of a signed fastfile (`common_mp.ff` & co),
edit the sources, compile back and rebuild a valid signed FF — no loader
hooks, no `custom_scripts/`: the mod lives **inside the fastfile** and loads
through the stock asset chain.

Pure C++17 + vendored miniz. The GSC source <-> bytecode half is delegated to
the vendored [gsc-tool](https://github.com/xensik/gsc-tool) (GPL-3.0) binary.

```
ff  ->  unpack  ->  scan/extract  ->  (gsc-tool decomp)  ->  *.gsc  ->  edit
                                                                                |
ff  <-  rebuild  <-  zone patch  <-  (gsc-tool comp)  <-  modified .gsc  -------
```

## Verified against stock

- `verify` / `repack` are **byte-exact** on stock `common_mp.ff`, `mp_dome.ff`,
  `patch_mp.ff`, `ui_mp.ff`, `localized_ui_mp.ff` (TeknoMW3 1.24).
- Round-trip on the `common_mp.ff` script tree: **279/280 assets recompile
  clean** through `decomp -> comp` (258 size-identical, 17 within a few bytes,
  1 decompiler artifact).
- Live proof: a mod compiled by this pipeline (AC130 on every spawn, patched
  into `maps/mp/gametypes/war`) runs on a TeknoMW3 dedicated server.

## Format summary (IWff0100 + IWffs100)

```
0x0000 "IWff0100" + u32 + 9-byte preamble (kept verbatim)
0x0015 0x2000-byte s100 block: 324-byte blob + SHA-256(auth chunk) table + filler
0x2015 chunk stream, groups of 257 x 0x2000:
       chunk 0      = AUTH: 256 x SHA-256(data chunk), tail padding verbatim
       chunks 1-256 = ONE zlib stream split by 0x2000 (static pad template tail)
```

Zone-side script assets live as
`[csize][usize][codelen][-1][-1][name\0][zlib stack][bytecode]` (canonical
name) or `[slid][csize][usize][codelen][-1][-1][zlib stack][bytecode]` (SL
slot). Numeric slot names are the engine SL ids (e.g. `maps/mp/killstreaks/
_killstreaks` = `"401"`).

Empirical facts this tool relies on:

- the data stream is plain zlib level 9; data chunks of an unmodified zone are
  copied verbatim -> byte-exact repack;
- AUTH entries are `SHA-256(data chunk)`, the s100 table is `SHA-256(auth chunk)`;
- growing a script asset in the zone (tail shift) is tolerated by the engine —
  mods are not size-bound to the stock asset (proven live).

## Build

MSVC (VS 2019/2022/18, x64):

```
build.bat          -> out\gscpack.exe (+ pad_template.bin copied next to it)
```

No cmake. No dependencies beyond the vendored miniz and the vendored
gsc-tool binary.

## Usage

```
gscpack info    <ff>                          container info + hash verify
gscpack verify  <ff>                          hashes + byte-exact repack test
gscpack repack  <ff> [-o OUT]                 byte-exact repack (stock FFs)
gscpack unpack  <ff> [-o OUT.zone]            decompress zone
gscpack rebuild <src.ff> --zone Z [-o OUT] [--level 9]
                                              rebuild FF from (modified) zone
gscpack scan    <ff|zone>                     list script assets
gscpack extract <ff> -o DIR                   dump script assets (.gscbin)
gscpack patch   <src.ff> --gscbin G [--name N | --slot N] [-o OUT]
               [--level 9] [--no-shift]      inject one asset, rebuild FF
gscpack roundtrip <dumpdir> [--jobs 8] [--gsc-tool EXE]
                                              compile every dumped .gsc via
                                              gsc-tool, compare vs stock
```

### Modding workflow (worked example: AC130 gimme on spawn, war/TDM)

1. Extract + decompile the tree once (any gsc-tool decomp pass over the
   `.gscbin` files from `extract`).
2. Edit the gametype script — e.g. hook the spawn in
   `maps/mp/gametypes/war.gsc` (TDM):

   ```gsc
   // in main():
   level.onspawnplayer = ::gscpack_onspawnplayer;

   // at end of file:
   gscpack_onspawnplayer()
   {
       self thread gscpack_ac130_onspawn();
   }

   gscpack_ac130_onspawn()
   {
       self endon( "disconnect" );
       self waittill( "spawned_player" );   // after loadout -> slots are inited
       self iprintlnbold( "GSCPACK: ac130" );
       logprint( "GSCPACK_KSTREAK; ac130; " + self.name + "\n" );
       self maps\mp\killstreaks\_killstreaks::givekillstreak( "ac130" );
   }
   ```

   (see `examples/`)

3. Compile it: `gsc-tool -m comp -g iw5 -s pc -i server war.gsc`
4. Inject into the FF (finds the zone asset by canonical name or SL id):

   ```
   gscpack patch "C:\Games\Call of Duty - Modern Warfare 3\zone\english\common_mp.ff" ^
       --gscbin compiled\iw5\war.gscbin --name "maps/mp/gametypes/war" ^
       -o common_mp_mod.ff --level 6
   ```

5. Install `common_mp_mod.ff` as `common_mp.ff`, run the server.
   ~5 s per patch+rebuild cycle; iterate freely.

`--level 9` matches the stock compressor's stream the closest; lower levels
produce bigger-but-valid FFs (the engine does not care — level-1 rebuilds
load fine).

## Repository layout

```
src/main.cpp    CLI dispatch + roundtrip test harness
src/ff.*        fastfile container (parse / repack / rebuild, SHA-256)
src/zone.*      zone script-asset scan, gscbin I/O, in-place patcher
src/sha256.*    self-contained SHA-256
src/vendor/     miniz 2.2.0 (deflate/inflate), MIT-style license
tools/gsc-tool/ vendored gsc-tool.exe 1.6.2 (unmodified), GPL-3.0
examples/       mod snippets
build.bat       MSVC build (no cmake)
```

## Credits & licenses

- [gsc-tool](https://github.com/xensik/gsc-tool) by xensik — GPL-3.0
  (vendored unmodified binary in `tools/gsc-tool/`, license text included).
- [miniz](https://github.com/richgel999/miniz) — MIT-style license
  (`src/vendor/LICENSE`).
- gscpack container/zone code — MIT.

## Disclaimer

Research tool for private / TeknoMW3 server use. Not affiliated with or
endorsed by Activision. Do not use online against stock clients.

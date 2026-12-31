# gscpack

**IW5 (Call of Duty: Modern Warfare 3 / TeknoMW3) GSC fastfile recompiler.**

Decompile *every* GSC script out of a signed fastfile (`common_mp.ff` & co),
edit the sources, compile back and rebuild a valid signed FF — no loader
hooks, no `custom_scripts/`: the mod lives **inside the fastfile** and loads
through the stock asset chain.

Pure C++17 + vendored miniz. The GSC source <-> bytecode half is delegated to
the vendored [gsc-tool](https://github.com/xensik/gsc-tool) (GPL-3.0) binary.

```
ff  ->  dump   (extract + decompile + name slots)  ->  tree\maps\**\*.gsc
                                                                 |
ff  <-  build  (compile changed only + inject + rebuild + install)  <-  edit
```

### The one-command workflow

```
rem one-time: full source tree from a fastfile (extract + decompile + naming)
gscpack dump "C:\Games\...\zone\english\common_mp.ff" -o tree_mp --ref C:\path\to\iw5-scripts

rem ... edit anything under tree_mp\maps\mp\gametypes\war.gsc ...

rem every time: compile ONLY the changed scripts, rebuild + install the FF
gscpack build tree_mp
```

`dump` walks every script asset (canonical names and numeric SL slots),
decompiles all of them with gsc-tool (threaded), renames slots to canonical
paths (import-coverage + Jaccard against `--ref`), and writes a
`gscpack.manifest`. `build` hashes each `.gsc`, compiles just the ones that
changed, patches them into the zone, rebuilds the fastfile and installs it
next to the game (the pristine FF is kept once as `common_mp.ff.stock`).
A full no-change rebuild takes ~5 s; a one-file edit compiles exactly one
file.

Works for signed FFs (`IWff0100`, e.g. common_mp.ff) and unsigned
(`IWffu100`, e.g. common.ff).

### Deploying the modded FF (TeknoMW3)

TeknoMW3 validates fastfiles at load time. A modded FF must be loaded with
the integrity check disabled — pass `-no_integrity` to the launcher:

```
TeknoMW3_Client_Launcher.exe -no_integrity
TeknoMW3_Server_Launcher.exe -no_integrity -enable_rcon +set dedicated 2 ...
```

Without the flag the engine aborts the load with a disk error — that is the
stock anti-tamper, not a gscpack failure (verified A/B: same FF, flag off =
load failure, flag on = loads and runs). Roll back by copying
`<ff>.stock` over `<ff>`.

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
- growing a script asset in the zone (tail shift) is fine for the engine itself,
  but the zone's XFile header must be kept consistent: `patch`/`rebuild`
  recount `+0x00` (zone size) and `+0x28` (SCRIPT block size, index 8 of the
  9-block table). Without the recount the engine commits the stock sizes and
  copies the zone past the buffer end (AV in memcpy during fastfile load,
  reproducible with ~+2 KB growth; fixes shipped 2027-01-01).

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
gscpack dump    <ff...> -o DIR [--jobs 8] [--ref TREE]
                                              extract + decompile + name
                                              slots -> source tree + manifest
gscpack build   DIR [--ff PATH] [--jobs 8] [--level 6]
                [--no-install]                compile changed .gsc only,
                                              inject, rebuild, auto-install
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
src/pipeline.*  dump/build pipeline: extract, decompile, slot naming,
                change-detected compile, zone injection, install
src/ff.*        fastfile container (parse / repack / rebuild, signed + u100)
src/zone.*      zone script-asset scan, gscbin I/O, in-place patcher
src/sha256.*    self-contained SHA-256
src/vendor/     miniz 2.2.0 (deflate/inflate), MIT-style license
tools/gsc-tool/ gsc-tool fetch stub + GPL-3.0 license (the binary itself is
                embedded into gscpack.exe as a resource at build time and
                extracted to %TEMP%\gscpack\ on first use)
examples/       mod snippets
build.bat       MSVC build (no cmake); fetches gsc-tool.exe 1.6.2 if missing
```

## Credits & licenses

- [gsc-tool](https://github.com/xensik/gsc-tool) by xensik — GPL-3.0
  (the binary is fetched at build time from the official 1.6.2 release,
  embedded unmodified into `gscpack.exe`, and extracted at runtime;
  license text ships in `tools/gsc-tool/LICENSE`).
- [miniz](https://github.com/richgel999/miniz) — MIT-style license
  (`src/vendor/LICENSE`).
- gscpack container/zone code — MIT.

## Disclaimer

Research tool for private / TeknoMW3 server use. Not affiliated with or
endorsed by Activision. Do not use online against stock clients.

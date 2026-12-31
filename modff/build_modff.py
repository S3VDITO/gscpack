#!/usr/bin/env python3
"""build_modff.py - assemble zone/english/mod.ff from modff/src (release pipeline).

Steps (matches the live-verified 2027-01-01 build):
  1. merge the include tree: gscpack tree_mp decompile + modff/src + stubs
  2. compile every .gsc with gsc-tool (iw5/pc) -> .gscbin
  3. link zone "mod" with OAT Linker (oat/myproj.zone lists the assets)
  4. inflate the linked zone, fix the XFileHeader TEMP block (OAT writes 24,
     the engine needs the walker high-water 40 = 24 + 16 for the XAssetList)
  5. wrap into a signed container: stock ui_mp.ff preamble with the name
     patched to "mod", hashes recomputed by gscpack rebuild (RSA is skipped
     by the Tekno server's -no_integrity)
  6. deploy to the game's zone/english/mod.ff

usage: python -I build_modff.py [--deploy] [--gametype infect|infectmod]
Requires: gscpack.exe built (../out), OAT Linker/Unlinker (OAT env or PATH),
gsc-tool in %TEMP%/gscpack (as installed by gscpack build.bat),
the gscpack tree_mp dump next to this repo.
"""
import glob, os, shutil, struct, subprocess, sys

BS = chr(92)
HERE = os.path.dirname(os.path.abspath(__file__))
REPO = os.path.dirname(HERE)
OAT = os.environ.get("OAT", "C:/Users/evgen/Desktop/_oat")
GAME = os.environ.get("TEKNO_GAME_DIR", "C:/Games/MW3_Server")
GT = os.path.join(os.environ.get("TEMP", ""), "gscpack", "gsc-tool.exe")

ASSETS = [
    "maps/mp/gametypes/war",
    "maps/mp/bots/_bot",
    "maps/mp/bots/_bot_internal",
    "maps/mp/bots/_bot_script",
    "maps/mp/bots/_bot_utility",
    "maps/mp/bots/_bw_stock_local",
    "maps/mp/bots/_tekno_spawnhelper",
    "maps/mp/bots/waypoints/_custom_map",
    "maps/mp/bots_adapter_tekno",
    "maps/mp/bots_wp_cur",
    "maps/mp/gametypes/infect",
    "maps/mp/gametypes/infectmod",
] + ["maps/mp/%s/%s" % (d.rsplit("/", 1)[-1], os.path.basename(f)[:-4])
     for d in sorted(glob.glob(HERE + "/src/maps/mp/mp_*")) if os.path.isdir(d)
     for f in glob.glob(d + "/wps_*.gsc")]

WORK = HERE + "/work"


def run(cmd, cwd=None):
    r = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
    out = r.stdout + r.stderr
    if r.returncode != 0:
        print("FAIL:", " ".join(cmd), "\n", out[-800:])
        sys.exit(1)
    return out


def main():
    tree = WORK + "/bwtree"
    shutil.rmtree(tree, ignore_errors=True)
    shutil.copytree(REPO + "/tree_mp", tree)
    # include stub: the only qualified common_scripts/utility reference is exploder()
    shutil.copytree(HERE + "/stubs", tree, dirs_exist_ok=True)
    # release sources over the dump (war is assembled: stock + bridge + _me2)
    shutil.copytree(HERE + "/src", tree, dirs_exist_ok=True)
    war = open(HERE + "/src/maps/mp/gametypes/war_stock.gsc", encoding="utf-8").read()
    me2 = open(HERE + "/src/maps/mp/gametypes/_me2.gsc", encoding="utf-8").read()
    me2_body = me2[me2.index("\nme2_init()") + 1:].rstrip() + "\n"
    anchor = "    maps" + BS + "mp" + BS + "gametypes" + BS + "_callbacksetup::setupcallbacks();"
    assert war.count(anchor) == 1
    bridge = (anchor + "\n"
        "    maps" + BS + "mp" + BS + "bots_adapter_tekno::init();\n"
        "    maps" + BS + "mp" + BS + "bots" + BS + "_bot::init();\n"
        '    logprint( "FFTEST; botwar war main; map=" + getdvar( "mapname" ) + "' + BS + 'n" );\n'
        "    thread me2_boot();")
    txt = war.replace(anchor, bridge, 1).replace(
        "    level.onstartgametype = ::onstartgametype;",
        "    level.onstartgametype = ::onstartgametype;\n    level.onspawnplayer = ::gscpack_onspawnplayer;", 1)
    txt = txt.rstrip() + "\n\n" + me2_body + (
        "\nme2_boot()\n{\n\tme2_init();\n"
        '\tlogprint( "FFTEST; me2 ents=" + level.me2_ents + " collision=" + ( isdefined( level.me2_collision ) ? "yes" : "no" ) + "' + BS + 'n" );\n}\n'
        "\ngscpack_onspawnplayer()\n{\n    self thread gscpack_ac130_onspawn();\n}\n"
        "\ngscpack_ac130_onspawn()\n{\n    self endon( \"disconnect\" );\n"
        '    self waittill( "spawned_player" );\n    self iprintlnbold( "GSCPACK: ac130" );\n'
        '    logprint( "GSCPACK_KSTREAK; ac130; " + self.name );\n'
        "    self maps" + BS + "mp" + BS + "killstreaks" + BS + "_killstreaks::givekillstreak( \"ac130\" );\n}\n")
    open(tree + "/maps/mp/gametypes/war.gsc", "w", encoding="utf-8", newline="\n").write(txt)

    # 2. compile
    os.makedirs(WORK + "/bin", exist_ok=True)
    for name in ASSETS + ["maps/mp/gametypes/infectmod"]:
        rel = name + ".gsc"
        if not os.path.exists(tree + "/" + rel):
            print("skip (no source):", rel)
            continue
        run([GT, "-m", "comp", "-g", "iw5", "-s", "pc", "-i", "server", rel], cwd=tree)
        stem = name.rsplit("/", 1)[1]
        shutil.copyfile(tree + "/compiled/iw5/" + stem + ".gscbin", WORK + "/bin/" + stem + ".gscbin")
    print("compiled", len(ASSETS), "assets")

    # 3. link
    lines = [">game,IW5", ">name,mod"] + ["scriptfile," + a for a in ASSETS]
    zone_def = HERE + "/oat/myproj.zone"
    open(zone_def, "w", encoding="utf-8", newline="\n").write("\n".join(lines) + "\n")
    run([OAT + "/Linker.exe", "--output-folder", OAT + "/out_ff/?project?", "myproj"], cwd=HERE)

    # 4. inflate + TEMP block fix
    run([REPO + "/out/gscpack.exe", "unpack", OAT + "/out_ff/myproj/mod.ff", "-o", WORK + "/mod.zone"])
    z = bytearray(open(WORK + "/mod.zone", "rb").read())
    blocks = list(struct.unpack_from("<9I", z, 8))
    blocks[0] = max(blocks[0], 40)
    struct.pack_into("<9I", z, 8, *blocks)
    open(WORK + "/mod_fixed.zone", "wb").write(z)

    # 5. signed container
    container = WORK + "/ui_modname.ff"
    d = bytearray(open(GAME + "/zone/english/ui_mp.ff.stock" if os.path.exists(GAME + "/zone/english/ui_mp.ff.stock")
                       else GAME + "/zone/english/ui_mp.ff", "rb").read())
    i = d.find(b"ui_mp\x00", 21, 0x2015)
    d[i:i + 6] = b"mod\x00\x00\x00"
    open(container, "wb").write(d)
    run([REPO + "/out/gscpack.exe", "rebuild", container, "--zone", WORK + "/mod_fixed.zone",
         "-o", WORK + "/mod.ff", "--level", "9"])
    print("mod.ff:", os.path.getsize(WORK + "/mod.ff"), "bytes")

    if "--deploy" in sys.argv:
        shutil.copyfile(WORK + "/mod.ff", GAME + "/zone/english/mod.ff")
        print("deployed to", GAME + "/zone/english/mod.ff")


main()

// gscpack example mod: AC130 into the gimme slot on every spawn (war = TDM).
// Apply to maps/mp/gametypes/war.gsc of your decompiled common_mp tree:
//   1) add the level.onspawnplayer assignment line into main()
//      (after level.getspawnpoint / level.onnormaldeath block);
//   2) append the two functions below to the end of the file;
//   3) compile: gsc-tool -m comp -g iw5 -s pc -i server war.gsc
//   4) inject:  gscpack patch common_mp.ff --gscbin compiled/iw5/war.gscbin \
//                 --name "maps/mp/gametypes/war" -o common_mp_mod.ff --level 6
//   5) install common_mp_mod.ff as zone/english/common_mp.ff and start the server.
//
// ---- (1) add inside main(), right after: level.onnormaldeath = ::onnormaldeath;
//
//     level.onspawnplayer = ::gscpack_onspawnplayer;

// ---- (2) append at end of file: -------------------------------------------
gscpack_onspawnplayer()
{
	self thread gscpack_ac130_onspawn();
}

gscpack_ac130_onspawn()
{
	self endon( "disconnect" );
	self waittill( "spawned_player" ); // fires after giveloadout: streak slots are ready
	self iprintlnbold( "GSCPACK: ac130" );
	logprint( "GSCPACK_KSTREAK; ac130; " + self.name + "\n" );
	self maps\mp\killstreaks\_killstreaks::givekillstreak( "ac130" ); // gimme slot, available immediately
}
// ---------------------------------------------------------------------------

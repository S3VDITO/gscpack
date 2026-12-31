// war.gsc (release): stock war + bots adapter init + _bot::init + ME2 (mapedit) + AC130 on spawn.
// Assembled by build_modff.py from war_stock.gsc + _me2.gsc; this copy documents the bridge.
main()
{
    if ( getdvar( "mapname" ) == "mp_background" )
        return;

    maps\mp\gametypes\_globallogic::init();
    maps\mp\gametypes\_callbacksetup::setupcallbacks();
    maps\mp\bots_adapter_tekno::init();
    maps\mp\bots\_bot::init();
    maps\mp\gametypes\_globallogic::setupcallbacks();

    logprint( "FFTEST; botwar war main; map=" + getdvar( "mapname" ) );
    thread me2_boot();

    level.teambased = 1;
    level.onstartgametype = ::onstartgametype;
    level.getspawnpoint = ::getspawnpoint;
    level.onnormaldeath = ::onnormaldeath;
    level.onspawnplayer = ::gscpack_onspawnplayer;
}

me2_boot()
{
	me2_init();
	logprint( "FFTEST; me2 ents=" + level.me2_ents + " collision=" + ( isdefined( level.me2_collision ) ? "yes" : "no" ) );
}

gscpack_onspawnplayer()
{
    self thread gscpack_ac130_onspawn();
}

gscpack_ac130_onspawn()
{
    self endon( "disconnect" );
    self waittill( "spawned_player" );
    self iprintlnbold( "GSCPACK: ac130" );
    logprint( "GSCPACK_KSTREAK; ac130; " + self.name );
    self maps\mp\killstreaks\_killstreaks::givekillstreak( "ac130" );
}

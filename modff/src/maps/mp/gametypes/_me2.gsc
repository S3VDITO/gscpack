// _me2.gsc - the MapEditor port (InfectedServer MapEditor.cs -> GSC), v3 FULL 1:1.
//
// v3 reverses the v2 "clonebrush crashes" verdict: the gsc_hook.log forensics show
// 0x4DECA6 crashes came from the far-call corruption class (v1 bot-node self-link B5
// + lua bridge faults), while v1's clonebrush builds RAN clean ("MAPEDIT: airdrop
// collision resolved, fort built" x2 on dome, hardhat too) and clonebrushmodeltoscriptmodel
// is the stock _airdrop.gsc builtin (runs on every care package). So v3 restores the C#
// construction math EXACTLY:
//
//   hRamp        : ceil(dist/30) invisible tilted clone pieces, angles (roll, yaw+90, pitch)
//   hwall / wall : hRamp45 grid  cols=round(h/55) x rows=round(v/30), roll=90, linked to a
//                  script_origin at the midpoint (duvarKoy is byte-identical to hwall in C#)
//   wall2        : same grid but VISIBLE com_pallet_2 pieces (wallTwo2 parity)
//   hf (hfKoy)   : FLAT floor grid |dx|/50 x |dy|/30 at corner1.Z (corner2.Z ignored - parity)
//   hpipe        : ceil(dist/70) INVISIBLE clone pieces (hiddenPipe has no setmodel)
//   pipe         : ceil(dist/70) com_pipe_8x128_metal_rusted + clone (pipeSeysi)
//   wood         : ceil(dist/70) wood_plank1 + clone, angles (pitch, yaw, 90) (woodYap)
//   hone/one/oneGreen : single clone pieces (invisible / case / beige case)
//   bus/Container/trashCont/Pallet : per-map dynamic models via the C# get*() switches
//   tp/htp/tpp/htpPl : FULL parity - fx flares, prop models, objective icons cardicon_cod4,
//                  ALL players teleported (bots too, like C#), jug cooldown list
//   Zip / c_inf  : objective icons iw5_cardicon_fly / cardicon_biohazard, ids 31-objid--
//   turret       : turretGun parity
//
// Everything spawns against the care-package collision brush (getentarray("care_package")
// -> .target), the C# _airdropCollision.
//
// NOT portable from the C# (documented, not silently dropped):
//  - the interactive chat editor (OnSay3: !mapedit login, build commands, save-to-txt):
//    TeknoGSC has no chat hook - chat is C++-side, InfinityScript hooked it in C#, the
//    GSC loader has no equivalent. Needs a proxy-side hook first.
//  - ayarDosya (admins.txt / password file IO): no file IO in GSC; data is embedded.
//
// Bots: waypoints generated along every WALKABLE collision line (ramps, floors, pipe/
// wood chains, crates; NOT vertical walls - their top edge is a thin brush edge) and
// linked to the nearest stock waypoint. Ladders get climb nodes. This part is a server
// add-on beyond the C# (iw5 bot warfare lives here) and keeps the v2 shape.
//
// Disable everything with: setdvar mapedit_disable 1

// ---------------------------------------------------------------- init

me2_init()
{
	if ( getdvarint( "mapedit_disable" ) > 0 )
		return;

	precacheshader( "cardicon_cod4" );
	precacheshader( "cardicon_biohazard" );
	precacheshader( "iw5_cardicon_fly" );

	// tp-family props + chain builders (fixed models outside the per-entry pass)
	precachemodel( "weapon_light_stick_tactical_bombsquad" );
	precachemodel( "mil_emergency_flare_mp" );
	precachemodel( "weapon_scavenger_grenadebag" );
	precachemodel( "weapon_minigun" );
	precachemodel( "com_pallet_2" );
	precachemodel( "com_pipe_8x128_metal_rusted" );
	precachemodel( "wood_plank1" );

	// C# constructor parity: care package -> its target ent = the collision brush
	level.me2_collision = me2_find_collision();
	level.me2_objid = 0;          // C# curObjID; objective id = 31 - curObjID++
	level.me2_jug = [];           // C# PlayerJugCount

	if ( isdefined( level.me2_collision ) )
		setarchive( "printconsole", "ME2: airdrop collision resolved" );
	else
		setarchive( "printconsole", "ME2: NO airdrop collision - clone pieces skipped, props still spawn" );

	// C# OnNotify("game_over") parity
	level thread me2_game_over_watcher();
	// C# PlayerConnected parity
	level thread me2_connect_watcher();

	mapname = getdvar( "mapname" );
	data = me2_data_for_map( mapname );

	if ( !isdefined( data ) )
	{
		setarchive( "printconsole", "ME2: no me2 data for " + mapname );
		return;
	}

	// precache pass over the actual data (covers per-map dynamic models too)
	foreach ( e in data )
	{
		m = me2_model_for_entry( e, mapname );

		if ( isdefined( m ) && m != "" )
			precachemodel( m );
	}

	level.me2_walks = [];
	level.me2_ents = 0;

	foreach ( e in data )
		me2_spawn_entry( e, mapname );

	setarchive( "printconsole", "ME2: " + mapname + " built " + level.me2_ents + " pieces (1:1)" );

	// server add-on: bot waypoints over the walkable lines (stage: always, like builds)
	if ( isdefined( level.waypoints ) && level.waypoints.size > 0 )
		me2_bot_build();
}

me2_game_over_watcher()
{
	level endon( "game_ended" );

	// per-round: clear the jug tp-block list (C# OnNotify("game_over") parity)
	for ( ;; )
	{
		level waittill( "game_over" );
		level.me2_jug = [];
	}
}

me2_connect_watcher()
{
	for ( ;; )
	{
		level waittill( "connected", player );
		player.adminloggedin = "0";   // C# SetField("AdminLogedIn","0") parity
	}
}

me2_find_collision()
{
	ents = getentarray( "care_package", "targetname" );

	if ( !isdefined( ents ) || ents.size <= 0 )
		ents = getentarray( "airdrop_crate", "targetname" );

	if ( !isdefined( ents ) || ents.size <= 0 )
		return undefined;

	return getent( ents[ 0 ].target, "targetname" );
}

// ---------------------------------------------------------------- core pieces

// hdıvar0 / hrampa0 / dıvarSeyi / hiddenPipe / hone parity:
// script_model + angles + clonebrush, NO setmodel -> invisible collision piece
me2_clone( origin, angles )
{
	if ( !isdefined( level.me2_collision ) )
		return undefined;

	ent = spawn( "script_model", origin );
	ent.angles = angles;
	ent clonebrushmodeltoscriptmodel( level.me2_collision );
	return ent;
}

// oneCrate / oneGreen / pipeSeysi / woodSeysi / wallTwo2 parity: setmodel + clonebrush
me2_clone_model( origin, angles, model )
{
	ent = spawn( "script_model", origin );
	ent setmodel( model );
	ent.angles = angles;

	if ( isdefined( level.me2_collision ) )
		ent clonebrushmodeltoscriptmodel( level.me2_collision );

	return ent;
}

// plain decorative prop (C# single-body functions parity): setmodel + angles, NO clone
me2_model( origin, angles, model )
{
	if ( !isdefined( model ) || model == "" )
		return undefined;

	ent = spawn( "script_model", origin );
	ent setmodel( model );
	ent.angles = angles;
	return ent;
}

// ---------------------------------------------------------------- builders (exact C# math)

// hRamp(top, bottom): ceil(dist/30) invisible pieces bottom->top,
// angles = (roll, yaw+90, pitch) of vectortoangles(top - bottom) - C# quirk preserved
me2_hramp( top, bottom )
{
	dist = distance( top, bottom );
	num = int( ceil( dist / 30.0 ) );

	if ( num < 1 )
		num = 1;

	step = ( ( top[0] - bottom[0] ) / num, ( top[1] - bottom[1] ) / num, ( top[2] - bottom[2] ) / num );
	ang = vectortoangles( top - bottom );
	angles = ( ang[2], ang[1] + 90, ang[0] );

	for ( i = 0; i <= num; i++ )
		me2_clone( bottom + ( step[0] * i, step[1] * i, step[2] * i ), angles );

	me2_walks_add( bottom, top );
}

// hwall(start,end) AND duvarKoy(start,end): byte-identical in C#. Grid
// cols=round(h2d/55) x rows=round(dz/30), roll 90, linked to script_origin at midpoint.
me2_wall( start, end )
{
	hd = distance2d( start, end );
	vd = me2_abs( start[2] - end[2] );
	num3 = me2_round( hd / 55.0 );
	num4 = me2_round( vd / 30.0 );

	if ( num3 < 1 )
		num3 = 1;

	if ( num4 < 1 )
		num4 = 1;

	stepx = ( end[0] - start[0] ) / num3;
	stepy = ( end[1] - start[1] ) / num3;
	stepz = ( end[2] - start[2] ) / num4;
	n5 = stepx / 4;
	n6 = stepy / 4;
	ang = vectortoangles( end - start );
	angles = ( 0, ang[1], 90 );
	center = spawn( "script_origin", ( ( start[0] + end[0] ) / 2, ( start[1] + end[1] ) / 2, ( start[2] + end[2] ) / 2 ) );

	for ( i = 0; i < num4; i++ )
	{
		me2_piece_link( me2_clone( start + ( n5, n6, 10 ) + ( 0, 0, stepz * i ), angles ), center );

		for ( j = 0; j < num3; j++ )
			me2_piece_link( me2_clone( start + ( stepx * j, stepy * j, 10 ) + ( 0, 0, stepz * i ), angles ), center );

		me2_piece_link( me2_clone( ( end[0], end[1], start[2] ) + ( n5 * -1, n6 * -1, 10 ) + ( 0, 0, stepz * i ), angles ), center );
	}
}

// C# enablelinkto+linkto parity: every wall/floor piece hangs off the script_origin center
me2_piece_link( piece, center )
{
	if ( !isdefined( piece ) )
		return;

	piece enablelinkto();
	piece linkto( center );
}

// wallTwo(start,end): same grid, VISIBLE com_pallet_2 pieces (wallTwo2 parity)
me2_walltwo( start, end )
{
	hd = distance2d( start, end );
	vd = me2_abs( start[2] - end[2] );
	num3 = me2_round( hd / 55.0 );
	num4 = me2_round( vd / 30.0 );

	if ( num3 < 1 )
		num3 = 1;

	if ( num4 < 1 )
		num4 = 1;

	stepx = ( end[0] - start[0] ) / num3;
	stepy = ( end[1] - start[1] ) / num3;
	stepz = ( end[2] - start[2] ) / num4;
	n5 = stepx / 4;
	n6 = stepy / 4;
	ang = vectortoangles( end - start );
	angles = ( 0, ang[1], 90 );
	center = spawn( "script_origin", ( ( start[0] + end[0] ) / 2, ( start[1] + end[1] ) / 2, ( start[2] + end[2] ) / 2 ) );

	for ( i = 0; i < num4; i++ )
	{
		me2_piece_link( me2_clone_model( start + ( n5, n6, 10 ) + ( 0, 0, stepz * i ), angles, "com_pallet_2" ), center );

		for ( j = 0; j < num3; j++ )
			me2_piece_link( me2_clone_model( start + ( stepx * j, stepy * j, 10 ) + ( 0, 0, stepz * i ), angles, "com_pallet_2" ), center );

		me2_piece_link( me2_clone_model( ( end[0], end[1], start[2] ) + ( n5 * -1, n6 * -1, 10 ) + ( 0, 0, stepz * i ), angles, "com_pallet_2" ), center );
	}
}

// hfKoy(corner1, corner2): FLAT floor grid |dx|/50 x |dy|/30 at corner1.Z.
// C# ignores corner2.Z entirely - the floor is always level. Pieces angles (0,0,0).
me2_hf( c1, c2 )
{
	w = me2_abs( c1[0] - c2[0] );
	l = me2_abs( c1[1] - c2[1] );
	num3 = me2_round( w / 50.0 );
	num4 = me2_round( l / 30.0 );

	if ( num3 < 1 )
		num3 = 1;

	if ( num4 < 1 )
		num4 = 1;

	stepx = ( c2[0] - c1[0] ) / num3;
	stepy = ( c2[1] - c1[1] ) / num4;
	center = spawn( "script_origin", ( ( c1[0] + c2[0] ) / 2, ( c1[1] + c2[1] ) / 2, c1[2] ) );

	for ( i = 0; i < num3; i++ )
	{
		for ( j = 0; j < num4; j++ )
			me2_piece_link( me2_clone( c1 + ( stepx * i, stepy * j, 0 ), ( 0, 0, 0 ) ), center );
	}

	me2_walks_add( c1, c2 );
}

me2_round( v )
{
	return int( v + 0.5 );   // no round builtin in MW3 (ScriptNames table)
}

me2_abs( v )
{
	if ( v < 0 )
		return v * -1;

	return v;
}

// generic 70-unit chain (hpipe / PipeYap / woodYap share this skeleton):
// num = ceil(dist/70), step = (a-b)/num, pieces at b + step*i, angles from vectortoangles(a-b)
me2_chain70( a, b, model, roll90 )
{
	dist = distance( a, b );
	num = int( ceil( dist / 70.0 ) );

	if ( num < 1 )
		num = 1;

	step = ( ( a[0] - b[0] ) / num, ( a[1] - b[1] ) / num, ( a[2] - b[2] ) / num );
	ang = vectortoangles( a - b );

	if ( roll90 )
		angles = ( ang[0], ang[1], 90 );   // woodYap: (pitch, yaw, 90)
	else
		angles = ( ang[0], ang[1], ang[2] );   // hpipe/PipeYap: (pitch, yaw, roll)

	for ( i = 0; i <= num; i++ )
	{
		org = b + ( step[0] * i, step[1] * i, step[2] * i );

		if ( model == "" )
			me2_clone( org, angles );          // hiddenPipe: invisible
		else
			me2_clone_model( org, angles, model );
	}

	me2_walks_add( a, b );
}

// ---------------------------------------------------------------- teleports (full C# parity)

// kind: 0=tp 1=htp 2=tpp 3=htpPl
me2_tp( enter, exit, kind )
{
	// C# consumes curObjID only in tp and tpp (htp/htpPl don't)
	if ( kind == 0 || kind == 2 )
	{
		objid = me2_next_objid();

		if ( kind == 0 )
		{
			// tp: red flare fx at enter, green at exit, light stick + flare props,
			// objective cardicon_cod4 at enter
			me2_fx( enter, "misc/flare_ambient" );
			me2_fx( exit, "misc/flare_ambient_green" );
			me2_model( enter, ( 0, 0, 0 ), "weapon_light_stick_tactical_bombsquad" );
			me2_model( exit, ( 0, 0, 0 ), "mil_emergency_flare_mp" );
			me2_objective( objid, enter, "cardicon_cod4" );
		}

		if ( kind == 2 )
		{
			// tpp: objective cardicon_cod4 + the map's allies flag at enter
			me2_objective( objid, enter, "cardicon_cod4" );
			me2_model( enter, ( 0, 0, 0 ), me2_flag_model() );
		}
	}

	if ( kind == 1 )
		me2_model( enter, ( 0, 0, 0 ), "weapon_scavenger_grenadebag" );

	// htpPl: nothing visible

	level thread me2_tp_watch( enter, exit );
}

me2_tp_watch( enter, exit )
{
	level endon( "game_ended" );

	for ( ;; )
	{
		wait 0.1;

		// C# OnInterval(100) parity: ALL players (bots included), 3D distance <= 50,
		// jug list blocks, jug add after 2s
		players = level.players;

		foreach ( p in players )
		{
			if ( distance( p.origin, enter ) > 50 )
				continue;

			if ( me2_jug_contains( p ) )
				continue;

			// AimTarget_GetTagPos("j_head") fatal guard: infect respawns victims on the
			// death spot and the model can be mid-swap while isalive() is already true
			// (see _bot_internal.gsc knifing guard / _bw_infect fauxdead window). Moving
			// such an entity = engine tag sampling on a modelless body = server fatal.
			if ( !isalive( p ) || isdefined( p.fauxdead ) )
				continue;

			p setorigin( exit );
			p thread me2_jug_delayed_add();
		}
	}
}

me2_jug_delayed_add()
{
	self endon( "disconnect" );
	wait 2;

	if ( isdefined( self.juggernaut ) && isalive( self ) )
	{
		// C# PlayerJugCount.Add(player) parity (list checked by reference identity)
		found = 0;

		foreach ( j in level.me2_jug )
		{
			if ( j == self )
				found = 1;
		}

		if ( !found )
			level.me2_jug[ level.me2_jug.size ] = self;
	}
}

me2_jug_contains( p )
{
	foreach ( j in level.me2_jug )
	{
		if ( j == p )
			return 1;
	}

	return 0;
}

// ---------------------------------------------------------------- objectives / fx / turret

// objective id counter: C# `31 - curObjID++` (the Tekno compiler rejects ++ in expressions)
me2_next_objid()
{
	level.me2_objid = level.me2_objid + 1;
	return 31 - level.me2_objid;
}

// C# Call(431/435/434, 31-curObjID++, ...) parity: state active + position + icon.
// objective_add first so the id exists (engine preallocates; add is idempotent here).
me2_objective( id, origin, icon )
{
	objective_add( id, "invisible", origin );
	objective_state( id, "active" );
	objective_position( id, origin );
	objective_icon( id, icon );
}

// Zip / c_inf parity (infCardiconU / Zip)
me2_zip( origin )
{
	me2_objective( me2_next_objid(), origin, "iw5_cardicon_fly" );
}

me2_cinf( origin )
{
	me2_objective( me2_next_objid(), origin, "cardicon_biohazard" );
}

me2_fx( origin, path )
{
	fx = loadfx( path );
	e = spawnFx( fx, origin );

	// C# called triggerfx x5 per fx - quirk preserved
	triggerfx( e );
	triggerfx( e );
	triggerfx( e );
	triggerfx( e );
	triggerfx( e );
}

// turretGun parity (+ operable calls so the GSC turret is actually usable)
me2_turret( origin, angles )
{
	t = spawnTurret( "misc_turret", origin, "sentry_minigun_mp" );
	t setmodel( "weapon_minigun" );
	t.angles = angles;
	t makeTurretOperable();
	t makeUsable();
	t setCursorHint( "HINT_NOICON" );
	t thread me2_turret_hint();
}

me2_turret_hint()
{
	wait 0.3;   // C# AfterDelay(300) parity
	self setHintString( "Press ^3[{+activate}] ^7to use Turret." );
}

// ---------------------------------------------------------------- per-map dynamic models

me2_flag_model()
{
	m = getdvar( "mapname" );

	// getAlliesFlagModel parity
	if ( m == "mp_alpha" || m == "mp_dome" || m == "mp_interchange" || m == "mp_cement" || m == "mp_hillside_ss" || m == "mp_morningwood" || m == "mp_overwatch" || m == "mp_park" || m == "mp_qadeem" || m == "mp_restrepo_ss" || m == "mp_terminal_cls" || m == "mp_roughneck" || m == "mp_boardwalk" || m == "mp_moab" )
		return "prop_flag_delta";
	if ( m == "mp_bootleg" || m == "mp_bravo" || m == "mp_mogadishu" || m == "mp_village" || m == "mp_shipbreaker" )
		return "prop_flag_pmc";
	if ( m == "mp_paris" )
		return "prop_flag_gign";
	if ( m == "mp_plaza2" || m == "mp_aground_ss" || m == "mp_courtyard_ss" || m == "mp_italy" || m == "mp_meteora" )
		return "prop_flag_sas";
	if ( m == "mp_underground" )
		return "prop_flag_unionjack";
	if ( m == "mp_nola" )
		return "prop_flag_american01";
	if ( m == "mp_carbon" || m == "mp_hardhat" || m == "mp_lambeth" || m == "mp_seatown" )
		return "prop_flag_seal";
	if ( m == "mp_exchange" )
		return "prop_flag_american05";
	if ( m == "mp_radar" )
		return "prop_flag_highwind_red2";

	return "";
}

me2_bus_model()
{
	m = getdvar( "mapname" );

	// getBus parity
	if ( m == "mp_exchange" || m == "mp_hardhat" )
		return "vehicle_bus";
	if ( m == "mp_interchange" )
		return "vehicle_bus_static";
	if ( m == "mp_terminal_cls" )
		return "vehicle_bus2";
	if ( m == "mp_boardwalk" )
		return "bw_vehicle_bus";
	if ( m == "mp_burn_ss" )
		return "vehicle_bus_destructible_mp";

	return "";
}

me2_pallet_model()
{
	m = getdvar( "mapname" );

	// getPallet parity
	if ( m == "mp_bootleg" || m == "mp_bravo" || m == "mp_interchange" || m == "mp_seatown" || m == "mp_underground" || m == "mp_boardwalk" || m == "mp_six_ss" )
		return "com_pallet_2";
	if ( m == "mp_paris" )
		return "com_pallet_destroyed";
	if ( m == "mp_cement" || m == "mp_moab" )
		return "ug_crate_pallet";
	if ( m == "mp_hillside_ss" )
		return "fence_glass";
	if ( m == "mp_exchange" )
		return "com_wooden_pallet";

	// com_pallet group: alpha/dome/carbon/hardhat/mogadishu/plaza2/radar/village/italy/
	// morningwood/overwatch/roughneck/nola/shipbreaker/restrepo_ss/crosswalk_ss
	return "com_pallet";
}

me2_container_model()
{
	m = getdvar( "mapname" );

	// getContainer parity
	if ( m == "mp_mogadishu" || m == "mp_carbon" )
		return "cargocontainer_20ft_red";
	if ( m == "mp_bootleg" || m == "mp_interchange" )
		return "cargocontainer_20ft_white";
	if ( m == "mp_cement" )
		return "cargocontainer_20ft_blue";

	return "";
}

me2_trash_model()
{
	m = getdvar( "mapname" );

	// getTrashCont parity (the maps that return the closed dumpster)
	if ( m == "mp_alpha" || m == "mp_dome" || m == "mp_interchange" || m == "mp_cement" || m == "mp_hillside_ss" || m == "mp_morningwood" || m == "mp_overwatch" || m == "mp_park" || m == "mp_qadeem" || m == "mp_restrepo_ss" || m == "mp_terminal_cls" || m == "mp_roughneck" || m == "mp_boardwalk" || m == "mp_moab" || m == "mp_bootleg" || m == "mp_bravo" || m == "mp_mogadishu" || m == "mp_village" || m == "mp_shipbreaker" || m == "mp_paris" || m == "mp_plaza2" || m == "mp_aground_ss" || m == "mp_courtyard_ss" || m == "mp_italy" || m == "mp_meteora" || m == "mp_underground" || m == "mp_carbon" || m == "mp_hardhat" || m == "mp_lambeth" || m == "mp_seatown" || m == "mp_exchange" || m == "mp_radar" )
		return "me_construction_dumpster_close";

	return "";
}

// ---------------------------------------------------------------- dispatch

me2_model_for_entry( e, mapname )
{
	cmd = e.cmd;

	if ( cmd == "bus" )
		return me2_bus_model();
	if ( cmd == "Container" )
		return me2_container_model();
	if ( cmd == "trashCont" )
		return me2_trash_model();
	if ( cmd == "Pallet" )
		return me2_pallet_model();
	if ( cmd == "tpp" )
		return me2_flag_model();
	if ( cmd == "one" )
		return "com_plasticcase_friendly";
	if ( cmd == "oneGreen" )
		return "com_plasticcase_beige_big";

	return me2_model_for( cmd );
}

me2_spawn_entry( e, mapname )
{
	cmd = e.cmd;

	// ---- chains (exact C# builders) ----
	if ( cmd == "hramp" )
	{
		me2_hramp( e.a, e.b );
		level.me2_ents++;
		return;
	}

	if ( cmd == "hwall" || cmd == "wall" )
	{
		me2_wall( e.a, e.b );
		level.me2_ents++;
		return;
	}

	if ( cmd == "wall2" )
	{
		me2_walltwo( e.a, e.b );
		level.me2_ents++;
		return;
	}

	if ( cmd == "hf" )
	{
		me2_hf( e.a, e.b );
		level.me2_ents++;
		return;
	}

	if ( cmd == "hpipe" )
	{
		me2_chain70( e.a, e.b, "", 0 );   // hiddenPipe: invisible
		level.me2_ents++;
		return;
	}

	if ( cmd == "pipe" )
	{
		me2_chain70( e.a, e.b, "com_pipe_8x128_metal_rusted", 0 );
		level.me2_ents++;
		return;
	}

	if ( cmd == "wood" )
	{
		me2_chain70( e.a, e.b, "wood_plank1", 1 );
		level.me2_ents++;
		return;
	}

	// ---- clone-model singles ----
	if ( cmd == "hone" )
	{
		me2_clone( e.a, e.b );   // invisible (setmodel "" parity)
		me2_walks_add( e.a, e.a );
		level.me2_ents++;
		return;
	}

	if ( cmd == "one" )
	{
		me2_clone_model( e.a, e.b, "com_plasticcase_friendly" );
		me2_walks_add( e.a, e.a );
		level.me2_ents++;
		return;
	}

	if ( cmd == "oneGreen" )
	{
		me2_clone_model( e.a, e.b, "com_plasticcase_beige_big" );
		me2_walks_add( e.a, e.a );
		level.me2_ents++;
		return;
	}

	// ---- teleports ----
	if ( cmd == "tp" )
	{
		me2_tp( e.a, e.b, 0 );
		level.me2_ents++;
		return;
	}

	if ( cmd == "htp" )
	{
		me2_tp( e.a, e.b, 1 );
		level.me2_ents++;
		return;
	}

	if ( cmd == "tpp" )
	{
		me2_tp( e.a, e.b, 2 );
		level.me2_ents++;
		return;
	}

	if ( cmd == "htpPl" )
	{
		me2_tp( e.a, e.b, 3 );
		level.me2_ents++;
		return;
	}

	// ---- turret ----
	if ( cmd == "turret" )
	{
		me2_turret( e.a, e.b );
		level.me2_ents++;
		return;
	}

	// ---- objective markers ----
	if ( cmd == "Zip" )
	{
		me2_zip( e.a );
		level.me2_ents++;
		return;
	}

	if ( cmd == "c_inf" )
	{
		me2_cinf( e.a );
		level.me2_ents++;
		return;
	}

	// ---- fx ----
	if ( cmd == "tacred" )
	{
		me2_fx( e.a, "misc/flare_ambient" );
		level.me2_ents++;
		return;
	}

	if ( cmd == "tacgreen" )
	{
		me2_fx( e.a, "misc/flare_ambient_green" );
		level.me2_ents++;
		return;
	}

	if ( cmd == "flame" )
	{
		me2_fx( e.a, "fire/firelp_med_pm" );
		level.me2_ents++;
		return;
	}

	if ( cmd == "smoke" )
	{
		me2_fx( e.a, "smoke/thin_black_smoke_s_fast" );
		level.me2_ents++;
		return;
	}

	// ---- ladders: plain model + climb nodes for the bots ----
	if ( cmd == "ladderDom" || cmd == "ladderRad" || cmd == "ladderBoard" )
	{
		me2_model( e.a, e.b, me2_model_for( cmd ) );
		me2_walks_climb( e.a, e.b );
		level.me2_ents++;
		return;
	}

	// ---- per-map dynamic models (the C# get*() switches) ----
	if ( cmd == "bus" )
	{
		me2_model( e.a, e.b, me2_bus_model() );
		level.me2_ents++;
		return;
	}

	if ( cmd == "Container" )
	{
		me2_model( e.a, e.b, me2_container_model() );
		level.me2_ents++;
		return;
	}

	if ( cmd == "trashCont" )
	{
		me2_model( e.a, e.b, me2_trash_model() );
		level.me2_ents++;
		return;
	}

	if ( cmd == "Pallet" )
	{
		me2_model( e.a, e.b, me2_pallet_model() );
		level.me2_ents++;
		return;
	}

	// ---- everything else: static prop with the exact C# model ----
	model = me2_model_for( cmd );

	if ( model == "" )
	{
		setarchive( "printconsole", "ME2: SKIPPED cmd='" + cmd + "'" );
		return;
	}

	me2_model( e.a, e.b, model );
	level.me2_ents++;
}

// static model table (validated 1:1 against the C# single-body functions)
me2_model_for( cmd )
{
	if ( cmd == "Gate_Br" )
		return "intro_props_front_gate";
	if ( cmd == "Mattress" )
		return "mil_bunker_bed_mattress";
	if ( cmd == "TrafficLight" )
		return "com_traffic_light_off2x";
	if ( cmd == "YelbusBurn" )
		return "vehicle_berlin_bus_static_open";
	if ( cmd == "bale" )
		return "haybale";
	if ( cmd == "balka" )
		return "com_pipe_8x64_single_metal_capped_dull";
	if ( cmd == "barrelWh" )
		return "com_barrel_white_rust";
	if ( cmd == "barrierLam" )
		return "com_barrier_tall1";
	if ( cmd == "barrierRest" )
		return "bc_hesco_barrier_med";
	if ( cmd == "chairQad" )
		return "dub_restaurant_chair_01";
	if ( cmd == "crate64Rad" )
		return "ch_crate64x64";
	if ( cmd == "fenceLoc" )
		return "me_iron_gate";
	if ( cmd == "fenceUnd" )
		return "fence_metal_fancy_01";
	if ( cmd == "fenceUnd1" )
		return "payback_sstorm_fence_chainlink";
	if ( cmd == "fitDome" )
		return "com_pipe_8_fit_gas";
	if ( cmd == "ladderBoard" )
		return "bw_ladder_01";
	if ( cmd == "ladderDom" )
		return "com_steel_ladder2";
	if ( cmd == "ladderRad" )
		return "com_water_tank1_ladder";
	if ( cmd == "lampPar" )
		return "paris_street_lamp_freestanding_03";
	if ( cmd == "lampPl" )
		return "berlin_lamp_post_sidewalk_01";
	if ( cmd == "lampPost" )
		return "com_wall_streetlamppost";
	if ( cmd == "metal" )
		return "intro_props_signs_25";
	if ( cmd == "metallAw" )
		return "berlin_hotel_metalawning_03";
	if ( cmd == "naves" )
		return "me_corrugated_metal4x4";
	if ( cmd == "palm" )
		return "pb_front_gate";
	if ( cmd == "palmSea" )
		return "foliage_afr_tree_asipalm_01a";
	if ( cmd == "pipeCar" )
		return "com_pipe_8x128_metal_rusted";
	if ( cmd == "pipeDome" )
		return "com_pipe_8x96_gas";
	if ( cmd == "pipeInt" )
		return "com_pipe_8x128_metal_rusted";
	if ( cmd == "pipeIntersection" )
		return "com_pipe_8x128_metal_rusted";
	if ( cmd == "propaneLam" )
		return "com_propane_tank02";
	if ( cmd == "roofVl" )
		return "afr_shanty_roof_01";
	if ( cmd == "tarpAlgr" )
		return "prague_awning02";
	if ( cmd == "tarpAlred" )
		return "prague_awning01_burgundy";
	if ( cmd == "tarpDown" )
		return "berlin_hotel_metalawning_01";
	if ( cmd == "tarpRes" )
		return "paris_awning_10";
	if ( cmd == "tire" )
		return "bc_military_tire04_big";
	if ( cmd == "trailerNo" )
		return "nol_s400_triumf_trailer_low_spec";
	if ( cmd == "trailerNoMis" )
		return "nol_s400_triumf_missile_low_spec";
	if ( cmd == "treeUnd" )
		return "ug_oak_tree";
	if ( cmd == "trees" )
		return "foliage_cod5_tree_jungle_03_animated";
	if ( cmd == "truckInt" )
		return "vehicle_firetruck";
	if ( cmd == "truckPl" )
		return "vehicle_bm21_mobile_cover_under_static";
	if ( cmd == "truckPl1" )
		return "vehicle_uk_delivery_truck_static";
	if ( cmd == "truckRad" )
		return "vehicle_bm21_mobile_bed_castle_destructible";
	if ( cmd == "truckVl" )
		return "vehicle_bm21_cover_destructible_dusty";
	if ( cmd == "wallVl" )
		return "afr_twig_fence_02c";
	if ( cmd == "wb" )
		return "afr_corrugated_metal8x8";
	if ( cmd == "wbB" )
		return "afr_corrugated_metal2x8";
	if ( cmd == "windTower" )
		return "qad_vista_windtower_02a";
	if ( cmd == "woodHard" )
		return "wood_plank1";
	if ( cmd == "wood_Br" )
		return "pb_wood_board";

	return "";
}

// ---------------------------------------------------------------- bot navigation (server add-on)

me2_walks_add( a, b )
{
	w = spawnstruct();
	w.a = a;
	w.b = b;
	w.wtype = "walk";
	level.me2_walks[ level.me2_walks.size ] = w;
}

me2_walks_climb( a, b )
{
	w = spawnstruct();
	w.a = a;
	w.b = b;
	w.wtype = "climb";
	level.me2_walks[ level.me2_walks.size ] = w;
}

me2_bot_build()
{
	level.me2_stockcount = level.waypointcount;

	for ( i = 0; i < level.me2_walks.size; i++ )
	{
		w = level.me2_walks[ i ];

		if ( w.wtype == "climb" )
			me2_bot_climb( w.a, w.b );
		else
			me2_bot_walk( w.a, w.b );
	}

	setarchive( "printconsole", "ME2: bot nodes added, graph " + level.waypointcount + " wps" );
}

me2_bot_walk( a, b )
{
	dist = distance( a, b );

	// single crate: one waypoint on top
	if ( dist < 1 )
	{
		idx = me2_add_wp( ( a[0], a[1], a[2] + 20 ), "stand", undefined );
		near = me2_nearest_stock_wp( ( a[0], a[1], a[2] ), 180 );

		if ( isdefined( near ) )
			me2_link( idx, near );

		return;
	}

	n = max( 1, int( dist / 64.0 ) );
	prev = undefined;

	for ( i = 0; i <= n; i++ )
	{
		org = ( a[0] + ( b[0] - a[0] ) * i / n, a[1] + ( b[1] - a[1] ) * i / n, a[2] + ( b[2] - a[2] ) * i / n + 20 );
		idx = me2_add_wp( org, "stand", prev );

		if ( isdefined( prev ) )
			me2_link( prev, idx );

		// the segment ends reach to the nearest stock waypoint
		if ( i == 0 || i == n )
		{
			near = me2_nearest_stock_wp( org, 180 );

			if ( isdefined( near ) )
				me2_link( idx, near );
		}

		prev = idx;
	}
}

me2_bot_climb( a, b )
{
	bot = a;
	top = b;

	if ( b[2] < a[2] )
	{
		bot = b;
		top = a;
	}

	yaw = vectortoangles( top - bot )[1];
	botidx = me2_add_wp( ( bot[0], bot[1], bot[2] + 20 ), "climb", undefined );
	topidx = me2_add_wp( ( top[0], top[1], top[2] + 30 ), "climb", botidx );
	level.waypoints[ botidx ].angles = ( 0, yaw, 0 );
	level.waypoints[ topidx ].angles = ( 0, yaw, 0 );
	me2_link( botidx, topidx );

	n1 = me2_nearest_stock_wp( ( bot[0], bot[1], bot[2] ), 180 );
	n2 = me2_nearest_stock_wp( ( top[0], top[1], top[2] ), 180 );

	if ( isdefined( n1 ) )
		me2_link( botidx, n1 );

	if ( isdefined( n2 ) )
		me2_link( topidx, n2 );
}

me2_add_wp( org, wtype, prev )
{
	idx = level.waypoints.size;
	wp = spawnstruct();
	wp.origin = org;
	wp.type = wtype;
	wp.children = [];
	wp.me2 = 1;

	if ( isdefined( prev ) )
		wp.children[ 0 ] = prev;

	level.waypoints[ idx ] = wp;
	level.waypointcount = level.waypoints.size;
	return idx;
}

me2_link( a, b )
{
	level.waypoints[ a ].children[ level.waypoints[ a ].children.size ] = b;
	level.waypoints[ b ].children[ level.waypoints[ b ].children.size ] = a;
}

me2_nearest_stock_wp( org, maxdist )
{
	best = undefined;
	bestd = maxdist;

	for ( i = 0; i < level.me2_stockcount && i < level.waypoints.size; i++ )
	{
		wp = level.waypoints[ i ];

		if ( !isdefined( wp ) || !isdefined( wp.origin ) )
			continue;

		d = distance( org, wp.origin );

		if ( d < bestd )
		{
			bestd = d;
			best = i;
		}
	}

	return best;
}

// ===== per-map data (generated, local - no imports: the loader import table overflowed at 29+ and the first far-call jumped garbage) =====

// entry constructor (C# data rows)
me2_e( cmd, a, b )
{
	e = spawnstruct();
	e.cmd = cmd;
	e.a = a;
	e.b = b;
	return e;
}

me2_data_for_map( m )
{
	if ( m == "mp_alpha" )
		return me2_data_mp_alpha();
	if ( m == "mp_bootleg" )
		return me2_data_mp_bootleg();
	if ( m == "mp_bravo" )
		return me2_data_mp_bravo();
	if ( m == "mp_burn_ss" )
		return me2_data_mp_burn_ss();
	if ( m == "mp_carbon" )
		return me2_data_mp_carbon();
	if ( m == "mp_cement" )
		return me2_data_mp_cement();
	if ( m == "mp_courtyard_ss" )
		return me2_data_mp_courtyard_ss();
	if ( m == "mp_crosswalk_ss" )
		return me2_data_mp_crosswalk_ss();
	if ( m == "mp_dome" )
		return me2_data_mp_dome();
	if ( m == "mp_exchange" )
		return me2_data_mp_exchange();
	if ( m == "mp_hardhat" )
		return me2_data_mp_hardhat();
	if ( m == "mp_interchange" )
		return me2_data_mp_interchange();
	if ( m == "mp_italy" )
		return me2_data_mp_italy();
	if ( m == "mp_lambeth" )
		return me2_data_mp_lambeth();
	if ( m == "mp_meteora" )
		return me2_data_mp_meteora();
	if ( m == "mp_mogadishu" )
		return me2_data_mp_mogadishu();
	if ( m == "mp_nola" )
		return me2_data_mp_nola();
	if ( m == "mp_overwatch" )
		return me2_data_mp_overwatch();
	if ( m == "mp_paris" )
		return me2_data_mp_paris();
	if ( m == "mp_plaza2" )
		return me2_data_mp_plaza2();
	if ( m == "mp_qadeem" )
		return me2_data_mp_qadeem();
	if ( m == "mp_radar" )
		return me2_data_mp_radar();
	if ( m == "mp_restrepo_ss" )
		return me2_data_mp_restrepo_ss();
	if ( m == "mp_roughneck" )
		return me2_data_mp_roughneck();
	if ( m == "mp_seatown" )
		return me2_data_mp_seatown();
	if ( m == "mp_six_ss" )
		return me2_data_mp_six_ss();
	if ( m == "mp_terminal_cls" )
		return me2_data_mp_terminal_cls();
	if ( m == "mp_underground" )
		return me2_data_mp_underground();
	if ( m == "mp_village" )
		return me2_data_mp_village();

	return undefined;
}

me2_data_mp_alpha()
{
	d = [];
	d[ d.size ] = me2_e( "tarpAlred", ( 242.969,1022.13,190.375 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "tarpAlred", ( 10.9686,1022.13,190.375 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hramp", ( 341,1100.06,140.176 ), ( 341,1044.37,162.119 ) );
	d[ d.size ] = me2_e( "hramp", ( 285,1100.06,140.176 ), ( 285,1044.37,162.119 ) );
	d[ d.size ] = me2_e( "hramp", ( 229,1100.06,140.176 ), ( 229,1044.37,162.119 ) );
	d[ d.size ] = me2_e( "hramp", ( 173,1100.06,140.176 ), ( 173,1044.37,162.119 ) );
	d[ d.size ] = me2_e( "hramp", ( 117,1100.06,140.176 ), ( 117,1044.37,162.119 ) );
	d[ d.size ] = me2_e( "hramp", ( 61,1100.06,140.176 ), ( 61,1044.37,162.119 ) );
	d[ d.size ] = me2_e( "hramp", ( 5,1100.06,140.176 ), ( 5,1044.37,162.119 ) );
	d[ d.size ] = me2_e( "hramp", ( -51,1100.06,140.176 ), ( -51,1044.37,162.119 ) );
	d[ d.size ] = me2_e( "hramp", ( -95,1100.06,140.176 ), ( -95,1044.37,162.119 ) );
	d[ d.size ] = me2_e( "tarpAlgr", ( -509.125,64.3146,220.125 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "hramp", ( -700.77,545.341,122.798 ), ( -757.873,545.341,145.556 ) );
	d[ d.size ] = me2_e( "hramp", ( -700.77,605.341,122.798 ), ( -757.873,605.341,145.556 ) );
	d[ d.size ] = me2_e( "hramp", ( -700.77,675.341,122.798 ), ( -757.873,675.341,145.556 ) );
	d[ d.size ] = me2_e( "hramp", ( -700.77,735.341,122.798 ), ( -757.873,735.341,145.556 ) );
	d[ d.size ] = me2_e( "tarpAlgr", ( -770.875,641.824,170.337 ), ( 0,-90,0 ) );
	d[ d.size ] = me2_e( "hramp", ( -570.522,-28.9656,175.896 ), ( -539.024,-28.9656,188.684 ) );
	d[ d.size ] = me2_e( "hramp", ( -570.522,32.9656,175.896 ), ( -539.024,32.9656,188.684 ) );
	d[ d.size ] = me2_e( "hramp", ( -570.522,92.9656,175.896 ), ( -539.024,92.9656,188.684 ) );
	d[ d.size ] = me2_e( "hramp", ( -570.522,152.966,175.896 ), ( -539.024,152.966,188.684 ) );
	d[ d.size ] = me2_e( "lampPost", ( -715,244,0 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "hpipe", ( -715,244,0 ), ( -715,244,166 ) );
	d[ d.size ] = me2_e( "Zip", ( -111.851,-402.865,36.125 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hwall", ( -330.499,3546.68,-7.875 ), ( -330.023,3646.86,105.058 ) );
	d[ d.size ] = me2_e( "fenceLoc", ( -315.158,3592.02,-7.875 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "truckVl", ( 0.10907,4080.21,-7.875 ), ( 0,185,0 ) );
	d[ d.size ] = me2_e( "hone", ( 30.4037,3830.48,15 ), ( 90,0,0 ) );
	d[ d.size ] = me2_e( "hwall", ( -25.6716,4040.61,0.124998 ), ( 159.971,4056.14,190.753 ) );
	d[ d.size ] = me2_e( "hramp", ( 145.854,3930.33,93.4758 ), ( 207.873,3930.53,118.665 ) );
	d[ d.size ] = me2_e( "hramp", ( 145.854,3870.33,93.4758 ), ( 207.873,3870.53,118.665 ) );
	d[ d.size ] = me2_e( "hramp", ( 145.854,3810.33,93.4758 ), ( 207.873,3810.53,118.665 ) );
	d[ d.size ] = me2_e( "hramp", ( 145.854,3750.33,93.4758 ), ( 207.873,3750.53,118.665 ) );
	d[ d.size ] = me2_e( "hramp", ( 145.854,3670.33,93.4758 ), ( 207.873,3670.53,118.665 ) );
	d[ d.size ] = me2_e( "hramp", ( 145.854,3600.33,93.4758 ), ( 207.873,3600.53,118.665 ) );
	d[ d.size ] = me2_e( "hramp", ( 145.854,3540.33,93.4758 ), ( 207.873,3540.53,118.665 ) );
	d[ d.size ] = me2_e( "hramp", ( 145.854,3480.33,93.4758 ), ( 207.873,3480.53,118.665 ) );
	d[ d.size ] = me2_e( "hramp", ( 145.854,3290.33,93.4758 ), ( 207.873,3290.53,118.665 ) );
	d[ d.size ] = me2_e( "hramp", ( 145.854,3230.33,93.4758 ), ( 207.873,3230.53,118.665 ) );
	d[ d.size ] = me2_e( "hramp", ( 145.854,3170.33,93.4758 ), ( 207.873,3170.53,118.665 ) );
	d[ d.size ] = me2_e( "hramp", ( 145.854,3110.33,93.4758 ), ( 207.873,3110.53,118.665 ) );
	d[ d.size ] = me2_e( "hwall", ( 244.366,3940.16,142.127 ), ( 244.867,2692.12,207.081 ) );
	d[ d.size ] = me2_e( "tarpAlgr", ( 219.822,3000.12,141 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "hramp", ( 145.854,3040.33,93.4758 ), ( 207.873,3040.53,117.665 ) );
	d[ d.size ] = me2_e( "hramp", ( 145.854,2980.33,93.4758 ), ( 207.873,2980.53,117.665 ) );
	d[ d.size ] = me2_e( "hramp", ( 145.854,2920.33,93.4758 ), ( 207.873,2920.53,117.665 ) );
	d[ d.size ] = me2_e( "hramp", ( 145.854,2900.33,93.4758 ), ( 207.873,2900.53,117.665 ) );
	d[ d.size ] = me2_e( "tpp", ( -342.934,1058.27,36.125 ), ( -281.666,3561.9,-7.875 ) );
	d[ d.size ] = me2_e( "tpp", ( -1689.35,1632.42,60.125 ), ( 236.139,3827.18,0.124998 ) );
	d[ d.size ] = me2_e( "tpp", ( -1622.53,-354.564,60.125 ), ( 236.139,3827.18,0.124998 ) );
	d[ d.size ] = me2_e( "htp", ( -67.7721,3743.96,120.727 ), ( -2019.72,977.882,44.125 ) );
	d[ d.size ] = me2_e( "htp", ( 212.875,2590.89,108.125 ), ( 542.219,-458.822,81.625 ) );

	return d;
}

me2_data_mp_bootleg()
{
	d = [];
	d[ d.size ] = me2_e( "hramp", ( -1658.69,284.951,61.6356 ), ( -1575.32,269.376,43.2084 ) );
	d[ d.size ] = me2_e( "Pallet", ( -1575.32,271.376,43.2084 ), ( 0,79,12 ) );
	d[ d.size ] = me2_e( "Pallet", ( -1610.32,278.376,51.2084 ), ( 0,79,12 ) );
	d[ d.size ] = me2_e( "Pallet", ( -1658.69,286.951,61.6356 ), ( 0,79,12 ) );
	d[ d.size ] = me2_e( "hf", ( -202,-1471,150 ), ( -297,-1577,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( -1639.92,282.655,73.3638 ), ( 0,-6.15007,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( -203.302,-1509.63,165.929 ), ( 0,3.65295,0 ) );
	d[ d.size ] = me2_e( "hramp", ( -113.209,-1473.79,137.021 ), ( -142.31,-1473.36,143.481 ) );
	d[ d.size ] = me2_e( "Pallet", ( -113.209,-1472.79,137.021 ), ( 0,90,11 ) );
	d[ d.size ] = me2_e( "Pallet", ( -142.31,-1473.36,143.481 ), ( 0,90,11 ) );
	d[ d.size ] = me2_e( "hone", ( 84.4127,-762.125,36.125 ), ( 0,90.7483,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 84.4127,-762.125,36.125 ), ( 0,90.7483,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 84.4127,-762.125,44.125 ), ( 0,90.7483,0 ) );
	d[ d.size ] = me2_e( "hone", ( 136.379,-758.125,36.125 ), ( 0,90.7483,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 136.379,-758.125,36.125 ), ( 0,90.7483,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 136.379,-758.125,44.125 ), ( 0,90.7483,0 ) );
	d[ d.size ] = me2_e( "hone", ( -787.623,1511.88,-53.375 ), ( 0,1.61731,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( -787.623,1511.88,-53.375 ), ( 0,1.61731,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( -787.623,1511.88,-45.375 ), ( 0,1.61731,0 ) );
	d[ d.size ] = me2_e( "tire", ( -1870,229,92 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "tire", ( -1817,223,92 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( -1863,230,87 ), ( 0,170,0 ) );
	d[ d.size ] = me2_e( "hone", ( -1826,224,87 ), ( 0,170,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 722,2059,-10 ), ( 0,0,-12 ) );
	d[ d.size ] = me2_e( "hone", ( 722,2065,-18 ), ( 0,0,-12 ) );
	d[ d.size ] = me2_e( "one", ( 510.166,2490.41,-75.875 ), ( 0,-90,0 ) );
	d[ d.size ] = me2_e( "one", ( 553.166,2490.41,-75.875 ), ( 0,-90,0 ) );
	d[ d.size ] = me2_e( "one", ( 510.758,2125.44,-75.2759 ), ( 0,-90,0 ) );
	d[ d.size ] = me2_e( "one", ( 553.758,2125.44,-75.2759 ), ( 0,-90,0 ) );
	d[ d.size ] = me2_e( "hwall", ( 153,2885,-107 ), ( 1404,2885,75 ) );
	d[ d.size ] = me2_e( "hwall", ( 102,2536,65 ), ( 199,2536,142 ) );
	d[ d.size ] = me2_e( "tpp", ( 1093.44,-584.664,-61.875 ), ( 807.125,1730.95,-88.0971 ) );
	d[ d.size ] = me2_e( "tp", ( 135.274,2457.34,-95.875 ), ( 528.114,-429.649,28.125 ) );
	d[ d.size ] = me2_e( "tpp", ( -1657.67,-1153.16,52.125 ), ( 95.175,1794.1,-95.875 ) );
	d[ d.size ] = me2_e( "tpp", ( -978.431,1636.12,-29.575 ), ( 95.175,1794.1,-95.875 ) );
	d[ d.size ] = me2_e( "htp", ( 348.533,2190.23,25.5793 ), ( 528.114,-429.649,28.125 ) );
	d[ d.size ] = me2_e( "hwall", ( 781.586,2293.84,56.125 ), ( 945.661,2293.92,150.833 ) );
	d[ d.size ] = me2_e( "metal", ( -1491.87,1772.7,117.125 ), ( 0,-90,0 ) );
	d[ d.size ] = me2_e( "metal", ( -1491.87,1772.7,142.125 ), ( 0,-90,0 ) );
	d[ d.size ] = me2_e( "metal", ( -1216,2305,117 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "metal", ( -1216,2305,142 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "metal", ( -1160,2370,117 ), ( 0,-90,0 ) );
	d[ d.size ] = me2_e( "metal", ( -1160,2370,142 ), ( 0,-90,0 ) );
	d[ d.size ] = me2_e( "hwall", ( -1172,2330,110 ), ( -1172,2437,195 ) );
	d[ d.size ] = me2_e( "hwall", ( -1202,2319,110 ), ( -1257,2319,195 ) );
	d[ d.size ] = me2_e( "hwall", ( -1320,2881,-110 ), ( 122,2881,29 ) );
	d[ d.size ] = me2_e( "hone", ( -1321,2850,-59 ), ( 90,-90,180 ) );
	d[ d.size ] = me2_e( "hwall", ( -1507,1751,110 ), ( -1507,1811,195 ) );
	d[ d.size ] = me2_e( "Container", ( -593,2608,-115 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "tpp", ( 792.987,102.503,-33.4239 ), ( -613.113,2602.06,-115.937 ) );
	d[ d.size ] = me2_e( "tpp", ( -920.875,1511.87,-38.075 ), ( -613.113,2602.06,-115.937 ) );
	d[ d.size ] = me2_e( "tpp", ( -1896.95,-279.886,142.125 ), ( -1281.93,2845.24,-89.875 ) );
	d[ d.size ] = me2_e( "htp", ( -1127.38,2547.99,35.6511 ), ( 22.0819,-1933.66,65.2545 ) );
	d[ d.size ] = me2_e( "tp", ( 74.0348,2725.33,-115.875 ), ( 528.114,-429.649,28.125 ) );
	d[ d.size ] = me2_e( "tp", ( -1476.88,1765.42,102.125 ), ( 528.114,-429.649,28.125 ) );
	d[ d.size ] = me2_e( "c_inf", ( -1057.68,2173.65,46.0977 ), ( 0,158.16,0 ) );

	return d;
}

me2_data_mp_bravo()
{
	d = [];
	d[ d.size ] = me2_e( "trees", ( -535.165,-135.974,1325.13 ), ( 0,166.728,0 ) );
	d[ d.size ] = me2_e( "trees", ( -2230.11,-199.598,946.139 ), ( 0,166.728,0 ) );
	d[ d.size ] = me2_e( "trees", ( -42.6152,-119.684,1220.19 ), ( 0,178.407,0 ) );
	d[ d.size ] = me2_e( "trees", ( -517.692,-1289.11,980.404 ), ( 0,-113.643,0 ) );
	d[ d.size ] = me2_e( "palm", ( -1950,300,946 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "palm", ( -2102,450,946 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "palm", ( -2060,300,1055 ), ( -90,180,0 ) );
	d[ d.size ] = me2_e( "hwall", ( -1964,280,950 ), ( -1964,435,1055 ) );
	d[ d.size ] = me2_e( "hwall", ( -1980,436,950 ), ( -2113,436,1055 ) );
	d[ d.size ] = me2_e( "hf", ( -2073,433,1041 ), ( -1930,249,1052 ) );
	d[ d.size ] = me2_e( "htpPl", ( -1984,336,946.053 ), ( -1845.78,731.854,1085.59 ) );
	d[ d.size ] = me2_e( "htpPl", ( -2015,336,946.053 ), ( -1845.78,731.854,1085.59 ) );
	d[ d.size ] = me2_e( "htpPl", ( -1984,306,946.053 ), ( -1845.78,731.854,1085.59 ) );
	d[ d.size ] = me2_e( "htpPl", ( -1984,276,946.053 ), ( -1845.78,731.854,1085.59 ) );
	d[ d.size ] = me2_e( "htpPl", ( -1984,366,946.053 ), ( -1845.78,731.854,1085.59 ) );
	d[ d.size ] = me2_e( "htpPl", ( -2015,306,946.053 ), ( -1845.78,731.854,1085.59 ) );
	d[ d.size ] = me2_e( "htpPl", ( -2015,270,946.053 ), ( -1845.78,731.854,1085.59 ) );
	d[ d.size ] = me2_e( "htpPl", ( -2015,366,946.053 ), ( -1845.78,731.854,1085.59 ) );
	d[ d.size ] = me2_e( "wb", ( -1170.15,-422.415,1090.61 ), ( 0,90,-70 ) );
	d[ d.size ] = me2_e( "hone", ( -1145.15,-402.415,1066.61 ), ( 0,90,20 ) );
	d[ d.size ] = me2_e( "hone", ( -1145.15,-442.415,1066.61 ), ( 0,90,20 ) );
	d[ d.size ] = me2_e( "wood_Br", ( -1310.48,-247.873,1109 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "wood_Br", ( -1310.48,-227.873,1109 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "wood_Br", ( -1310.48,-207.873,1109 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "wood_Br", ( -1310.48,-187.873,1109 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "wood_Br", ( -1310.48,-167.873,1109 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "wood_Br", ( -1310.48,-147.873,1109 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "wood_Br", ( -1310.48,-127.873,1109 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Gate_Br", ( -1166.86,-225.004,930 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "Gate_Br", ( -1166.86,-225.004,1110 ), ( 0,0,180 ) );
	d[ d.size ] = me2_e( "Gate_Br", ( -1360.86,-225.004,930 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "Gate_Br", ( -1360.86,-225.004,1110 ), ( 0,0,180 ) );
	d[ d.size ] = me2_e( "Gate_Br", ( -1166.86,-160.004,930 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "Gate_Br", ( -1166.86,-160.004,1110 ), ( 0,0,180 ) );
	d[ d.size ] = me2_e( "Gate_Br", ( -1360.86,-160.004,930 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "Gate_Br", ( -1360.86,-160.004,1110 ), ( 0,0,180 ) );
	d[ d.size ] = me2_e( "Gate_Br", ( -1200.1,-128.435,930 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Gate_Br", ( -1200.1,-128.435,1110 ), ( 0,90,180 ) );
	d[ d.size ] = me2_e( "Gate_Br", ( -1265.1,-128.435,930 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Gate_Br", ( -1265.1,-128.435,1110 ), ( 0,90,180 ) );
	d[ d.size ] = me2_e( "Gate_Br", ( -1330.1,-128.435,930 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Gate_Br", ( -1330.1,-128.435,1110 ), ( 0,90,180 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1205.55,-180.192,1107 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1205.55,-140.192,1107 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "hf", ( -1194.56,-240.875,1095.97 ), ( -1388.29,-108.426,1126.33 ) );
	d[ d.size ] = me2_e( "hwall", ( -1180,-225,948 ), ( -1180,-145,1095 ) );
	d[ d.size ] = me2_e( "hwall", ( -1350,-225,948 ), ( -1350,-145,1095 ) );
	d[ d.size ] = me2_e( "hwall", ( -1195,-141,943 ), ( -1350,-141,1095 ) );
	d[ d.size ] = me2_e( "tire", ( -1345.08,-146.587,1119.1 ), ( 0,-121.937,0 ) );
	d[ d.size ] = me2_e( "tire", ( -1345.08,-146.587,1135.1 ), ( 0,-125.937,0 ) );
	d[ d.size ] = me2_e( "tire", ( -1345.08,-146.587,1151.1 ), ( 0,-121.937,0 ) );
	d[ d.size ] = me2_e( "tire", ( -1345.08,-146.587,1167.1 ), ( 0,-125.937,0 ) );
	d[ d.size ] = me2_e( "hone", ( -1343.79,-149.438,1144.22 ), ( 90,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( -1356.13,-240.875,1105.1 ), ( 90,0,0 ) );
	d[ d.size ] = me2_e( "tire", ( -1356.13,-240.875,1119.1 ), ( 0,91.1916,0 ) );

	return d;
}

me2_data_mp_burn_ss()
{
	d = [];
	d[ d.size ] = me2_e( "YelbusBurn", ( -760,-945,-8 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "bus", ( -792,895,-10 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "htp", ( -960,888,-2.40651 ), ( -641.836,890.745,111.125 ) );
	d[ d.size ] = me2_e( "hwall", ( -984,856,-2 ), ( -578,856,105 ) );
	d[ d.size ] = me2_e( "hwall", ( -1000,940,-2 ), ( -1000,859,105 ) );
	d[ d.size ] = me2_e( "hwall", ( -579,940,-2 ), ( -579,859,105 ) );
	d[ d.size ] = me2_e( "hramp", ( -583,873,96 ), ( -995,873,96 ) );
	d[ d.size ] = me2_e( "hramp", ( -583,930,96 ), ( -995,930,96 ) );
	d[ d.size ] = me2_e( "hramp", ( -900,882,108 ), ( -720,882,108 ) );
	d[ d.size ] = me2_e( "hramp", ( -900,940,108 ), ( -720,940,108 ) );
	d[ d.size ] = me2_e( "hwall", ( -567,-906,0 ), ( -975,-906,106 ) );
	d[ d.size ] = me2_e( "hwall", ( -552,-992,0 ), ( -552,-909,106 ) );
	d[ d.size ] = me2_e( "hwall", ( -974,-992,0 ), ( -974,-909,106 ) );
	d[ d.size ] = me2_e( "hramp", ( -554,-920,97 ), ( -971,-920,97 ) );
	d[ d.size ] = me2_e( "hramp", ( -554,-980,97 ), ( -971,-980,97 ) );
	d[ d.size ] = me2_e( "hramp", ( -650,-927,110 ), ( -830,-927,110 ) );
	d[ d.size ] = me2_e( "hramp", ( -650,-967,110 ), ( -830,-967,110 ) );
	d[ d.size ] = me2_e( "c_inf", ( -809.479,891.927,123.125 ), ( 0,-89.2969,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( -777.716,-948.902,125.125 ), ( 0,85.0232,0 ) );

	return d;
}

me2_data_mp_carbon()
{
	d = [];
	d[ d.size ] = me2_e( "pipe", ( -1986.67,-3499.27,3953.91 ), ( -1999.54,-3187.14,3953.91 ) );
	d[ d.size ] = me2_e( "hpipe", ( -2477.93,-3187.13,3976.07 ), ( -2592.78,-3187.12,3976.07 ) );
	d[ d.size ] = me2_e( "pipeCar", ( -2477.93,-3187.13,3976.07 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "pipeCar", ( -2562.93,-3187.13,3976.07 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "pipe", ( -2292.21,-4109.39,3950.53 ), ( -2355.16,-3827.18,3950.53 ) );
	d[ d.size ] = me2_e( "turret", ( -2854.94,-3347.45,3976.52 ), ( 0,60.2242,0 ) );
	d[ d.size ] = me2_e( "Container", ( -1581.89,-3842.84,3749 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "Container", ( -1581.89,-3842.84,3856 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "Container", ( -1682.89,-3842.84,3749 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "Container", ( -1682.89,-3842.84,3856 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hwall", ( -1717.17,-3745,3751.74 ), ( -1717.17,-3956,3960.52 ) );
	d[ d.size ] = me2_e( "hwall", ( -1566.74,-3729,3751.74 ), ( -1715.28,-3729,3960.52 ) );
	d[ d.size ] = me2_e( "hwall", ( -1566.74,-3956,3751.74 ), ( -1715.28,-3956,3960.52 ) );
	d[ d.size ] = me2_e( "hf", ( -1700.86,-3953.98,3947.82 ), ( -1504.63,-3702,3973.12 ) );
	d[ d.size ] = me2_e( "trashCont", ( -1431,-4339,3860 ), ( 180,19,0 ) );
	d[ d.size ] = me2_e( "hwall", ( -1384,-4419,3760 ), ( -1445,-4240,3862 ) );
	d[ d.size ] = me2_e( "hwall", ( -1430,-4429,3760 ), ( -1485,-4256,3862 ) );
	d[ d.size ] = me2_e( "Zip", ( -3718.98,-3995.15,3574.38 ), ( 0,0,0 ) );

	return d;
}

me2_data_mp_cement()
{
	d = [];
	d[ d.size ] = me2_e( "Container", ( -2715,467,304 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Container", ( -2715,367,304 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "hf", ( -2615,336,397 ), ( -2863,527,574 ) );
	d[ d.size ] = me2_e( "hwall", ( -2813,333,320 ), ( -2602,333,400 ) );
	d[ d.size ] = me2_e( "hwall", ( -2813,500,320 ), ( -2602,500,400 ) );
	d[ d.size ] = me2_e( "hwall", ( -2829,477,310 ), ( -2829,335,410 ) );
	d[ d.size ] = me2_e( "hwall", ( -2602,477,310 ), ( -2602,335,410 ) );

	return d;
}

me2_data_mp_courtyard_ss()
{
	d = [];
	d[ d.size ] = me2_e( "wall", ( 145.125,-1167.86,176.125 ), ( 332.966,-1163.01,250.944 ) );
	d[ d.size ] = me2_e( "wall", ( -448.779,-967.38,128.125 ), ( -248.141,-967.253,250.531 ) );

	return d;
}

me2_data_mp_crosswalk_ss()
{
	d = [];
	d[ d.size ] = me2_e( "pipeIntersection", ( -1010,-266.831,1050 ), ( 35,0,0 ) );
	d[ d.size ] = me2_e( "pipeIntersection", ( -930,-266.831,994 ), ( 35,0,0 ) );
	d[ d.size ] = me2_e( "pipeIntersection", ( -1010,-246.831,1050 ), ( 35,0,0 ) );
	d[ d.size ] = me2_e( "pipeIntersection", ( -930,-246.831,994 ), ( 35,0,0 ) );
	d[ d.size ] = me2_e( "hpipe", ( -930,-246.831,994 ), ( -1020,-246.831,1050 ) );
	d[ d.size ] = me2_e( "TrafficLight", ( -665,-478,1039 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "hone", ( -670,-465,1075 ), ( -90,0,0 ) );
	d[ d.size ] = me2_e( "TrafficLight", ( -1049,-339,1039 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( -1043,-350,1075 ), ( 90,0,0 ) );
	d[ d.size ] = me2_e( "htpPl", ( -607.875,-889.515,956.125 ), ( -1104.22,73.9967,1009.12 ) );
	d[ d.size ] = me2_e( "tp", ( -631.125,-2168.86,1180.12 ), ( -1153.3,-43.0504,1184.12 ) );

	return d;
}

me2_data_mp_dome()
{
	d = [];
	d[ d.size ] = me2_e( "hramp", ( 60,290,-309 ), ( -30,247,-309 ) );
	d[ d.size ] = me2_e( "hramp", ( -30,247,-297 ), ( -125,206,-237 ) );
	d[ d.size ] = me2_e( "pipeDome", ( 33,272,-302 ), ( 0,24,0 ) );
	d[ d.size ] = me2_e( "pipeDome", ( 24,292,-302 ), ( 0,24,0 ) );
	d[ d.size ] = me2_e( "pipeDome", ( -50,235,-275 ), ( 30,24,0 ) );
	d[ d.size ] = me2_e( "pipeDome", ( -59,255,-275 ), ( 30,24,0 ) );
	d[ d.size ] = me2_e( "pipeDome", ( -100,212,-243 ), ( 30,24,0 ) );
	d[ d.size ] = me2_e( "pipeDome", ( -109,232,-243 ), ( 30,24,0 ) );
	d[ d.size ] = me2_e( "fitDome", ( -10,253,-302 ), ( 0,204,0 ) );
	d[ d.size ] = me2_e( "fitDome", ( -20,273,-302 ), ( 0,204,0 ) );
	d[ d.size ] = me2_e( "fitDome", ( -14,251,-299 ), ( 30,24,0 ) );
	d[ d.size ] = me2_e( "fitDome", ( -22,271,-299 ), ( 30,24,0 ) );
	d[ d.size ] = me2_e( "fitDome", ( 75,291,-302 ), ( 0,24,0 ) );
	d[ d.size ] = me2_e( "fitDome", ( 67,311,-302 ), ( 0,24,0 ) );
	d[ d.size ] = me2_e( "fitDome", ( -139,195,-219 ), ( -30,204,0 ) );
	d[ d.size ] = me2_e( "fitDome", ( -147,215,-219 ), ( -30,204,0 ) );
	d[ d.size ] = me2_e( "ladderDom", ( -386,-200,-320 ), ( -90,27,0 ) );
	d[ d.size ] = me2_e( "hone", ( -250,-130,-327 ), ( 0,27,0 ) );
	d[ d.size ] = me2_e( "hone", ( -270,-140,-327 ), ( 0,27,0 ) );
	d[ d.size ] = me2_e( "hwall", ( -824,-281,-326 ), ( -733,-505,-207 ) );
	d[ d.size ] = me2_e( "tpp", ( -793,-276,-303 ), ( 740,1850,-177 ) );
	d[ d.size ] = me2_e( "Zip", ( 60.2663,-348.627,-390.375 ), ( 0,0,0 ) );

	return d;
}

me2_data_mp_exchange()
{
	d = [];
	d[ d.size ] = me2_e( "bus", ( 695.707,1660.01,86.125 ), ( 0,180.02,0 ) );
	d[ d.size ] = me2_e( "hf", ( 890.76,1625.68,190.75 ), ( 460.061,1727.2,178.416 ) );
	d[ d.size ] = me2_e( "hf", ( 760.904,1640.99,203.875 ), ( 542.194,1710.67,203.161 ) );
	d[ d.size ] = me2_e( "bus", ( 2179.77,1078.25,86.2409 ), ( 0,-90,0 ) );
	d[ d.size ] = me2_e( "hf", ( 2203.88,876.125,190.8 ), ( 2112.93,1319.15,196.558 ) );
	d[ d.size ] = me2_e( "hf", ( 2200.56,1152.1,205 ), ( 2115.94,940.953,206.377 ) );
	d[ d.size ] = me2_e( "tarpDown", ( -1146.24,-526.398,149.125 ), ( 0,180,180 ) );
	d[ d.size ] = me2_e( "hf", ( -968.249,-650.617,140.192 ), ( -1375.41,-510.126,296.908 ) );
	d[ d.size ] = me2_e( "tarpDown", ( -1146.24,-1040.4,190.125 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "hf", ( -1323.24,-915.368,175.635 ), ( -918.603,-1040.86,284.342 ) );
	d[ d.size ] = me2_e( "hwall", ( -936.125,-1050.88,180.76 ), ( -1220.62,-1050.88,280.024 ) );
	d[ d.size ] = me2_e( "c_inf", ( -1035.68,-592.568,155.317 ), ( 0,-91.6853,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( -1271.29,-602.647,155.317 ), ( 0,178.485,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( -1142.79,-969.474,190.76 ), ( 0,85.9418,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( 516.358,1316.3,206.125 ), ( 0,161,0 ) );

	return d;
}

me2_data_mp_hardhat()
{
	d = [];
	d[ d.size ] = me2_e( "hramp", ( 1039,701,398 ), ( 1039,588,398 ) );
	d[ d.size ] = me2_e( "bus", ( 480,726,359 ), ( -3,-180,0 ) );
	d[ d.size ] = me2_e( "hone", ( 274,763,410 ), ( -87,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 274,688,410 ), ( -87,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 274,724,410 ), ( -87,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 277,702,450 ), ( 0,90,-81 ) );
	d[ d.size ] = me2_e( "hone", ( 277,750,450 ), ( 0,90,-81 ) );
	d[ d.size ] = me2_e( "hone", ( 280,702,470 ), ( 0,90,-81 ) );
	d[ d.size ] = me2_e( "hone", ( 280,750,470 ), ( 0,90,-81 ) );
	d[ d.size ] = me2_e( "hramp", ( 695,750,452 ), ( 293,750,474 ) );
	d[ d.size ] = me2_e( "hramp", ( 695,700,452 ), ( 293,700,474 ) );
	d[ d.size ] = me2_e( "hwall", ( 680,765,349 ), ( 637,765,462 ) );
	d[ d.size ] = me2_e( "hwall", ( 695,680,349 ), ( 695,766,462 ) );
	d[ d.size ] = me2_e( "hwall", ( 431,765,350 ), ( 291,765,480 ) );
	d[ d.size ] = me2_e( "hramp", ( 560,740,470 ), ( 374,740,480 ) );
	d[ d.size ] = me2_e( "hramp", ( 560,720,470 ), ( 374,720,480 ) );
	d[ d.size ] = me2_e( "balka", ( 1014,696,398 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "balka", ( 1014,620,398 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "hwall", ( -1930.7,490,809 ), ( -1531.9,490,500 ) );
	d[ d.size ] = me2_e( "hramp", ( 2206.41,586.793,456.125 ), ( 2206.96,734.903,564.872 ) );
	d[ d.size ] = me2_e( "woodHard", ( 2185.86,613.042,492.893 ), ( -36.75,90,90 ) );
	d[ d.size ] = me2_e( "woodHard", ( 2200.86,613.042,492.893 ), ( -36.75,90,90 ) );
	d[ d.size ] = me2_e( "woodHard", ( 2215.86,613.042,492.893 ), ( -36.75,90,90 ) );
	d[ d.size ] = me2_e( "woodHard", ( 2230.86,613.042,492.893 ), ( -36.75,90,90 ) );
	d[ d.size ] = me2_e( "woodHard", ( 2185.86,691.042,552 ), ( -36.75,90,90 ) );
	d[ d.size ] = me2_e( "woodHard", ( 2200.86,691.042,552 ), ( -36.75,90,90 ) );
	d[ d.size ] = me2_e( "woodHard", ( 2215.86,691.042,552 ), ( -36.75,90,90 ) );
	d[ d.size ] = me2_e( "woodHard", ( 2230.86,691.042,552 ), ( -36.75,90,90 ) );
	d[ d.size ] = me2_e( "barrierLam", ( 1855.88,695.622,592.125 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "barrierLam", ( 1855.88,605.622,592.125 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "barrierLam", ( 1914.28,565.875,592.125 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "barrierLam", ( 2006.28,565.875,592.125 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "barrierLam", ( 2098.28,565.875,592.125 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "barrierLam", ( 1914.28,565.875,719.125 ), ( 0,0,180 ) );
	d[ d.size ] = me2_e( "barrierLam", ( 2006.28,565.875,719.125 ), ( 0,0,180 ) );
	d[ d.size ] = me2_e( "barrierLam", ( 2098.28,565.875,719.125 ), ( 0,0,180 ) );
	d[ d.size ] = me2_e( "barrierLam", ( 1914.28,750.875,592.125 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "barrierLam", ( 2006.28,750.875,592.125 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "barrierLam", ( 2098.28,750.875,592.125 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "barrierLam", ( 1914.28,750.875,719.125 ), ( 0,0,180 ) );
	d[ d.size ] = me2_e( "barrierLam", ( 2006.28,750.875,719.125 ), ( 0,0,180 ) );
	d[ d.size ] = me2_e( "barrierLam", ( 2098.28,750.875,719.125 ), ( 0,0,180 ) );
	d[ d.size ] = me2_e( "htpPl", ( 1780.01,815.125,592.125 ), ( 1775.86,752.875,592.125 ) );
	d[ d.size ] = me2_e( "tp", ( 2140.38,577.188,744.321 ), ( 1893.82,-1203.05,380.125 ) );
	d[ d.size ] = me2_e( "tpp", ( -238.924,960.873,419.925 ), ( 1751.44,423.163,456.125 ) );

	return d;
}

me2_data_mp_interchange()
{
	d = [];
	d[ d.size ] = me2_e( "Container", ( 1203.78,-886.17,83.9064 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "truckInt", ( 1203.78,-886.17,190.906 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 1343.62,-886.653,295 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "hwall", ( 1105.34,-851.336,81.4961 ), ( 1314.16,-851.336,202.701 ) );
	d[ d.size ] = me2_e( "hwall", ( 1105.34,-920.336,81.4961 ), ( 1314.16,-920.336,202.701 ) );
	d[ d.size ] = me2_e( "hwall", ( 1089.24,-866.349,101.18 ), ( 1089.24,-920.451,190.236 ) );
	d[ d.size ] = me2_e( "hwall", ( 1320.24,-866.349,101.18 ), ( 1320.24,-919.451,190.236 ) );
	d[ d.size ] = me2_e( "hf", ( 1327.36,-853.275,228.525 ), ( 1440.12,-950.502,213.785 ) );
	d[ d.size ] = me2_e( "hf", ( 1027.36,-853.275,228.525 ), ( 1140.12,-950.502,213.785 ) );
	d[ d.size ] = me2_e( "hwall", ( 1369.1,-848.925,230.65 ), ( 1012.57,-843.925,305.206 ) );
	d[ d.size ] = me2_e( "hwall", ( 1369.1,-925.925,230.65 ), ( 1012.57,-930.925,305.206 ) );
	d[ d.size ] = me2_e( "hf", ( 1368.08,-925.276,289 ), ( 1236.23,-820.085,332.787 ) );
	d[ d.size ] = me2_e( "hf", ( 1226.17,-925.996,282 ), ( 976.465,-820.827,322.24 ) );
	d[ d.size ] = me2_e( "bus", ( 1999.59,-817.185,392.842 ), ( 0,-169.518,0 ) );
	d[ d.size ] = me2_e( "hramp", ( 1622.36,-54.1748,92.2705 ), ( 1740.11,-286.791,247.448 ) );
	d[ d.size ] = me2_e( "pipeInt", ( 1620.45,-95.1336,121.26 ), ( -31,-62.9081,0 ) );
	d[ d.size ] = me2_e( "pipeInt", ( 1640.45,-85.1336,121.26 ), ( -31,-62.9081,0 ) );
	d[ d.size ] = me2_e( "pipeInt", ( 1660.45,-75.1336,121.26 ), ( -31,-62.9081,0 ) );
	d[ d.size ] = me2_e( "pipeInt", ( 1666.45,-185.134,182 ), ( -31,-62.9081,0 ) );
	d[ d.size ] = me2_e( "pipeInt", ( 1686.45,-175.134,182 ), ( -31,-62.9081,0 ) );
	d[ d.size ] = me2_e( "pipeInt", ( 1706.45,-165.134,182 ), ( -31,-62.9081,0 ) );
	d[ d.size ] = me2_e( "pipeInt", ( 1712.45,-275.134,243 ), ( -31,-62.9081,0 ) );
	d[ d.size ] = me2_e( "pipeInt", ( 1732.45,-265.134,243 ), ( -31,-62.9081,0 ) );
	d[ d.size ] = me2_e( "pipeInt", ( 1752.45,-255.134,243 ), ( -31,-62.9081,0 ) );
	d[ d.size ] = me2_e( "bus", ( 1054.49,-1127.97,126.05 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hwall", ( 850,-1166,128 ), ( 1260,-1166,243 ) );
	d[ d.size ] = me2_e( "hwall", ( 850,-1092,128 ), ( 1260,-1092,243 ) );
	d[ d.size ] = me2_e( "hwall", ( 835,-1108,128 ), ( 835,-1158,243 ) );
	d[ d.size ] = me2_e( "hwall", ( 1259,-1108,128 ), ( 1259,-1158,243 ) );
	d[ d.size ] = me2_e( "hramp", ( 838,-1151,231 ), ( 1258,-1151,231 ) );
	d[ d.size ] = me2_e( "hramp", ( 838,-1107,231 ), ( 1258,-1107,231 ) );
	d[ d.size ] = me2_e( "hramp", ( 979,-1144,244 ), ( 1165,-1144,244 ) );
	d[ d.size ] = me2_e( "hramp", ( 979,-1114,244 ), ( 1165,-1114,244 ) );
	d[ d.size ] = me2_e( "Zip", ( 1059.11,-884.639,106.609 ), ( 0,0,0 ) );

	return d;
}

me2_data_mp_italy()
{
	d = [];
	d[ d.size ] = me2_e( "metallAw", ( -176,270,1109 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hf", ( 21,140,1096 ), ( -408,270,1232 ) );
	d[ d.size ] = me2_e( "c_inf", ( -163.907,164.051,1111.12 ), ( 0,-92.9004,0 ) );

	return d;
}

me2_data_mp_lambeth()
{
	d = [];
	d[ d.size ] = me2_e( "naves", ( 67.1294,1910.26,51.3912 ), ( 0,90,-70 ) );
	d[ d.size ] = me2_e( "hramp", ( 61.0243,1910.26,37.18 ), ( 56.1361,1910.26,39 ) );
	d[ d.size ] = me2_e( "naves", ( 67.1294,2050.57,51.3912 ), ( 0,90,-70 ) );
	d[ d.size ] = me2_e( "hramp", ( 61.0243,2050.57,37.18 ), ( 56.1361,2050.57,39 ) );
	d[ d.size ] = me2_e( "propaneLam", ( -153,1696,-195 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hramp", ( -288,1705,-150 ), ( -13,1705,-150 ) );
	d[ d.size ] = me2_e( "hramp", ( -288,1671,-150 ), ( -13,1671,-150 ) );
	d[ d.size ] = me2_e( "hwall", ( -276,1649,-251 ), ( -13,1649,-145 ) );
	d[ d.size ] = me2_e( "hwall", ( -276,1725,-251 ), ( -13,1725,-145 ) );
	d[ d.size ] = me2_e( "hwall", ( -295,1710,-251 ), ( -295,1646,-145 ) );
	d[ d.size ] = me2_e( "hwall", ( -8,1710,-251 ), ( -8,1646,-145 ) );
	d[ d.size ] = me2_e( "hone", ( -152,1688,-147 ), ( 90,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( -267,1686,-143 ), ( 90,90,0 ) );
	d[ d.size ] = me2_e( "hpipe", ( 818,678,-85 ), ( 818,948,-85 ) );
	d[ d.size ] = me2_e( "hpipe", ( 1534,799,-85 ), ( 1534,938,-85 ) );
	d[ d.size ] = me2_e( "tire", ( -416,1558,-143 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "tire", ( -416,1558,-128 ), ( 0,5,0 ) );
	d[ d.size ] = me2_e( "tire", ( -416,1558,-112 ), ( 0,8,0 ) );
	d[ d.size ] = me2_e( "hone", ( -416,1558,-132 ), ( 90,8,0 ) );
	d[ d.size ] = me2_e( "barrierLam", ( 724,1370,-58 ), ( 0,0,90 ) );
	d[ d.size ] = me2_e( "hone", ( 710,1323,-63 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 740,1323,-63 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "barrierLam", ( 886,1370,-58 ), ( 0,0,90 ) );
	d[ d.size ] = me2_e( "hone", ( 872,1323,-63 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 902,1323,-63 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "Zip", ( -458.525,1606.62,-251.875 ), ( 0,0,0 ) );

	return d;
}

me2_data_mp_meteora()
{
	d = [];
	d[ d.size ] = me2_e( "tpp", ( 229.148,1937.34,1719.12 ), ( 284.012,1939.36,1792.12 ) );
	d[ d.size ] = me2_e( "tpp", ( 560.875,1610.7,1724.12 ), ( 2332.33,41.8532,1856.12 ) );

	return d;
}

me2_data_mp_mogadishu()
{
	d = [];
	d[ d.size ] = me2_e( "wb", ( -511.875,396.125,8.86732 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "wbB", ( -511.875,455.125,8.86732 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "wbB", ( -511.875,465.125,8.86732 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "wbB", ( -511.875,390.125,68.8673 ), ( 90,90,0 ) );
	d[ d.size ] = me2_e( "wbB", ( -511.875,428.125,68.8673 ), ( 90,90,0 ) );
	d[ d.size ] = me2_e( "Container", ( 847.38,-1100.88,-44.6343 ), ( 0,-90,0 ) );
	d[ d.size ] = me2_e( "Container", ( 1027.08,-1180.38,-44.6343 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "hwall", ( 1044.12,-1067.84,-40.03 ), ( 734.48,-1067.84,60.4192 ) );
	d[ d.size ] = me2_e( "hwall", ( 1060.32,-1218.88,-40.875 ), ( 1060.32,-1069.51,60.7102 ) );
	d[ d.size ] = me2_e( "hwall", ( 732.324,-1218.88,-40.875 ), ( 732.324,-1069.51,60.7102 ) );
	d[ d.size ] = me2_e( "hf", ( 749.049,-1070.83,47.0611 ), ( 1094.09,-1241.92,55.8661 ) );
	d[ d.size ] = me2_e( "wb", ( 788.212,1169,105.125 ), ( 0,90,90 ) );
	d[ d.size ] = me2_e( "wb", ( 788.212,1265,105.125 ), ( 0,90,90 ) );
	d[ d.size ] = me2_e( "wb", ( 692.212,1265,105.125 ), ( 0,90,90 ) );
	d[ d.size ] = me2_e( "wb", ( 692.212,1169,105.125 ), ( 0,90,90 ) );
	d[ d.size ] = me2_e( "wb", ( 260.212,1169,105.125 ), ( 0,90,90 ) );
	d[ d.size ] = me2_e( "wb", ( 260.212,1265,105.125 ), ( 0,90,90 ) );
	d[ d.size ] = me2_e( "wbB", ( 635.212,1169,105.125 ), ( 0,180,90 ) );
	d[ d.size ] = me2_e( "wbB", ( 635.212,1265,105.125 ), ( 0,180,90 ) );
	d[ d.size ] = me2_e( "wbB", ( 320.212,1169,105.125 ), ( 0,180,90 ) );
	d[ d.size ] = me2_e( "wbB", ( 320.212,1265,105.125 ), ( 0,180,90 ) );
	d[ d.size ] = me2_e( "hf", ( 304.902,1140.2,91.125 ), ( 190.784,1325.21,280.153 ) );
	d[ d.size ] = me2_e( "hf", ( 808.902,1140.2,91.125 ), ( 598.784,1325.21,280.153 ) );
	d[ d.size ] = me2_e( "hwall", ( -511.875,356.125,-31.8673 ), ( -511.875,467.872,77.461 ) );
	d[ d.size ] = me2_e( "wood", ( -89.2386,293.616,7.57592 ), ( -171.3,155.383,-40.0165 ) );
	d[ d.size ] = me2_e( "Container", ( -6,-120,-53 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "hwall", ( 94,-86,-58 ), ( -117,-86,50 ) );
	d[ d.size ] = me2_e( "hwall", ( 94,-155,-58 ), ( -117,-155,50 ) );
	d[ d.size ] = me2_e( "hwall", ( 109,-140,-58 ), ( 109,-93,50 ) );
	d[ d.size ] = me2_e( "hf", ( -106,-89,39 ), ( 139,-183,205 ) );
	d[ d.size ] = me2_e( "hone", ( 3673,-702,10 ), ( -90,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 3673,-897,10 ), ( -90,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 3692,-702,10 ), ( 90,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 3692,-897,10 ), ( 90,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 3321,-745,40 ), ( -65,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 3321,-780,40 ), ( -65,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 3321,-815,40 ), ( -65,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 3321,-856,40 ), ( -65,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 3341,-859,10 ), ( -90,90,0 ) );
	d[ d.size ] = me2_e( "hone", ( 3341,-741,10 ), ( -90,-90,0 ) );
	d[ d.size ] = me2_e( "tpp", ( 2937.88,-800.991,19.4264 ), ( -631.314,2789.86,155.644 ) );
	d[ d.size ] = me2_e( "hf", ( 3235,-913,-36 ), ( 3791,-658,22 ) );
	d[ d.size ] = me2_e( "hramp", ( 3236,-845,-9 ), ( 3236,-755,-9 ) );
	d[ d.size ] = me2_e( "hramp", ( 3275,-845,-9 ), ( 3275,-755,-9 ) );
	d[ d.size ] = me2_e( "hramp", ( 3195,-722,-35 ), ( 2964,-782,0 ) );
	d[ d.size ] = me2_e( "hramp", ( 3195,-802,-35 ), ( 2964,-802,0 ) );
	d[ d.size ] = me2_e( "hramp", ( 3195,-882,-35 ), ( 2964,-822,0 ) );
	d[ d.size ] = me2_e( "hramp", ( 3195,-897,-35 ), ( 3079,-874,-20 ) );
	d[ d.size ] = me2_e( "hramp", ( 3195,-707,-35 ), ( 3079,-730,-20 ) );
	d[ d.size ] = me2_e( "hwall", ( 3440,-876,-20 ), ( 3519,-876,70 ) );
	d[ d.size ] = me2_e( "hwall", ( 3440,-724,-20 ), ( 3519,-724,70 ) );
	d[ d.size ] = me2_e( "hwall", ( 3522,-843,-20 ), ( 3522,-742,70 ) );
	d[ d.size ] = me2_e( "hone", ( 2919,-420,-50 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 3287,-1185,-50 ), ( 0,111,0 ) );
	d[ d.size ] = me2_e( "hone", ( 3472,-458,-45 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 3472,-458,-45 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 3472,-458,-35 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "hone", ( 3525,-1150,-45 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 3525,-1150,-45 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 3525,-1150,-35 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "tpp", ( 585.357,664.244,60.125 ), ( 1884.53,-415.702,-13.875 ) );
	d[ d.size ] = me2_e( "tpp", ( 1748.17,1917.58,45.8423 ), ( 2010.31,-1210.34,-13.875 ) );
	d[ d.size ] = me2_e( "tpp", ( 752.74,-737.227,31.625 ), ( 1876.81,-1221.82,-13.875 ) );
	d[ d.size ] = me2_e( "Zip", ( -481.75,460.863,-39.875 ), ( 0,0,0 ) );

	return d;
}

me2_data_mp_nola()
{
	d = [];
	d[ d.size ] = me2_e( "trailerNo", ( -1940,3319,9 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "trailerNoMis", ( -1940,3319,9 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "hwall", ( -2424,3268,15 ), ( -1940,3264,224 ) );
	d[ d.size ] = me2_e( "barrelWh", ( -2170,2485,180 ), ( 0,-90,90 ) );
	d[ d.size ] = me2_e( "hone", ( -2185,2485,180 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hwall", ( -2486,1871,15 ), ( -2486,1899,96 ) );
	d[ d.size ] = me2_e( "hwall", ( -2349,2355,183 ), ( -2441,2355,322 ) );
	d[ d.size ] = me2_e( "tpp", ( 107.108,-179.059,79.3381 ), ( -1813.45,2338.09,17.451 ) );
	d[ d.size ] = me2_e( "tpp", ( -2600.04,556.038,56.125 ), ( -1959.61,2849.92,17.125 ) );
	d[ d.size ] = me2_e( "tpp", ( -721.697,1290.22,68.715 ), ( -1954.37,3205.58,16.125 ) );
	d[ d.size ] = me2_e( "tpp", ( -2358.62,2385.12,215.125 ), ( 219.959,1022.24,28.125 ) );

	return d;
}

me2_data_mp_overwatch()
{
	d = [];
	d[ d.size ] = me2_e( "hramp", ( -245,2403,12857 ), ( -245,2516,12857 ) );
	d[ d.size ] = me2_e( "hramp", ( -170,2403,12857 ), ( -170,2516,12857 ) );
	d[ d.size ] = me2_e( "c_inf", ( -200.991,2470.53,12872.1 ), ( 0,-65.7403,0 ) );

	return d;
}

me2_data_mp_paris()
{
	d = [];
	d[ d.size ] = me2_e( "hramp", ( -1984.63,613.488,381.196 ), ( -2031.39,612.639,382.297 ) );
	d[ d.size ] = me2_e( "htpPl", ( 552.296,1266.93,48.825 ), ( 412.513,1278.04,-33.2328 ) );
	d[ d.size ] = me2_e( "htpPl", ( 615.403,1582.92,46.925 ), ( 412.513,1278.04,-33.2328 ) );
	d[ d.size ] = me2_e( "tarpRes", ( 54.6316,-1068.37,187.273 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "hramp", ( 20.6505,-1035.49,151.213 ), ( 20.6505,-1059.26,165.213 ) );
	d[ d.size ] = me2_e( "hramp", ( -35.6505,-1035.49,151.213 ), ( -35.6505,-1059.26,165.213 ) );
	d[ d.size ] = me2_e( "hramp", ( -85.6505,-1035.49,151.213 ), ( -85.6505,-1059.26,165.213 ) );
	d[ d.size ] = me2_e( "hramp", ( -135.651,-1035.49,151.213 ), ( -135.651,-1059.26,165.213 ) );
	d[ d.size ] = me2_e( "tarpRes", ( 185.147,-1470.65,187.273 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "hramp", ( 220.522,-1367.19,151.213 ), ( 196.458,-1367.19,165.213 ) );
	d[ d.size ] = me2_e( "hramp", ( 220.522,-1317.19,151.213 ), ( 196.458,-1317.19,165.213 ) );
	d[ d.size ] = me2_e( "hramp", ( 220.522,-1267.19,151.213 ), ( 196.458,-1267.19,165.213 ) );
	d[ d.size ] = me2_e( "hramp", ( 220.522,-1237.19,151.213 ), ( 196.458,-1237.19,165.213 ) );
	d[ d.size ] = me2_e( "lampPar", ( 160,-1019,4 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hpipe", ( 160,-1019,4 ), ( 160,-1019,147 ) );
	d[ d.size ] = me2_e( "Zip", ( 105.446,2079.48,-7.875 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "Zip", ( 1575.54,1677.22,0.124999 ), ( 0,0,0 ) );

	return d;
}

me2_data_mp_plaza2()
{
	d = [];
	d[ d.size ] = me2_e( "truckPl", ( 160.317,-1950.02,608.125 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "hwall", ( 307.904,-1999.63,615.125 ), ( 307.904,-1916.99,722.916 ) );
	d[ d.size ] = me2_e( "hwall", ( 290.684,-1910.19,608.125 ), ( 159.617,-1910.19,722.479 ) );
	d[ d.size ] = me2_e( "hwall", ( 132.875,-1910.19,608.125 ), ( 99.7108,-1910.19,708 ) );
	d[ d.size ] = me2_e( "hwall", ( 64.8755,-1910.19,608.125 ), ( -19.6369,-1910.19,688.244 ) );
	d[ d.size ] = me2_e( "hwall", ( 17.4285,-1925.97,608.125 ), ( 17.4285,-1991.33,688.723 ) );
	d[ d.size ] = me2_e( "hf", ( 36.1087,-1913.46,676.982 ), ( 119.625,-2026.98,680.952 ) );
	d[ d.size ] = me2_e( "hf", ( 110.185,-1913.56,697.833 ), ( 139.139,-2031.34,693.587 ) );
	d[ d.size ] = me2_e( "hf", ( 180.822,-1913.56,708.958 ), ( 342.151,-2036.09,745.926 ) );
	d[ d.size ] = me2_e( "htpPl", ( -8,-1960,608.125 ), ( 477.571,-1978.41,706.625 ) );
	d[ d.size ] = me2_e( "htpPl", ( -38,-1960,608.125 ), ( 477.571,-1978.41,706.625 ) );
	d[ d.size ] = me2_e( "htpPl", ( 30,-1960,608.125 ), ( 477.571,-1978.41,706.625 ) );
	d[ d.size ] = me2_e( "htpPl", ( 60,-1960,608.125 ), ( 477.571,-1978.41,706.625 ) );
	d[ d.size ] = me2_e( "htpPl", ( 90,-1960,608.125 ), ( 477.571,-1978.41,706.625 ) );
	d[ d.size ] = me2_e( "htpPl", ( 120,-1960,608.125 ), ( 477.571,-1978.41,706.625 ) );
	d[ d.size ] = me2_e( "htpPl", ( 150,-1960,608.125 ), ( 477.571,-1978.41,706.625 ) );
	d[ d.size ] = me2_e( "truckPl1", ( 220.167,260.115,648.125 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "truckPl1", ( 340.167,260.115,648.125 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "hwall", ( 460.247,299,648.125 ), ( 85.5572,299,795.134 ) );
	d[ d.size ] = me2_e( "hwall", ( 460.247,221,648.125 ), ( 85.5572,221,795.134 ) );
	d[ d.size ] = me2_e( "hf", ( 460.991,222.877,778.857 ), ( 48.6832,327.795,785.384 ) );
	d[ d.size ] = me2_e( "hf", ( 505.372,221.231,648.125 ), ( 494.894,295.107,753.827 ) );
	d[ d.size ] = me2_e( "hwall", ( 475.3,236.048,648.125 ), ( 475.3,297.088,795.765 ) );
	d[ d.size ] = me2_e( "truckPl", ( 800,-1960,608 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "hone", ( 685,-1949,676 ), ( -10,13,-3 ) );
	d[ d.size ] = me2_e( "hone", ( 685,-1972,676 ), ( -10,-13,3 ) );
	d[ d.size ] = me2_e( "hone", ( 677,-1922,658 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 677,-1921,625 ), ( 0,0,-90 ) );
	d[ d.size ] = me2_e( "hone", ( 700,-1922,658 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 700,-1921,625 ), ( 0,0,-90 ) );
	d[ d.size ] = me2_e( "hone", ( 677,-1999,658 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 677,-2000,625 ), ( 0,0,90 ) );
	d[ d.size ] = me2_e( "hone", ( 662,-1960,638 ), ( -90,0,0 ) );
	d[ d.size ] = me2_e( "hf", ( 750,-1932,702 ), ( 780,-2030,714 ) );
	d[ d.size ] = me2_e( "hwall", ( 935,-1920,608 ), ( 744,-1920,717 ) );
	d[ d.size ] = me2_e( "hwall", ( 950,-1992,608 ), ( 950,-1937,717 ) );
	d[ d.size ] = me2_e( "hf", ( 816,-1928,710 ), ( 982,-2032,734 ) );
	d[ d.size ] = me2_e( "lampPl", ( -1182,4,600 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hpipe", ( -1182,4,600 ), ( -1182,4,860 ) );
	d[ d.size ] = me2_e( "lampPl", ( -1041,4,600 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hpipe", ( -1041,4,600 ), ( -1041,4,860 ) );

	return d;
}

me2_data_mp_qadeem()
{
	d = [];
	d[ d.size ] = me2_e( "windTower", ( 1232,1260,221 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "windTower", ( 1549,2047,270 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "hramp", ( 1300,1337,387 ), ( 1300,1185,387 ) );
	d[ d.size ] = me2_e( "hramp", ( 1230,1337,387 ), ( 1230,1185,387 ) );
	d[ d.size ] = me2_e( "hramp", ( 1170,1337,387 ), ( 1170,1185,387 ) );
	d[ d.size ] = me2_e( "hramp", ( 1490,1969,436 ), ( 1490,2121,436 ) );
	d[ d.size ] = me2_e( "hramp", ( 1550,1969,436 ), ( 1550,2121,436 ) );
	d[ d.size ] = me2_e( "hramp", ( 1610,1969,436 ), ( 1610,2121,436 ) );
	d[ d.size ] = me2_e( "hwall", ( 1480,2088,220 ), ( 1480,1997,286 ) );
	d[ d.size ] = me2_e( "hwall", ( 1615,1984,220 ), ( 1615,2077,398 ) );
	d[ d.size ] = me2_e( "hwall", ( 1501,1968,220 ), ( 1591,1968,415 ) );
	d[ d.size ] = me2_e( "chairQad", ( 1507,2060,462 ), ( 0,180,90 ) );
	d[ d.size ] = me2_e( "hone", ( 1507,2080,460 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( 1543.6,2034.98,451.125 ), ( 0,-97.0779,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( 1236.39,1245.79,402.125 ), ( 0,-89.4314,0 ) );
	d[ d.size ] = me2_e( "hwall", ( 1107,1829,576 ), ( 1531,1829,625 ) );

	return d;
}

me2_data_mp_radar()
{
	d = [];
	d[ d.size ] = me2_e( "c_inf", ( -3836.4,1616.72,1264.62 ), ( 0,-93.7352,0 ) );
	d[ d.size ] = me2_e( "hone", ( -3809.22,2005.29,1162.12 ), ( 0,-135.323,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( -3809.22,2005.29,1162.12 ), ( 0,-135.323,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( -3809.22,2005.29,1170.12 ), ( 0,-135.323,0 ) );
	d[ d.size ] = me2_e( "truckRad", ( -3359.25,57.4809,1164.12 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "hone", ( -3345.88,170.247,1231.83 ), ( 10,103,0 ) );
	d[ d.size ] = me2_e( "hone", ( -3371.88,170.247,1231.83 ), ( 10,77,0 ) );
	d[ d.size ] = me2_e( "hwall", ( -3319.31,-81.8311,1164.12 ), ( -3319.31,115.749,1269.48 ) );
	d[ d.size ] = me2_e( "hwall", ( -3398.31,-81.8311,1164.12 ), ( -3398.31,115.749,1269.48 ) );
	d[ d.size ] = me2_e( "hwall", ( -3319.31,150.177,1163.96 ), ( -3319.31,187.606,1235.62 ) );
	d[ d.size ] = me2_e( "hwall", ( -3398.31,150.177,1163.96 ), ( -3398.31,187.606,1235.62 ) );
	d[ d.size ] = me2_e( "hramp", ( -3334.94,191.865,1214.03 ), ( -3334.94,137.709,1214.03 ) );
	d[ d.size ] = me2_e( "hramp", ( -3382.94,191.865,1214.03 ), ( -3382.94,137.709,1214.03 ) );
	d[ d.size ] = me2_e( "hwall", ( -3334.31,190.49,1163.08 ), ( -3402.31,190.49,1235.62 ) );
	d[ d.size ] = me2_e( "hwall", ( -3334.31,-97.4899,1163.08 ), ( -3402.31,-97.4899,1269.48 ) );
	d[ d.size ] = me2_e( "hf", ( -3382.31,-93.9167,1257.27 ), ( -3282.31,145.559,1280.93 ) );
	d[ d.size ] = me2_e( "crate64Rad", ( -3500,1621,1162 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "crate64Rad", ( -3566,1621,1162 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "crate64Rad", ( -3632,1621,1162 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "crate64Rad", ( -3500,1689,1162 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "crate64Rad", ( -3566,1689,1162 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "crate64Rad", ( -3632,1689,1162 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "crate64Rad", ( -3500,1757,1162 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "crate64Rad", ( -3566,1757,1162 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "crate64Rad", ( -3632,1757,1162 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "crate64Rad", ( -3500,1621,1226 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "crate64Rad", ( -3566,1621,1226 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "crate64Rad", ( -3632,1621,1226 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "crate64Rad", ( -3500,1689,1226 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "crate64Rad", ( -3566,1689,1226 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "crate64Rad", ( -3632,1689,1226 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "crate64Rad", ( -3500,1757,1226 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "crate64Rad", ( -3566,1757,1226 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "crate64Rad", ( -3632,1757,1226 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hwall", ( -3650,1760,1162 ), ( -3650,1605,1289 ) );
	d[ d.size ] = me2_e( "hwall", ( -3635,1603,1162 ), ( -3480,1603,1289 ) );
	d[ d.size ] = me2_e( "hwall", ( -3635,1775,1162 ), ( -3480,1775,1289 ) );
	d[ d.size ] = me2_e( "hf", ( -3635,1606,1275 ), ( -3455,1801,1394 ) );
	d[ d.size ] = me2_e( "hwall", ( -3434,1357,1331 ), ( -3434,1580,1413 ) );
	d[ d.size ] = me2_e( "ladderRad", ( -3771,1664,1254 ), ( 0,90,90 ) );
	d[ d.size ] = me2_e( "hone", ( -3728,1665,1242 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( -3690,1665,1242 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hwall", ( -3434.87,1832.65,1334.37 ), ( -3434.85,2068.63,1444.99 ) );
	d[ d.size ] = me2_e( "oneGreen", ( -3780,1955,1162 ), ( 0,-135,0 ) );
	d[ d.size ] = me2_e( "oneGreen", ( -3780,1955,1192 ), ( 0,-135,0 ) );
	d[ d.size ] = me2_e( "oneGreen", ( -3780,1955,1222 ), ( 0,-135,0 ) );
	d[ d.size ] = me2_e( "oneGreen", ( -3738,1997,1162 ), ( 0,-135,0 ) );
	d[ d.size ] = me2_e( "oneGreen", ( -3738,1997,1192 ), ( 0,-135,0 ) );
	d[ d.size ] = me2_e( "oneGreen", ( -3738,1997,1222 ), ( 0,-135,0 ) );
	d[ d.size ] = me2_e( "tire", ( -4223.29,2336.04,1268.81 ), ( 0,10,0 ) );
	d[ d.size ] = me2_e( "tire", ( -4223.29,2336.04,1280.81 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "tire", ( -4223.29,2336.04,1293.81 ), ( 0,15,0 ) );
	d[ d.size ] = me2_e( "hone", ( -4223.29,2336.04,1269.81 ), ( 90,0,0 ) );

	return d;
}

me2_data_mp_restrepo_ss()
{
	d = [];
	d[ d.size ] = me2_e( "hone", ( 497,474,1893 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "barrierRest", ( 497,479,1850 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( 397.538,544.069,1946.12 ), ( 0,-69.2871,0 ) );

	return d;
}

me2_data_mp_roughneck()
{
	d = [];
	d[ d.size ] = me2_e( "htp", ( -567.125,-1831.02,-159.875 ), ( 497.63,-669.525,-170.985 ) );
	d[ d.size ] = me2_e( "hramp", ( -1063,-1999,-196 ), ( -1063,-2060,-196 ) );
	d[ d.size ] = me2_e( "c_inf", ( -1064.11,-2025.88,-180.875 ), ( 0,176.924,0 ) );
	d[ d.size ] = me2_e( "hone", ( -628,-330,100 ), ( 0,-135,0 ) );
	d[ d.size ] = me2_e( "hone", ( -794,-490,100 ), ( 0,-135,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( -707.255,-421.43,150.241 ), ( 0,53.1464,0 ) );

	return d;
}

me2_data_mp_seatown()
{
	d = [];
	d[ d.size ] = me2_e( "Mattress", ( -1800.15,150.755,340.026 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1800.15,117.755,340.026 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1800.15,84.7551,340.026 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1800.15,51.7551,340.026 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1800.15,18.7551,340.026 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1870.15,150.755,340.026 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1870.15,117.755,340.026 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1870.15,84.7551,340.026 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1870.15,51.7551,340.026 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1870.15,18.7551,340.026 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1955.15,84.7551,330.026 ), ( 0,90,-10 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1955.15,117.755,330.026 ), ( 0,90,-10 ) );
	d[ d.size ] = me2_e( "hf", ( -1793,26,329 ), ( -1920,174,326 ) );
	d[ d.size ] = me2_e( "hramp", ( -1977,101,315 ), ( -1932,101,322 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1723.22,-935.211,322.582 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1690.22,-935.211,322.582 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1657.22,-935.211,322.582 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1624.22,-935.211,322.582 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1591.22,-935.211,322.582 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1698.22,-994.211,322.582 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Mattress", ( -1617.22,-994.211,322.582 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "hf", ( -1604,-994,312 ), ( -1765,-890,350 ) );
	d[ d.size ] = me2_e( "palmSea", ( -2265.91,72.7557,-241.412 ), ( 0,177.737,0 ) );
	d[ d.size ] = me2_e( "palmSea", ( -2704.44,286.851,130.69 ), ( 0,-2.46535,0 ) );
	d[ d.size ] = me2_e( "palmSea", ( -2703.92,-98.2406,131.488 ), ( 0,2.62132,0 ) );
	d[ d.size ] = me2_e( "palmSea", ( -2706.64,-289.086,119.126 ), ( 0,-0.334,0 ) );
	d[ d.size ] = me2_e( "palmSea", ( -2688,95.5421,152.278 ), ( 0,0.0491791,0 ) );
	d[ d.size ] = me2_e( "palmSea", ( -2683.47,569.5,141.051 ), ( 0,-0.787346,0 ) );
	d[ d.size ] = me2_e( "palmSea", ( -2255.38,710.487,180.545 ), ( 0,-54.7781,0 ) );
	d[ d.size ] = me2_e( "palmSea", ( -2259.79,889.212,186.428 ), ( 0,-1.05492,0 ) );
	d[ d.size ] = me2_e( "palmSea", ( -939.366,1460.74,239.588 ), ( 0,-138.06,0 ) );
	d[ d.size ] = me2_e( "palmSea", ( -1149.64,1607.97,225.733 ), ( 0,-90.7693,0 ) );
	d[ d.size ] = me2_e( "palmSea", ( -685.152,1580.08,203.405 ), ( 0,-95.8779,0 ) );
	d[ d.size ] = me2_e( "hone", ( 320,1245,339 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 347,1245,339 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( -163,1212,336 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( -163,1232,336 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 519,1288,367 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "Zip", ( 601.875,987.162,154.625 ), ( 0,0,0 ) );

	return d;
}

me2_data_mp_six_ss()
{
	d = [];
	d[ d.size ] = me2_e( "tpp", ( -915.573,159.78,300.125 ), ( -1810.39,684.357,201.843 ) );
	d[ d.size ] = me2_e( "bale", ( -1639.53,37.7887,296.125 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "hone", ( -1639.53,37.7887,320 ), ( 0,180,0 ) );
	d[ d.size ] = me2_e( "bale", ( -1830.54,540.855,203.05 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "bale", ( -1830.54,540.855,240 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "bale", ( -1830.54,540.855,277.05 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "bale", ( -1904.54,540.855,203.05 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "bale", ( -1904.54,540.855,240.05 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "bale", ( -1904.54,540.855,277.05 ), ( 0,90,0 ) );
	d[ d.size ] = me2_e( "htp", ( -2189.88,-131.875,370.125 ), ( 970.5,32.3688,310.741 ) );
	d[ d.size ] = me2_e( "hwall", ( -1751,722,204 ), ( -2208,722,366 ) );
	d[ d.size ] = me2_e( "hwall", ( -2220,701,296 ), ( -2220,-144,443 ) );
	d[ d.size ] = me2_e( "hwall", ( -2229,142,194 ), ( -2229,296,269 ) );
	d[ d.size ] = me2_e( "hwall", ( -1823,542,203 ), ( -1923,542,318 ) );
	d[ d.size ] = me2_e( "hwall", ( 540,1416,179 ), ( 1182,1376,346 ) );

	return d;
}

me2_data_mp_terminal_cls()
{
	d = [];
	d[ d.size ] = me2_e( "bus", ( 1177.87,2780.12,40.125 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hwall", ( 1366.17,2819.41,40.125 ), ( 965.965,2819.41,150.75 ) );
	d[ d.size ] = me2_e( "hwall", ( 1366.17,2742.41,40.125 ), ( 965.965,2742.41,150.75 ) );
	d[ d.size ] = me2_e( "hwall", ( 962.718,2802.46,40.125 ), ( 962.718,2744.46,158.618 ) );
	d[ d.size ] = me2_e( "hwall", ( 1385.72,2802.46,40.125 ), ( 1385.72,2744.46,158.618 ) );
	d[ d.size ] = me2_e( "hf", ( 979.248,2816.18,145.12 ), ( 1419.72,2713.4,152.634 ) );
	d[ d.size ] = me2_e( "hf", ( 1115.46,2805.66,158.245 ), ( 1330.91,2728.24,185.24 ) );
	d[ d.size ] = me2_e( "tp", ( 1072.83,6025.03,323.928 ), ( 355.403,4616.88,306.125 ) );
	d[ d.size ] = me2_e( "tp", ( 602.649,2788.88,202.625 ), ( 609.865,2447.14,549.669 ) );
	d[ d.size ] = me2_e( "c_inf", ( 360.001,4301.07,306.125 ), ( 0,-90.9998,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( 608.758,3861.69,342.35 ), ( 0,-89.0332,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( 605.469,3068.43,341.967 ), ( 0,-91.9665,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( 1036.51,5632.26,368.125 ), ( 0,-1.25794,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( 705.716,5535.12,315.248 ), ( 0,81.0791,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( 1272.56,5601.21,368.125 ), ( 0,-0.741727,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( 1283.72,6898.81,360.125 ), ( 0,143.421,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( -285.709,6106.43,351.125 ), ( 0,-43.7587,0 ) );
	d[ d.size ] = me2_e( "hone", ( 935.963,5555.67,368.125 ), ( 90,0,0 ) );
	d[ d.size ] = me2_e( "hone", ( 917.875,5550,333 ), ( 0,90,0 ) );

	return d;
}

me2_data_mp_underground()
{
	d = [];
	d[ d.size ] = me2_e( "tp", ( 827.731,1916.59,-17.875 ), ( -2362.68,938.324,-215.875 ) );
	d[ d.size ] = me2_e( "htp", ( -1057.12,993.571,-95.5766 ), ( 573.543,2938.87,10.125 ) );
	d[ d.size ] = me2_e( "htp", ( -1627.12,1969,-126.875 ), ( 423.318,-736.612,95.125 ) );
	d[ d.size ] = me2_e( "fenceUnd1", ( -2595.43,1327.83,-39.0331 ), ( 20,90,0 ) );
	d[ d.size ] = me2_e( "fenceUnd1", ( -2514.84,1402.72,-63.3682 ), ( 0,-180,20 ) );
	d[ d.size ] = me2_e( "fenceUnd", ( -2160,1906.65,-53.3617 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "fenceUnd", ( -2223.6,1906.65,-53.3617 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "fenceUnd", ( -2287.6,1906.65,-53.3617 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "fenceUnd", ( -2287.6,1906.65,-53.3617 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "fenceUnd", ( -2351.6,1906.65,-53.3617 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "fenceUnd", ( -2415.6,1906.65,-53.3617 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "fenceUnd", ( -2479.6,1906.65,-53.3617 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "fenceUnd", ( -2543.6,1906.65,-53.3617 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "fenceUnd", ( -2607.6,1906.65,-53.3617 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "fenceUnd", ( -2671.6,1906.65,-53.3617 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "fenceUnd", ( -2695.6,1906.65,-53.3617 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "hwall", ( -2112.88,2055.88,-215.875 ), ( -1906.13,2055.88,-20 ) );
	d[ d.size ] = me2_e( "hwall", ( -2713.88,1913.44,-53.0908 ), ( -2132.57,1913.44,20.2372 ) );
	d[ d.size ] = me2_e( "hwall", ( -2728.23,1328.86,-119.875 ), ( -2728.23,1904.25,5.48617 ) );
	d[ d.size ] = me2_e( "hwall", ( -2455.36,1417.66,-67.875 ), ( -2581.05,1417.66,99.2692 ) );
	d[ d.size ] = me2_e( "hwall", ( -2608.55,1413.85,-67.54 ), ( -2608.55,1256.12,106.125 ) );
	d[ d.size ] = me2_e( "wall2", ( -2319.12,1376.27,-215.875 ), ( -2591.87,1376.27,-79.125 ) );
	d[ d.size ] = me2_e( "hwall", ( -2263.43,1205.65,-215.875 ), ( -2271.47,902.025,-85.7019 ) );
	d[ d.size ] = me2_e( "hramp", ( -825.808,-180.76,121.39 ), ( -847.578,-132.001,116.678 ) );
	d[ d.size ] = me2_e( "fenceUnd1", ( -1610,3277,-254 ), ( 0,135,0 ) );
	d[ d.size ] = me2_e( "fenceUnd1", ( -1511,3178,-254 ), ( 0,135,0 ) );
	d[ d.size ] = me2_e( "htp", ( -1121.18,2769.25,-163.875 ), ( 36.7151,2602.72,-127.875 ) );
	d[ d.size ] = me2_e( "tp", ( 824.362,1547.9,-17.875 ), ( -2219.61,2706.94,-215.875 ) );
	d[ d.size ] = me2_e( "htp", ( 968.875,1946.12,-87.875 ), ( -1257.91,2683.53,-255.875 ) );
	d[ d.size ] = me2_e( "treeUnd", ( -572.682,2944.87,-130.968 ), ( 0,63.9362,0 ) );
	d[ d.size ] = me2_e( "treeUnd", ( -449.78,3072.69,-90.8655 ), ( 0,63.9362,0 ) );
	d[ d.size ] = me2_e( "treeUnd", ( -154.14,-388.421,55.791 ), ( 0,143.623,0 ) );
	d[ d.size ] = me2_e( "treeUnd", ( 225.353,-387.017,55.4414 ), ( 0,143.623,0 ) );
	d[ d.size ] = me2_e( "treeUnd", ( -970.945,-964.258,55.0298 ), ( 0,143.623,0 ) );
	d[ d.size ] = me2_e( "treeUnd", ( -535.395,-116.665,58.8691 ), ( 0,128.892,0 ) );
	d[ d.size ] = me2_e( "hwall", ( -1631,3317,-255 ), ( -1459,3145,-5 ) );
	d[ d.size ] = me2_e( "hwall", ( -1985,3127,-120 ), ( -1857,3127,-60 ) );
	d[ d.size ] = me2_e( "hwall", ( -1840,3129,-120 ), ( -1723,3251,-60 ) );
	d[ d.size ] = me2_e( "hwall", ( -2436.07,2720.94,-207.875 ), ( -2442.62,2664.13,-53.194 ) );
	d[ d.size ] = me2_e( "htpPl", ( -1868.95,1175.99,-215.875 ), ( -2704.88,1183.12,-215.875 ) );
	d[ d.size ] = me2_e( "htpPl", ( -835.879,-157.283,102.365 ), ( 167.875,-1442.57,16.125 ) );
	d[ d.size ] = me2_e( "wall", ( -2724.62,1394.46,1.27087 ), ( -2732.72,1886.05,10.6982 ) );
	d[ d.size ] = me2_e( "c_inf", ( -1764.6,1894.62,-130.875 ), ( 0,-93.5669,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( -2332.12,1836.01,-69.875 ), ( 0,-85.481,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( 979.286,1363.71,-82.7448 ), ( 0,99.1791,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( -1969.63,2751.39,-207.838 ), ( 0,122.909,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( -1453.66,2590.42,-247.86 ), ( 0,122.909,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( -1561.8,2065.22,-172.994 ), ( 0,139.73,0 ) );

	return d;
}

me2_data_mp_village()
{
	d = [];
	d[ d.size ] = me2_e( "c_inf", ( -1251.35,-718.909,621.311 ), ( 0,-103.278,0 ) );
	d[ d.size ] = me2_e( "c_inf", ( 1811.08,-8.5056,440.558 ), ( 0,-8.20885,0 ) );
	d[ d.size ] = me2_e( "hone", ( 1557.38,151.31,236.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 1557.38,151.31,236.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 1557.38,151.31,244.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "hone", ( 1561.38,136.31,252.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 1561.38,136.31,252.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 1561.38,136.31,260.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "hone", ( 1565.38,121.31,268.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 1565.38,121.31,268.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 1565.38,121.31,276.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "hone", ( 1569.38,106.31,284.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 1569.38,106.31,284.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 1569.38,106.31,292.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "hone", ( 1573.38,91.3099,300.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 1573.38,91.3099,300.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 1573.38,91.3099,308.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "hone", ( 1577.38,76.3099,316.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 1577.38,76.3099,316.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 1577.38,76.3099,324.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "hone", ( 1581.38,61.3099,332.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 1581.38,61.3099,332.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( 1581.38,61.3099,340.23 ), ( 0,-74.0104,0 ) );
	d[ d.size ] = me2_e( "hramp", ( -774.522,-791.773,344.087 ), ( -1117.06,-780.362,533.426 ) );
	d[ d.size ] = me2_e( "Pallet", ( -780,-791,353 ), ( 30,-2,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( -828,-789,380 ), ( 30,-2,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( -876,-787,407 ), ( 30,-2,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( -924,-785,434 ), ( 30,-2,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( -972,-783,461 ), ( 30,-2,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( -1020,-781,488 ), ( 30,-2,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( -1068,-779,515 ), ( 30,-2,0 ) );
	d[ d.size ] = me2_e( "hramp", ( -772.522,-731.773,344.087 ), ( -1116.06,-720.362,533.426 ) );
	d[ d.size ] = me2_e( "Pallet", ( -778,-730,353 ), ( 30,-2,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( -826,-728,380 ), ( 30,-2,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( -874,-726,407 ), ( 30,-2,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( -922,-724,434 ), ( 30,-2,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( -970,-722,461 ), ( 30,-2,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( -1018,-720,488 ), ( 30,-2,0 ) );
	d[ d.size ] = me2_e( "Pallet", ( -1066,-718,515 ), ( 30,-2,0 ) );
	d[ d.size ] = me2_e( "roofVl", ( -1197.7,-1195.38,589.385 ), ( 3,180,-2 ) );
	d[ d.size ] = me2_e( "hramp", ( -1097,-1325,571 ), ( -1174,-1325,589 ) );
	d[ d.size ] = me2_e( "hramp", ( -1097,-1260,571 ), ( -1174,-1260,589 ) );
	d[ d.size ] = me2_e( "hramp", ( -1097,-1195,571 ), ( -1174,-1195,587 ) );
	d[ d.size ] = me2_e( "hramp", ( -1097,-1130,571 ), ( -1174,-1130,587 ) );
	d[ d.size ] = me2_e( "hramp", ( -1097,-1070,571 ), ( -1174,-1070,585 ) );
	d[ d.size ] = me2_e( "hramp", ( -1300,-1070,563 ), ( -1213,-1070,579 ) );
	d[ d.size ] = me2_e( "hramp", ( -1300,-1130,566 ), ( -1213,-1130,581 ) );
	d[ d.size ] = me2_e( "hramp", ( -1300,-1165,566 ), ( -1213,-1165,581 ) );
	d[ d.size ] = me2_e( "hramp", ( -1300,-1265,566 ), ( -1213,-1265,581 ) );
	d[ d.size ] = me2_e( "hramp", ( -1300,-1325,568 ), ( -1213,-1325,583 ) );
	d[ d.size ] = me2_e( "wallVl", ( -1147,-1088,400 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "wallVl", ( -1147,-1088,500 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "wallVl", ( -1147,-1088,540 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "wallVl", ( -1147,-1300,400 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "wallVl", ( -1147,-1300,500 ), ( 0,0,0 ) );
	d[ d.size ] = me2_e( "wallVl", ( -1147,-1300,540 ), ( 0,0,0 ) );

	return d;
}
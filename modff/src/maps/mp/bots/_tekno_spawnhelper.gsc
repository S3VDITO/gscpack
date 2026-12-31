/*
	Tekno spawn helper (our compile domain, stock far-calls resolve).

	The stock spawn flow (menuautoassign -> menuclass -> spawnclient ->
	spawnplayer) dies inside the engine "spawn" builtin for manually
	connected bot slots: sessionstate/hasspawned/spawntime/health are
	already set by spawnplayer before the throw, but origin, angles,
	loadout and the engine "spawned_player" notify are missing. The
	throw also corrupts the VM stack accounting (later MT_AllocIndex
	fails with negative sizes -> Sys_Error), so EVERYTHING here is
	gated behind bots_tekno_spawnkick (default 0 = passive, stable).

	When the gate is enabled the helper completes the spawn without the
	engine builtin: spawnpoint via the level.getspawnpoint pointer,
	setorigin/setplayerangles, _class::setclass + giveloadout, waits for
	the full roster, then starts the BW movement threads (resetBotVars +
	doBotMovement + walk). Full spawned() chain (aim/target/watchers) is
	the next session's step after the spawn() refusal is RE'd.
*/
spawnbot()
{
	self endon( "disconnect" );

	if ( !getdvarint( "bots_tekno_spawnkick" ) )
	{
		for ( i = 0; i < 3; i++ )
		{
			if ( isdefined( self.spawntime ) )
				break;

			wait 1;
		}

		return;
	}

	for ( i = 0; i < 60; i++ )
	{
		if ( isdefined( self.spawntime ) && self.hasspawned )
			break;

		wait 0.5;
	}

	if ( !isdefined( self.spawntime ) || !self.hasspawned )
	{
		maps\mp\bots\_bot_utility::BotBuiltinPrintConsole( "spawnhelper: stock spawn never completed, abort" );
		return;
	}

	if ( isdefined( self.bw_spawn_kick ) )
		return;

	self.bw_spawn_kick = true;

	var_1 = self [[ level.getspawnpoint ]]();

	if ( isdefined( var_1 ) )
	{
		self setorigin( var_1.origin );
		self setplayerangles( var_1.angles );
		self.spawnpos = var_1.origin;
	}

	self.sessionstate = "playing";
	self.statusicon = "";

	maps\mp\gametypes\_class::setclass( self.class );
	maps\mp\gametypes\_class::giveloadout( self.team, self.class );

	maps\mp\bots\_bot_utility::BotBuiltinPrintConsole( "spawnhelper: spawn completed, waiting for full roster" );

	target = getdvarint( "bots_manage_fill" );
	for ( i = 0; i < 120; i++ )
	{
		if ( target <= 0 || level.players.size >= target )
			break;

		wait 1;
	}

	wait 5;

	maps\mp\bots\_bot_utility::BotBuiltinPrintConsole( "spawnhelper: roster settled, kicking BW movement" );

	self maps\mp\bots\_bot_internal::resetBotVars();
	self thread maps\mp\bots\_bot_internal::doBotMovement();
	self thread maps\mp\bots\_bot_internal::walk();
}

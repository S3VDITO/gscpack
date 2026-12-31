init()
{
    if ( getdvar( "bots_play_killstreak" ) == "" )
    {
        setdvar( "bots_play_killstreak", "1" );
    }
    level.bot_builtins["printconsole"] = ::do_printconsole;
    level.bot_builtins["filewrite"] = ::do_filewrite;
    level.bot_builtins["fileread"] = ::do_fileread;
    level.bot_builtins["fileexists"] = ::do_fileexists;
    level.bot_builtins["botaction"] = ::do_botaction;
    level.bot_builtins["botstop"] = ::do_botstop;
    level.bot_builtins["botmovement"] = ::do_botmovement;
    level.bot_builtins["botmeleeparams"] = ::do_botmeleeparams;
    level.bot_builtins["botremoteangles"] = ::do_botremoteangles;
    level.bot_builtins["botangles"] = ::do_botangles;
    [[ level.bot_builtins["printconsole"] ]]( "adapter: init ok" );
}

do_printconsole( s )
{
    setarchive( "printconsole", s );
}

do_filewrite( file, contents, mode )
{
}

do_fileread( file )
{
    return undefined;
}

do_fileexists( file )
{
    return false;
}

do_botaction( action )
{
    setarchive( "botaction", self getentitynumber(), action );
}

do_botstop()
{
    setarchive( "botstop", self getentitynumber() );
}

do_botmovement( forward, right )
{
    setarchive( "botmovement", self getentitynumber(), forward, right );
}

do_botmeleeparams( entNum, dist )
{
    setarchive( "botmeleeparams", self getentitynumber(), entNum, dist );
}

do_botremoteangles( pitch, yaw )
{
    setarchive( "botremoteangles", self getentitynumber(), pitch, yaw );
}

do_botangles( angles )
{
    self setplayerangles( angles );
    setarchive( "botangles", self getentitynumber(), angles[ 0 ], angles[ 1 ], angles[ 2 ] );
}

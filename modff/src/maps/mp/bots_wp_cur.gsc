// infectmod: generic waypoint selector over all maps
load()
{
    if ( getdvar( "mapname" ) == "mp_aground_ss" )
        maps\mp\mp_aground_ss\wps_aground::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_alpha" )
        maps\mp\mp_alpha\wps_lockdown::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_boardwalk" )
        maps\mp\mp_boardwalk\wps_boardwalk::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_bootleg" )
        maps\mp\mp_bootleg\wps_bootleg::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_bravo" )
        maps\mp\mp_bravo\wps_mission::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_burn_ss" )
        maps\mp\mp_burn_ss\wps_uturn::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_carbon" )
        maps\mp\mp_carbon\wps_carbon::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_cement" )
        maps\mp\mp_cement\wps_foundation::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_courtyard_ss" )
        maps\mp\mp_courtyard_ss\wps_erosion::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_crosswalk_ss" )
        maps\mp\mp_crosswalk_ss\wps_intersection::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_dome" )
        maps\mp\mp_dome\wps_dome::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_exchange" )
        maps\mp\mp_exchange\wps_downturn::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_hardhat" )
        maps\mp\mp_hardhat\wps_hardhat::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_hillside_ss" )
        maps\mp\mp_hillside_ss\wps_getaway::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_interchange" )
        maps\mp\mp_interchange\wps_interchange::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_italy" )
        maps\mp\mp_italy\wps_piazza::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_lambeth" )
        maps\mp\mp_lambeth\wps_fallen::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_meteora" )
        maps\mp\mp_meteora\wps_sanctuary::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_moab" )
        maps\mp\mp_moab\wps_gulch::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_mogadishu" )
        maps\mp\mp_mogadishu\wps_bakaara::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_morningwood" )
        maps\mp\mp_morningwood\wps_blackbox::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_nola" )
        maps\mp\mp_nola\wps_parish::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_overwatch" )
        maps\mp\mp_overwatch\wps_overwatch::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_paris" )
        maps\mp\mp_paris\wps_resistance::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_park" )
        maps\mp\mp_park\wps_liberation::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_plaza2" )
        maps\mp\mp_plaza2\wps_arkaden::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_qadeem" )
        maps\mp\mp_qadeem\wps_oasis::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_radar" )
        maps\mp\mp_radar\wps_outpost::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_restrepo_ss" )
        maps\mp\mp_restrepo_ss\wps_lookout::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_roughneck" )
        maps\mp\mp_roughneck\wps_offshore::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_seatown" )
        maps\mp\mp_seatown\wps_seatown::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_shipbreaker" )
        maps\mp\mp_shipbreaker\wps_decommission::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_six_ss" )
        maps\mp\mp_six_ss\wps_vortex::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_terminal_cls" )
        maps\mp\mp_terminal_cls\wps_terminal::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_underground" )
        maps\mp\mp_underground\wps_underground::load_waypoints();
    if ( getdvar( "mapname" ) == "mp_village" )
        maps\mp\mp_village\wps_village::load_waypoints();
}

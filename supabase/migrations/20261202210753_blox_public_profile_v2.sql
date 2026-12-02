-- Public, server-authoritative profile fields for profile views.
-- Deliberately excludes account UUID, email, balances, inventory and private operations.
create or replace function public.blox_lookup_player_profile_v2(p_blox_id text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $function$
  select jsonb_build_object(
    'blox_id', p.blox_id,
    'username', p.username,
    'display_name', p.display_name,
    'avatar_url', p.avatar_url,
    'banner_url', p.banner_url,
    'bio', p.bio,
    'verified', coalesce(p.verified, false),
    'created_at', p.created_at,
    'level', coalesce(gs.level, 1),
    'xp', coalesce(gs.xp, 0),
    'rank_points', coalesce(gs.rank_points, 0),
    'rank_season', coalesce(gs.rank_season, 0),
    'guild', g.name
  )
  from public.blox_profiles p
  left join public.blox_game_state gs on gs.account_uuid = p.account_uuid
  left join public.blox_guild_members gm on gm.account_uuid = p.account_uuid
  left join public.blox_guilds g on g.guild_id = gm.guild_id
  where p.blox_id = lpad(regexp_replace(coalesce(p_blox_id, ''), '[^0-9]', '', 'g'), 8, '0')
  limit 1;
$function$;
revoke all on function public.blox_lookup_player_profile_v2(text) from public;
grant execute on function public.blox_lookup_player_profile_v2(text) to anon, authenticated;

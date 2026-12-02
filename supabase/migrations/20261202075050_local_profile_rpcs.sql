-- LOCAL-ONLY compatibility layer for the published V9 client contract.
-- This is a new, documented implementation, not a recovered copy of the old SQL.
-- It uses only authenticated synthetic Auth users and never seeds founder data.
begin;

create or replace function public.blox_register_me()
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_uid uuid := auth.uid();
  v_row public.blox_profiles%rowtype;
  v_candidate text;
  v_meta_name text;
  v_attempt integer := 0;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;

  select * into v_row from public.blox_profiles where account_uuid=v_uid;
  if found then
    return jsonb_build_object('account_uuid',v_row.account_uuid,'blox_id',v_row.blox_id,
      'display_name',v_row.display_name,'verified',v_row.verified);
  end if;

  select nullif(btrim(coalesce(raw_user_meta_data->>'display_name','')),'')
    into v_meta_name from auth.users where id=v_uid;
  if v_meta_name is null or char_length(v_meta_name)<3 or char_length(v_meta_name)>18
     or v_meta_name !~ '^[A-Za-z0-9_ ]+$' or lower(v_meta_name)='player' then
    v_meta_name := 'JOGADOR';
  else
    v_meta_name := regexp_replace(v_meta_name,'\s+',' ','g');
  end if;

  -- BLOX ID is a public 8-digit identifier, not an authentication secret.
  -- Allocate a unique random ID and retry collisions; no founder ID or record is seeded.
  while v_attempt < 100 loop
    v_attempt := v_attempt + 1;
    v_candidate := (10000000 + floor(random()*90000000)::bigint)::text;
    begin
      insert into public.blox_profiles(account_uuid,blox_id,display_name)
        values(v_uid,v_candidate,v_meta_name)
        on conflict (blox_id) do nothing
        returning * into v_row;
    exception when unique_violation then
      -- Concurrent registration of this same Auth user may win the account_uuid constraint.
      select * into v_row from public.blox_profiles where account_uuid=v_uid;
      if found then
        return jsonb_build_object('account_uuid',v_row.account_uuid,'blox_id',v_row.blox_id,
          'display_name',v_row.display_name,'verified',v_row.verified);
      end if;
    end;
    if found then
      return jsonb_build_object('account_uuid',v_row.account_uuid,'blox_id',v_row.blox_id,
        'display_name',v_row.display_name,'verified',v_row.verified);
    end if;
    select * into v_row from public.blox_profiles where account_uuid=v_uid;
    if found then
      return jsonb_build_object('account_uuid',v_row.account_uuid,'blox_id',v_row.blox_id,
        'display_name',v_row.display_name,'verified',v_row.verified);
    end if;
  end loop;
  raise exception 'blox_id_allocation_failed' using errcode='54000';
end;
$$;
revoke all on function public.blox_register_me() from public, anon;
grant execute on function public.blox_register_me() to authenticated;

create or replace function public.blox_lookup_player(p_blox_id text)
returns jsonb
language plpgsql
stable
security definer
set search_path = pg_catalog, public, auth
as $$
declare v_row public.blox_profiles%rowtype;
begin
  if auth.uid() is null then raise exception 'authentication_required' using errcode='28000'; end if;
  if p_blox_id is null or p_blox_id !~ '^[0-9]{8}$' then
    raise exception 'invalid_blox_id' using errcode='22023';
  end if;
  select * into v_row from public.blox_profiles where blox_id=p_blox_id;
  if not found then return null; end if;
  return jsonb_build_object('blox_id',v_row.blox_id,'display_name',v_row.display_name,
    'verified',v_row.verified);
end;
$$;
revoke all on function public.blox_lookup_player(text) from public, anon;
grant execute on function public.blox_lookup_player(text) to authenticated;

create or replace function public.blox_set_my_display_name(p_display_name text)
returns text
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_uid uuid := auth.uid();
  v_name text := regexp_replace(btrim(coalesce(p_display_name,'')),'\s+',' ','g');
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
  -- The existing profile-rename screen remains limited to 12. The first-entry gate
  -- accepts up to 18, so this server contract accepts 3-18 to support both UI paths.
  if char_length(v_name)<3 or char_length(v_name)>18 or v_name !~ '^[A-Za-z0-9_ ]+$'
     or lower(v_name)='player' then
    raise exception 'invalid_game_display_name' using errcode='22023';
  end if;
  update public.blox_profiles set display_name=v_name,updated_at=now() where account_uuid=v_uid;
  if not found then raise exception 'player_profile_not_found' using errcode='P0002'; end if;
  return v_name;
end;
$$;
revoke all on function public.blox_set_my_display_name(text) from public, anon;
grant execute on function public.blox_set_my_display_name(text) to authenticated;

create or replace function public.blox_my_game_state()
returns jsonb
language plpgsql
security definer
set search_path = pg_catalog, public, auth
as $$
declare
  v_uid uuid := auth.uid();
  v_profile public.blox_profiles%rowtype;
  v_state public.blox_game_state%rowtype;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
  perform public.blox_register_me();
  insert into public.blox_game_state(account_uuid) values(v_uid) on conflict(account_uuid) do nothing;
  select * into v_profile from public.blox_profiles where account_uuid=v_uid;
  select * into v_state from public.blox_game_state where account_uuid=v_uid;
  return jsonb_build_object(
    'account_uuid',v_uid,'blox_id',v_profile.blox_id,'display_name',v_profile.display_name,
    'verified',v_profile.verified,'is_founder',false,
    'bloxcoin',v_state.bloxcoin,'bloxdima',v_state.bloxdima,'fichas',v_state.fichas,
    'cubefrag',v_state.cubefrag,'magiccube',v_state.magiccube,
    'rank_points',v_state.rank_points,'rank_season',v_state.rank_season,
    'level',v_state.level,'xp',v_state.xp,'inventory',v_state.inventory,
    'emote_inventory',v_state.emote_inventory,'equipped',v_state.equipped,
    'inventory_migrated',true
  );
end;
$$;
revoke all on function public.blox_my_game_state() from public, anon;
grant execute on function public.blox_my_game_state() to authenticated;

commit;

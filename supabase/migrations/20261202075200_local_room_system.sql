-- LOCAL-ONLY room/matchmaking API for V9. It creates lobbies and pairs authenticated players.
-- It does not attest combat outcomes or grant rank/XP/currency; broadcasts are untrusted.
begin;
do $$
begin
  if to_regprocedure('extensions.crypt(text,text)') is null or to_regprocedure('extensions.gen_salt(text,integer)') is null then
    execute 'create extension if not exists pgcrypto with schema extensions';
  end if;
end;
$$;

create table public.blox_match_rooms (
  room_id text primary key check (room_id ~ '^[0-9]{9}$'),
  host_id uuid not null references auth.users(id) on delete cascade,
  mode text not null check (mode in ('solo','duo')),
  status text not null default 'waiting' check (status in ('waiting','playing','finished')),
  rounds smallint not null default 5 check (rounds between 1 and 15),
  room_name text not null default 'SALA' check (char_length(room_name) between 1 and 32),
  password_hash text,
  allow_spectators boolean not null default true,
  capacity smallint not null default 4 check (capacity between 2 and 4),
  game_start jsonb check (game_start is null or jsonb_typeof(game_start)='object'),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  started_at timestamptz,
  finished_at timestamptz
);
alter table public.blox_match_rooms enable row level security;
revoke all on public.blox_match_rooms from public,anon,authenticated;

create table public.blox_match_members (
  room_id text not null references public.blox_match_rooms(room_id) on delete cascade,
  account_uuid uuid not null references auth.users(id) on delete cascade,
  player_name text not null check (char_length(player_name) between 1 and 32),
  team smallint not null check (team between 1 and 2),
  slot smallint,
  is_spectator boolean not null default false,
  is_ready boolean not null default false,
  created_at timestamptz not null default now(),
  primary key(room_id,account_uuid),
  check ((is_spectator and slot is null) or (not is_spectator and slot between 0 and 3))
);
alter table public.blox_match_members enable row level security;
revoke all on public.blox_match_members from public,anon,authenticated;
create unique index blox_match_members_slot_unique on public.blox_match_members(room_id,slot) where not is_spectator;
create index blox_rooms_public_waiting_idx on public.blox_match_rooms(mode,created_at desc) where status='waiting' and password_hash is null;

create or replace function public.blox_room_payload_v2(p_room_id text)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare v_room public.blox_match_rooms%rowtype; v_slots jsonb; v_specs jsonb; v_host text; v_is_member boolean;
begin
  select * into v_room from public.blox_match_rooms where room_id=p_room_id;
  if not found then return null; end if;
  select exists(select 1 from public.blox_match_members where room_id=p_room_id and account_uuid=auth.uid()) into v_is_member;
  select p.blox_id into v_host from public.blox_profiles p where p.account_uuid=v_room.host_id;
  select coalesce(jsonb_agg(
      case when m.account_uuid is null then 'null'::jsonb
      else jsonb_build_object('id',p.blox_id,'n',m.player_name,'rd',m.is_ready,'slot',m.slot,'team',m.team) end
      order by slots.slot), '[]'::jsonb)
    into v_slots
    from generate_series(0, v_room.capacity-1) as slots(slot)
    left join public.blox_match_members m on m.room_id=p_room_id and m.slot=slots.slot and not m.is_spectator
    left join public.blox_profiles p on p.account_uuid=m.account_uuid;
  select coalesce(jsonb_object_agg(p.blox_id,jsonb_build_object('id',p.blox_id,'n',m.player_name)), '{}'::jsonb)
    into v_specs from public.blox_match_members m join public.blox_profiles p on p.account_uuid=m.account_uuid
    where m.room_id=p_room_id and m.is_spectator;
  return jsonb_build_object(
    'id',v_room.room_id,'h',coalesce(v_host,''),'m',v_room.mode,'r',v_room.rounds,
    'n',v_room.room_name,'v',(v_room.password_hash is not null),'g',v_room.allow_spectators,
    's',case when v_room.password_hash is not null and not v_is_member then '[]'::jsonb else v_slots end,
    'sp',case when v_room.password_hash is not null and not v_is_member then '{}'::jsonb else v_specs end,
    'go',case when v_room.password_hash is not null and not v_is_member then null else v_room.game_start end,
    'status',v_room.status,'capacity',v_room.capacity,'membersOnly',v_is_member
  );
end;
$$;
revoke all on function public.blox_room_payload_v2(text) from public, anon, authenticated;

create or replace function public.blox_room_state_v2(p_room_id text)
returns jsonb language sql stable security definer set search_path = ''
as $$ select public.blox_room_payload_v2(p_room_id); $$;
revoke all on function public.blox_room_state_v2(text) from public, anon;
grant execute on function public.blox_room_state_v2(text) to authenticated;

create or replace function public.blox_list_rooms_v2(p_mode text default null, p_limit integer default 40)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare v_result jsonb;
begin
  if auth.uid() is null then raise exception 'not_authenticated'; end if;
  if p_mode is not null and p_mode not in ('solo','duo') then raise exception 'invalid_mode'; end if;
  select coalesce(jsonb_agg(public.blox_room_payload_v2(r.room_id) order by r.created_at desc), '[]'::jsonb)
    into v_result from (
      select room_id,created_at from public.blox_match_rooms
      where status='waiting' and password_hash is null and (p_mode is null or mode=p_mode)
      order by created_at desc limit greatest(1,least(coalesce(p_limit,40),100))
    ) r;
  return v_result;
end;
$$;
revoke all on function public.blox_list_rooms_v2(text,integer) from public, anon;
grant execute on function public.blox_list_rooms_v2(text,integer) to authenticated;

create or replace function public.blox_create_room_v2(p_mode text, p_rounds integer default 5, p_name text default 'SALA', p_password text default null, p_allow_spectators boolean default true)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_uid uuid := auth.uid(); v_id text; v_name text; v_public_name text; v_rows integer; v_room public.blox_match_rooms%rowtype;
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;
  if p_mode not in ('solo','duo') then raise exception 'invalid_mode'; end if;
  if p_rounds is null or p_rounds < 1 or p_rounds > 15 then raise exception 'invalid_rounds'; end if;
  if p_password is not null and char_length(p_password)>12 then raise exception 'invalid_password'; end if;
  select coalesce(nullif(p.display_name,''),'JOGADOR'),p.blox_id into v_public_name,v_name from public.blox_profiles p where p.account_uuid=v_uid;
  if v_name is null then raise exception 'profile_not_registered'; end if;
  loop
    v_id := lpad((100000000 + floor(random()*900000000)::bigint)::text,9,'0');
    insert into public.blox_match_rooms(room_id,host_id,mode,rounds,room_name,password_hash,allow_spectators)
      values(v_id,v_uid,p_mode,p_rounds,left(coalesce(nullif(trim(p_name),''),'SALA'),32),
        case when coalesce(trim(p_password),'')='' then null else extensions.crypt(trim(p_password),extensions.gen_salt('bf',8)) end,
        coalesce(p_allow_spectators,true)) on conflict (room_id) do nothing;
    get diagnostics v_rows = row_count;
    exit when v_rows=1;
  end loop;
  insert into public.blox_match_members(room_id,account_uuid,player_name,team,slot,is_spectator,is_ready)
    values(v_id,v_uid,left(v_public_name,32),1,0,false,true);
  return public.blox_room_payload_v2(v_id);
end;
$$;
revoke all on function public.blox_create_room_v2(text,integer,text,text,boolean) from public, anon;
grant execute on function public.blox_create_room_v2(text,integer,text,text,boolean) to authenticated;

create or replace function public.blox_join_room_v2(p_room_id text, p_password text default null, p_spectator boolean default false)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_uid uuid := auth.uid(); v_room public.blox_match_rooms%rowtype; v_name text; v_public_name text; v_count integer; v_slot integer; v_team smallint;
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;
  if p_room_id !~ '^[0-9]{9}$' then raise exception 'invalid_room_id'; end if;
  select * into v_room from public.blox_match_rooms where room_id=p_room_id for update;
  if not found then raise exception 'room_unavailable'; end if;
  if exists(select 1 from public.blox_match_members where room_id=p_room_id and account_uuid=v_uid) then return public.blox_room_payload_v2(p_room_id); end if;
  if v_room.password_hash is not null and extensions.crypt(coalesce(p_password,''),v_room.password_hash)<>v_room.password_hash then raise exception 'wrong_password'; end if;
  select count(*) into v_count from public.blox_match_members where room_id=p_room_id and not is_spectator;
  if p_spectator then
    if not v_room.allow_spectators then raise exception 'spectators_disabled'; end if;
    if v_room.status not in ('waiting','playing') then raise exception 'room_unavailable'; end if;
    if (select count(*) from public.blox_match_members where room_id=p_room_id and is_spectator)>=30 then raise exception 'spectators_full'; end if;
  else
    if v_room.status<>'waiting' then raise exception 'room_started'; end if;
    if v_count>=v_room.capacity then raise exception 'room_full'; end if;
  end if;
  select coalesce(nullif(p.display_name,''),'JOGADOR'),p.blox_id into v_public_name,v_name from public.blox_profiles p where p.account_uuid=v_uid;
  if v_name is null then raise exception 'profile_not_registered'; end if;
  if p_spectator then
    insert into public.blox_match_members(room_id,account_uuid,player_name,team,slot,is_spectator,is_ready)
      values(p_room_id,v_uid,left(v_public_name,32),1,null,true,false);
  else
    select s into v_slot from generate_series(0,v_room.capacity-1) s
      where not exists(select 1 from public.blox_match_members m where m.room_id=p_room_id and m.slot=s and not m.is_spectator)
      order by s limit 1;
    v_team:=case when v_room.mode='solo' then 2 when v_slot<2 then 1 else 2 end;
    insert into public.blox_match_members(room_id,account_uuid,player_name,team,slot,is_spectator,is_ready)
      values(p_room_id,v_uid,left(v_public_name,32),v_team,v_slot,false,false);
  end if;
  update public.blox_match_rooms set updated_at=now() where room_id=p_room_id;
  return public.blox_room_payload_v2(p_room_id);
end;
$$;
revoke all on function public.blox_join_room_v2(text,text,boolean) from public, anon;
grant execute on function public.blox_join_room_v2(text,text,boolean) to authenticated;

create or replace function public.blox_room_ready_v2(p_room_id text, p_ready boolean)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_uid uuid := auth.uid();
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;
  if not exists(select 1 from public.blox_match_rooms where room_id=p_room_id and status='waiting') then raise exception 'room_unavailable'; end if;
  update public.blox_match_members set is_ready=coalesce(p_ready,false)
    where room_id=p_room_id and account_uuid=v_uid and not is_spectator;
  if not found then raise exception 'not_a_player'; end if;
  update public.blox_match_rooms set updated_at=now() where room_id=p_room_id;
  return public.blox_room_payload_v2(p_room_id);
end;
$$;
revoke all on function public.blox_room_ready_v2(text,boolean) from public, anon;
grant execute on function public.blox_room_ready_v2(text,boolean) to authenticated;

create or replace function public.blox_room_move_v2(p_room_id text, p_slot integer)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_uid uuid := auth.uid(); v_room public.blox_match_rooms%rowtype; v_team smallint;
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;
  select * into v_room from public.blox_match_rooms where room_id=p_room_id for update;
  if not found or v_room.status<>'waiting' then raise exception 'room_unavailable'; end if;
  if p_slot<0 or p_slot>=v_room.capacity then raise exception 'invalid_slot'; end if;
  if exists(select 1 from public.blox_match_members where room_id=p_room_id and slot=p_slot and not is_spectator and account_uuid<>v_uid) then raise exception 'slot_occupied'; end if;
  update public.blox_match_members set slot=p_slot,team=case when v_room.mode='solo' then 2 when p_slot<2 then 1 else 2 end,is_ready=false
    where room_id=p_room_id and account_uuid=v_uid and not is_spectator;
  if not found then raise exception 'not_a_player'; end if;
  update public.blox_match_rooms set updated_at=now() where room_id=p_room_id;
  return public.blox_room_payload_v2(p_room_id);
end;
$$;
revoke all on function public.blox_room_move_v2(text,integer) from public, anon;
grant execute on function public.blox_room_move_v2(text,integer) to authenticated;

create or replace function public.blox_start_room_v2(p_room_id text)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_uid uuid := auth.uid(); v_room public.blox_match_rooms%rowtype; v_count integer; v_roster jsonb; v_mid text; v_game jsonb;
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;
  select * into v_room from public.blox_match_rooms where room_id=p_room_id for update;
  if not found or v_room.status<>'waiting' then raise exception 'room_unavailable'; end if;
  if v_room.host_id<>v_uid then raise exception 'host_only'; end if;
  select count(*) into v_count from public.blox_match_members where room_id=p_room_id and not is_spectator;
  if v_count<2 then raise exception 'not_enough_players'; end if;
  if exists(select 1 from public.blox_match_members where room_id=p_room_id and not is_spectator and account_uuid<>v_uid and not is_ready) then raise exception 'players_not_ready'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',p.blox_id,'n',m.player_name,'slot',m.slot,'team',m.team) order by m.slot),'[]'::jsonb)
    into v_roster from public.blox_match_members m join public.blox_profiles p on p.account_uuid=m.account_uuid where m.room_id=p_room_id and not m.is_spectator;
  v_mid:=replace(gen_random_uuid()::text,'-','');
  v_game:=jsonb_build_object('mid',v_mid,'t',floor(extract(epoch from clock_timestamp())*1000)::bigint,'ro',v_roster,'host',v_room.host_id);
  update public.blox_match_rooms set status='playing',game_start=v_game,started_at=now(),updated_at=now() where room_id=p_room_id;
  return public.blox_room_payload_v2(p_room_id);
end;
$$;
revoke all on function public.blox_start_room_v2(text) from public, anon;
grant execute on function public.blox_start_room_v2(text) to authenticated;

create or replace function public.blox_leave_room_v2(p_room_id text)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_uid uuid:=auth.uid(); v_host uuid;
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;
  select host_id into v_host from public.blox_match_rooms where room_id=p_room_id for update;
  if v_host is null then return jsonb_build_object('left',false); end if;
  if v_host=v_uid then
    delete from public.blox_match_rooms where room_id=p_room_id;
    return jsonb_build_object('left',true,'closed',true);
  end if;
  delete from public.blox_match_members where room_id=p_room_id and account_uuid=v_uid;
  update public.blox_match_rooms set updated_at=now() where room_id=p_room_id;
  return jsonb_build_object('left',true,'closed',false);
end;
$$;
revoke all on function public.blox_leave_room_v2(text) from public, anon;
grant execute on function public.blox_leave_room_v2(text) to authenticated;

create or replace function public.blox_room_check_member_v2(p_room_id text)
returns boolean language sql stable security definer set search_path = ''
as $$ select exists(select 1 from public.blox_match_members where room_id=p_room_id and account_uuid=auth.uid()); $$;
revoke all on function public.blox_room_check_member_v2(text) from public, anon;
grant execute on function public.blox_room_check_member_v2(text) to authenticated;

do $$
begin
  if to_regclass('realtime.messages') is not null and to_regprocedure('realtime.topic()') is not null then
    execute 'drop policy if exists blox_room_realtime_member_receive on realtime.messages';
    execute 'drop policy if exists blox_room_realtime_member_send on realtime.messages';
    execute $policy$create policy blox_room_realtime_member_receive on realtime.messages
      for select to authenticated using (extension='broadcast' and public.blox_room_check_member_v2(split_part(realtime.topic(),':',2)))$policy$;
    execute $policy$create policy blox_room_realtime_member_send on realtime.messages
      for insert to authenticated with check (extension='broadcast' and public.blox_room_check_member_v2(split_part(realtime.topic(),':',2)))$policy$;
  end if;
end;
$$;


create table if not exists public.blox_match_queue_solo (
  account_uuid uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  matched_room_id text references public.blox_match_rooms(room_id) on delete set null
);
alter table public.blox_match_queue_solo enable row level security;
revoke all on public.blox_match_queue_solo from public, anon, authenticated;
create index if not exists blox_match_queue_solo_waiting_idx on public.blox_match_queue_solo(created_at) where matched_room_id is null;

create or replace function public.blox_queue_solo_v2()
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare v_uid uuid:=auth.uid(); v_other uuid; v_room text; v_host_id uuid; v_host_blox text; v_guest_blox text; v_host_name text; v_guest_name text; v_roster jsonb; v_game jsonb; v_rows integer; v_existing text;
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;
  if not exists(select 1 from public.blox_profiles where account_uuid=v_uid) then raise exception 'profile_not_registered'; end if;
  perform pg_advisory_xact_lock(hashtextextended('bloxfire:solo-matchmaking',0));
  select matched_room_id into v_existing from public.blox_match_queue_solo where account_uuid=v_uid and matched_room_id is not null;
  if v_existing is not null and exists(select 1 from public.blox_match_rooms where room_id=v_existing and status='playing') then
    return public.blox_room_payload_v2(v_existing);
  end if;
  delete from public.blox_match_queue_solo where account_uuid=v_uid;
  delete from public.blox_match_queue_solo q where q.matched_room_id is null and q.created_at<now()-interval '90 seconds';
  select q.account_uuid into v_other from public.blox_match_queue_solo q where q.account_uuid<>v_uid and q.matched_room_id is null order by q.created_at asc limit 1 for update skip locked;
  if v_other is null then insert into public.blox_match_queue_solo(account_uuid) values(v_uid); return null; end if;
  v_host_id:=v_other;
  select blox_id,coalesce(nullif(display_name,''),'JOGADOR') into v_host_blox,v_host_name from public.blox_profiles where account_uuid=v_host_id;
  select blox_id,coalesce(nullif(display_name,''),'JOGADOR') into v_guest_blox,v_guest_name from public.blox_profiles where account_uuid=v_uid;
  loop
    v_room:=lpad((100000000+floor(random()*900000000)::bigint)::text,9,'0');
    insert into public.blox_match_rooms(room_id,host_id,mode,status,rounds,room_name,allow_spectators) values(v_room,v_host_id,'solo','playing',5,'GLADIADORES · MATCH',true) on conflict(room_id) do nothing;
    get diagnostics v_rows=row_count; exit when v_rows=1;
  end loop;
  insert into public.blox_match_members(room_id,account_uuid,player_name,team,slot,is_spectator,is_ready)
    values(v_room,v_host_id,left(v_host_name,32),1,0,false,true),(v_room,v_uid,left(v_guest_name,32),2,1,false,true);
  select jsonb_agg(jsonb_build_object('id',p.blox_id,'n',m.player_name,'slot',m.slot,'team',m.team) order by m.slot) into v_roster from public.blox_match_members m join public.blox_profiles p on p.account_uuid=m.account_uuid where m.room_id=v_room and not m.is_spectator;
  v_game:=jsonb_build_object('mid',replace(gen_random_uuid()::text,'-',''),'t',floor(extract(epoch from clock_timestamp())*1000)::bigint,'ro',v_roster,'host',v_host_id);
  update public.blox_match_rooms set game_start=v_game,started_at=now(),updated_at=now() where room_id=v_room;
  update public.blox_match_queue_solo set matched_room_id=v_room where account_uuid=v_host_id;
  insert into public.blox_match_queue_solo(account_uuid,matched_room_id) values(v_uid,v_room) on conflict(account_uuid) do update set matched_room_id=excluded.matched_room_id,created_at=now();
  return public.blox_room_payload_v2(v_room);
end;
$$;
revoke all on function public.blox_queue_solo_v2() from public, anon;
grant execute on function public.blox_queue_solo_v2() to authenticated;

create or replace function public.blox_cancel_queue_solo_v2()
returns boolean language sql security definer set search_path = ''
as $$
  delete from public.blox_match_queue_solo where account_uuid=auth.uid();
  select true;
$$;
revoke all on function public.blox_cancel_queue_solo_v2() from public, anon;
grant execute on function public.blox_cancel_queue_solo_v2() to authenticated;
create or replace function public.blox_finish_room_v2(p_room_id text)
returns boolean language plpgsql security definer set search_path = ''
as $$
declare v_uid uuid:=auth.uid();
begin
  if v_uid is null then raise exception 'not_authenticated'; end if;
  if not exists(select 1 from public.blox_match_members where room_id=p_room_id and account_uuid=v_uid) then return false; end if;
  update public.blox_match_rooms set status='finished',finished_at=coalesce(finished_at,now()),updated_at=now() where room_id=p_room_id and status='playing';
  delete from public.blox_match_queue_solo where matched_room_id=p_room_id;
  return true;
end;
$$;
revoke all on function public.blox_finish_room_v2(text) from public,anon;
grant execute on function public.blox_finish_room_v2(text) to authenticated;


commit;

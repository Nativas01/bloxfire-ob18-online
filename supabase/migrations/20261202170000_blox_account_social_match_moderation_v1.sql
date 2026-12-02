-- Additive account-owned social, match-history, and moderation records for BLOX FIRE.
-- No existing player balances, inventories, or profiles are rewritten by this migration.

create table if not exists public.blox_friendships (
  user_low uuid not null references auth.users(id) on delete cascade,
  user_high uuid not null references auth.users(id) on delete cascade,
  requested_by uuid not null references auth.users(id) on delete cascade,
  status text not null check (status in ('pending','accepted','declined')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_low,user_high),
  check (user_low < user_high),
  check (requested_by = user_low or requested_by = user_high),
  check (user_low <> user_high)
);
create index if not exists blox_friendships_incoming_idx on public.blox_friendships(user_high,status,updated_at desc);
create index if not exists blox_friendships_outgoing_idx on public.blox_friendships(user_low,status,updated_at desc);
alter table public.blox_friendships enable row level security;
revoke all on public.blox_friendships from public, anon, authenticated;

create table if not exists public.blox_match_results (
  match_id text primary key check (length(match_id) between 8 and 128),
  mode text not null check (length(mode) between 1 and 40),
  completed_at timestamptz not null,
  source_event_id uuid not null unique,
  created_at timestamptz not null default now()
);
create table if not exists public.blox_match_result_players (
  match_id text not null references public.blox_match_results(match_id) on delete cascade,
  account_uuid uuid not null references auth.users(id) on delete cascade,
  outcome text not null check (outcome in ('win','loss','draw','unknown')),
  kills integer not null default 0 check (kills between 0 and 10000),
  deaths integer not null default 0 check (deaths between 0 and 10000),
  score integer not null default 0 check (score between -1000000 and 1000000),
  primary key (match_id,account_uuid)
);
create index if not exists blox_match_result_players_account_idx on public.blox_match_result_players(account_uuid,match_id);
alter table public.blox_match_results enable row level security;
alter table public.blox_match_result_players enable row level security;
revoke all on public.blox_match_results from public, anon, authenticated;
revoke all on public.blox_match_result_players from public, anon, authenticated;

create table if not exists public.blox_account_restrictions (
  restriction_id uuid primary key default gen_random_uuid(),
  account_uuid uuid not null references auth.users(id) on delete cascade,
  restriction_type text not null check (restriction_type in ('ban','suspend','chat_restrict','matchmaking_restrict')),
  reason text not null check (length(reason) between 1 and 1000),
  starts_at timestamptz not null default now(),
  ends_at timestamptz,
  revoked_at timestamptz,
  created_by text not null,
  created_at timestamptz not null default now(),
  check (ends_at is null or ends_at > starts_at)
);
create index if not exists blox_account_restrictions_active_idx on public.blox_account_restrictions(account_uuid,starts_at,ends_at) where revoked_at is null;
alter table public.blox_account_restrictions enable row level security;
revoke all on public.blox_account_restrictions from public, anon, authenticated;

create or replace function public.blox_friend_request(p_blox_id text)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare
  v_uid uuid := auth.uid(); v_target uuid; v_low uuid; v_high uuid;
  v_row public.blox_friendships%rowtype;
begin
  if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_blox_id is null or p_blox_id !~ '^\d{8}$' then raise exception 'Invalid BLOX ID' using errcode='22023'; end if;
  select account_uuid into v_target from public.blox_profiles where blox_id=p_blox_id;
  if v_target is null then return jsonb_build_object('ok',false,'reason','player_not_found'); end if;
  if v_target=v_uid then return jsonb_build_object('ok',false,'reason','cannot_friend_self'); end if;
  v_low := least(v_uid,v_target); v_high := greatest(v_uid,v_target);
  insert into public.blox_friendships(user_low,user_high,requested_by,status)
  values(v_low,v_high,v_uid,'pending') on conflict(user_low,user_high) do nothing;
  select * into v_row from public.blox_friendships where user_low=v_low and user_high=v_high for update;
  if v_row.status='accepted' then return jsonb_build_object('ok',true,'status','accepted'); end if;
  if v_row.status='pending' then
    if v_row.requested_by=v_uid then return jsonb_build_object('ok',true,'status','pending'); end if;
    update public.blox_friendships set status='accepted',updated_at=now() where user_low=v_low and user_high=v_high;
    return jsonb_build_object('ok',true,'status','accepted');
  end if;
  update public.blox_friendships set requested_by=v_uid,status='pending',updated_at=now() where user_low=v_low and user_high=v_high;
  return jsonb_build_object('ok',true,'status','pending');
end;
$function$;

create or replace function public.blox_friend_respond(p_blox_id text,p_accept boolean)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare v_uid uuid:=auth.uid(); v_target uuid; v_low uuid; v_high uuid; v_status text;
begin
  if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_blox_id is null or p_blox_id !~ '^\d{8}$' then raise exception 'Invalid BLOX ID' using errcode='22023'; end if;
  select account_uuid into v_target from public.blox_profiles where blox_id=p_blox_id;
  if v_target is null or v_target=v_uid then return jsonb_build_object('ok',false,'reason','request_not_found'); end if;
  v_low:=least(v_uid,v_target); v_high:=greatest(v_uid,v_target);
  v_status:=case when coalesce(p_accept,false) then 'accepted' else 'declined' end;
  update public.blox_friendships set status=v_status,updated_at=now()
    where user_low=v_low and user_high=v_high and status='pending' and requested_by<>v_uid;
  if not found then return jsonb_build_object('ok',false,'reason','request_not_found'); end if;
  return jsonb_build_object('ok',true,'status',v_status);
end;
$function$;

create or replace function public.blox_friend_remove(p_blox_id text)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare v_uid uuid:=auth.uid(); v_target uuid;
begin
  if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
  if p_blox_id is null or p_blox_id !~ '^\d{8}$' then raise exception 'Invalid BLOX ID' using errcode='22023'; end if;
  select account_uuid into v_target from public.blox_profiles where blox_id=p_blox_id;
  if v_target is null or v_target=v_uid then return jsonb_build_object('ok',false,'reason','friend_not_found'); end if;
  delete from public.blox_friendships where user_low=least(v_uid,v_target) and user_high=greatest(v_uid,v_target);
  return jsonb_build_object('ok',true,'removed',found);
end;
$function$;

create or replace function public.blox_my_friends()
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
declare v_uid uuid:=auth.uid(); v_result jsonb;
begin
  if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('blox_id',p.blox_id,'display_name',p.display_name,'verified',p.verified) order by p.display_name),'[]'::jsonb)
    into v_result from public.blox_friendships f
    join public.blox_profiles p on p.account_uuid=case when f.user_low=v_uid then f.user_high else f.user_low end
    where f.status='accepted' and (f.user_low=v_uid or f.user_high=v_uid);
  return v_result;
end;
$function$;

create or replace function public.blox_my_friend_requests()
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
declare v_uid uuid:=auth.uid(); v_result jsonb;
begin
  if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('direction',case when f.requested_by=v_uid then 'outgoing' else 'incoming' end,'blox_id',p.blox_id,'display_name',p.display_name,'verified',p.verified,'created_at',f.created_at) order by f.created_at),'[]'::jsonb)
    into v_result from public.blox_friendships f
    join public.blox_profiles p on p.account_uuid=case when f.requested_by=v_uid then case when f.user_low=v_uid then f.user_high else f.user_low end else f.requested_by end
    where f.status='pending' and (f.user_low=v_uid or f.user_high=v_uid);
  return v_result;
end;
$function$;

create or replace function public.blox_my_match_history(p_limit integer default 50)
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
declare v_uid uuid:=auth.uid(); v_result jsonb;
begin
  if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('match_id',r.match_id,'mode',r.mode,'completed_at',r.completed_at,'outcome',p.outcome,'kills',p.kills,'deaths',p.deaths,'score',p.score) order by r.completed_at desc),'[]'::jsonb)
    into v_result from (select * from public.blox_match_result_players where account_uuid=v_uid order by match_id desc limit greatest(1,least(coalesce(p_limit,50),100))) p
    join public.blox_match_results r using(match_id);
  return v_result;
end;
$function$;

create or replace function public.blox_record_match_result_v1(p_match_id text,p_mode text,p_completed_at timestamptz,p_source_event_id uuid,p_players jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare v_role text:=coalesce(auth.jwt()->>'role',''); v_app_role text:=coalesce(auth.jwt()->'app_metadata'->>'blox_role',''); v_count integer; v_inserted integer;
begin
  if v_role<>'service_role' and v_app_role not in ('admin','match_server') then raise exception 'Trusted match server required' using errcode='42501'; end if;
  if p_match_id is null or length(p_match_id)<8 or length(p_match_id)>128 or p_mode is null or length(p_mode)>40 or p_completed_at is null or p_source_event_id is null or jsonb_typeof(p_players)<>'array' then raise exception 'Invalid match payload' using errcode='22023'; end if;
  v_count:=jsonb_array_length(p_players);
  if v_count<2 or v_count>100 then raise exception 'Invalid participant count' using errcode='22023'; end if;
  if exists(select 1 from jsonb_array_elements(p_players) as e(x) where coalesce(x->>'blox_id','') !~ '^\d{8}$' or coalesce(x->>'outcome','') not in ('win','loss','draw','unknown') or coalesce(x->>'kills','0') !~ '^\d{1,5}$' or coalesce(x->>'deaths','0') !~ '^\d{1,5}$' or coalesce(x->>'score','0') !~ '^-?\d{1,7}$') then raise exception 'Invalid participant data' using errcode='22023'; end if;
  if (select count(distinct x->>'blox_id') from jsonb_array_elements(p_players) as e(x))<>v_count then raise exception 'Duplicate participant' using errcode='22023'; end if;
  insert into public.blox_match_results(match_id,mode,completed_at,source_event_id) values(p_match_id,p_mode,p_completed_at,p_source_event_id) on conflict do nothing;
  if not found then return jsonb_build_object('ok',true,'duplicate',true); end if;
  insert into public.blox_match_result_players(match_id,account_uuid,outcome,kills,deaths,score)
  select p_match_id,prof.account_uuid,x->>'outcome',least(10000,greatest(0,coalesce((x->>'kills')::integer,0))),least(10000,greatest(0,coalesce((x->>'deaths')::integer,0))),least(1000000,greatest(-1000000,coalesce((x->>'score')::integer,0)))
  from jsonb_array_elements(p_players) as e(x) join public.blox_profiles prof on prof.blox_id=x->>'blox_id';
  get diagnostics v_inserted=row_count;
  if v_inserted<>v_count then raise exception 'Unknown participant BLOX ID' using errcode='22023'; end if;
  return jsonb_build_object('ok',true,'duplicate',false,'participants',v_inserted);
end;
$function$;

create or replace function public.blox_moderate_player_v1(p_blox_id text,p_type text,p_reason text,p_starts_at timestamptz,p_ends_at timestamptz)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare v_role text:=coalesce(auth.jwt()->>'role',''); v_app_role text:=coalesce(auth.jwt()->'app_metadata'->>'blox_role',''); v_target uuid; v_id uuid;
begin
  if v_role<>'service_role' and v_app_role not in ('admin','moderator') then raise exception 'Trusted moderator required' using errcode='42501'; end if;
  if p_blox_id is null or p_blox_id !~ '^\d{8}$' or p_type not in ('ban','suspend','chat_restrict','matchmaking_restrict') or p_reason is null or length(p_reason)<1 or length(p_reason)>1000 or (p_ends_at is not null and p_ends_at<=coalesce(p_starts_at,now())) then raise exception 'Invalid restriction' using errcode='22023'; end if;
  select account_uuid into v_target from public.blox_profiles where blox_id=p_blox_id;
  if v_target is null then raise exception 'Player not found' using errcode='P0002'; end if;
  insert into public.blox_account_restrictions(account_uuid,restriction_type,reason,starts_at,ends_at,created_by)
  values(v_target,p_type,p_reason,coalesce(p_starts_at,now()),p_ends_at,coalesce(auth.jwt()->'app_metadata'->>'blox_role',v_role)) returning restriction_id into v_id;
  return jsonb_build_object('ok',true,'restriction_id',v_id);
end;
$function$;

create or replace function public.blox_my_account_restrictions()
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
declare v_uid uuid:=auth.uid(); v_result jsonb;
begin
  if v_uid is null then raise exception 'Authentication required' using errcode='28000'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('type',restriction_type,'reason',reason,'starts_at',starts_at,'ends_at',ends_at) order by starts_at desc),'[]'::jsonb)
  into v_result from public.blox_account_restrictions where account_uuid=v_uid and revoked_at is null and starts_at<=now() and (ends_at is null or ends_at>now());
  return v_result;
end;
$function$;

revoke all on function public.blox_friend_request(text) from public,anon;
revoke all on function public.blox_friend_respond(text,boolean) from public,anon;
revoke all on function public.blox_friend_remove(text) from public,anon;
revoke all on function public.blox_my_friends() from public,anon;
revoke all on function public.blox_my_friend_requests() from public,anon;
revoke all on function public.blox_my_match_history(integer) from public,anon;
revoke all on function public.blox_record_match_result_v1(text,text,timestamptz,uuid,jsonb) from public,anon,authenticated;
revoke all on function public.blox_moderate_player_v1(text,text,text,timestamptz,timestamptz) from public,anon,authenticated;
revoke all on function public.blox_my_account_restrictions() from public,anon;
grant execute on function public.blox_friend_request(text) to authenticated;
grant execute on function public.blox_friend_respond(text,boolean) to authenticated;
grant execute on function public.blox_friend_remove(text) to authenticated;
grant execute on function public.blox_my_friends() to authenticated;
grant execute on function public.blox_my_friend_requests() to authenticated;
grant execute on function public.blox_my_match_history(integer) to authenticated;
grant execute on function public.blox_record_match_result_v1(text,text,timestamptz,uuid,jsonb) to service_role;
grant execute on function public.blox_moderate_player_v1(text,text,text,timestamptz,timestamptz) to service_role;
grant execute on function public.blox_my_account_restrictions() to authenticated;

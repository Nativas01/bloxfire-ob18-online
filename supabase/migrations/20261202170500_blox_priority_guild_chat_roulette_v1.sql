-- BLOX FIRE priority online flows: server-owned guilds, persistent chat and roulette free-spin state.
-- Additive only; does not rewrite player balances, inventory, mail or existing guild data.

create table if not exists public.blox_guilds (
  guild_id text primary key,
  name text not null,
  name_key text not null unique,
  slogan text not null,
  leader_uuid uuid not null references auth.users(id) on delete restrict,
  honor bigint not null default 0 check (honor >= 0),
  member_limit smallint not null default 20 check (member_limit between 2 and 100),
  requires_approval boolean not null default false,
  notice text not null default 'BEM-VINDOS À GUILDA! SEJAM ATIVOS E RESPEITEM TODOS OS MEMBROS.',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (length(name) between 3 and 12),
  check (length(slogan) between 3 and 20)
);
create table if not exists public.blox_guild_members (
  guild_id text not null references public.blox_guilds(guild_id) on delete cascade,
  account_uuid uuid not null references auth.users(id) on delete cascade,
  member_role text not null default 'member' check (member_role in ('leader','member')),
  joined_at timestamptz not null default now(),
  primary key(guild_id,account_uuid),
  unique(account_uuid)
);
create table if not exists public.blox_guild_join_requests (
  guild_id text not null references public.blox_guilds(guild_id) on delete cascade,
  account_uuid uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key(guild_id,account_uuid)
);
create table if not exists public.blox_persistent_chat (
  message_id bigint generated always as identity primary key,
  scope text not null check (scope in ('guild','room')),
  scope_id text not null,
  account_uuid uuid not null references auth.users(id) on delete cascade,
  body text not null check (length(body) between 1 and 280),
  created_at timestamptz not null default now()
);
create index if not exists blox_persistent_chat_channel_idx on public.blox_persistent_chat(scope,scope_id,message_id desc);
alter table public.blox_guilds enable row level security;
alter table public.blox_guild_members enable row level security;
alter table public.blox_guild_join_requests enable row level security;
alter table public.blox_persistent_chat enable row level security;
revoke all on public.blox_guilds,public.blox_guild_members,public.blox_guild_join_requests,public.blox_persistent_chat from public,anon,authenticated;

create or replace function public.blox_my_roulette_state_v1()
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
declare v_uid uuid:=auth.uid(); v_s boolean; v_d boolean;
begin
 if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
 select coalesce((cfg.config->>'free_once')::boolean,false) and not exists(
   select 1 from public.blox_game_operations o where o.account_uuid=v_uid and o.operation_kind='roulette_spin' and o.status='succeeded' and o.request_payload->>'roulette_key'='s' and o.result->'charged'->>'amount'='0'
 ) into v_s from public.blox_game_config cfg where cfg.config_key='v2:roulette:s' and cfg.is_active;
 select coalesce((cfg.config->>'free_once')::boolean,false) and not exists(
   select 1 from public.blox_game_operations o where o.account_uuid=v_uid and o.operation_kind='roulette_spin' and o.status='succeeded' and o.request_payload->>'roulette_key'='d' and o.result->'charged'->>'amount'='0'
 ) into v_d from public.blox_game_config cfg where cfg.config_key='v2:roulette:d' and cfg.is_active;
 return jsonb_build_object('s',coalesce(v_s,false),'d',coalesce(v_d,false));
end;
$function$;

create or replace function public.blox_create_guild_v1(p_name text,p_slogan text,p_cost_currency text,p_requires_approval boolean,p_request_id uuid)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare v_uid uuid:=auth.uid(); v_state public.blox_game_state%rowtype; v_old jsonb; v_name text; v_key text; v_id text; v_cost bigint; v_g public.blox_guilds%rowtype; v_result jsonb;
begin
 if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
 perform blox_private.require_permanent_account(v_uid);
 v_name:=upper(regexp_replace(trim(coalesce(p_name,'')),'\s+',' ','g')); v_key:=lower(v_name);
 if length(v_name) not between 3 and 12 or length(coalesce(trim(p_slogan),'')) not between 3 and 20 or p_cost_currency not in ('BLOXCOIN','BLOXDIMA') then raise exception 'invalid_guild_input' using errcode='22023'; end if;
 v_cost:=case when p_cost_currency='BLOXCOIN' then 5000 else 300 end;
 select * into v_state from public.blox_game_state where account_uuid=v_uid for update;
 if not found then raise exception 'game_state_missing' using errcode='P0002'; end if;
 v_old:=blox_private.start_operation(v_uid,p_request_id,'guild_create',jsonb_build_object('name',v_name,'slogan',trim(p_slogan),'currency',p_cost_currency,'requires_approval',coalesce(p_requires_approval,false)));
 if v_old is not null then return v_old; end if;
 if exists(select 1 from public.blox_guild_members where account_uuid=v_uid) then return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','already_in_guild')); end if;
 perform pg_advisory_xact_lock(hashtext(v_key));
 if exists(select 1 from public.blox_guilds where name_key=v_key) then return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','guild_name_taken')); end if;
 if blox_private.currency_balance(v_uid,p_cost_currency)<v_cost then return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','insufficient_funds')); end if;
 if not blox_private.change_currency(v_uid,p_cost_currency,-v_cost) then raise exception 'atomic_guild_debit_failed' using errcode='40001'; end if;
 v_id:='G'||substr(replace(gen_random_uuid()::text,'-',''),1,12);
 insert into public.blox_guilds(guild_id,name,name_key,slogan,leader_uuid,requires_approval) values(v_id,v_name,v_key,trim(p_slogan),v_uid,coalesce(p_requires_approval,false)) returning * into v_g;
 insert into public.blox_guild_members(guild_id,account_uuid,member_role) values(v_id,v_uid,'leader');
 v_result:=jsonb_build_object('ok',true,'guild',jsonb_build_object('id',v_g.guild_id,'n',v_g.name,'s',v_g.slogan,'lv',1,'h',v_g.honor,'m',1,'mx',v_g.member_limit,'ap',v_g.requires_approval,'leader',true),'charged',jsonb_build_object('currency',p_cost_currency,'amount',v_cost));
 return blox_private.finish_operation(v_uid,p_request_id,'succeeded',v_result);
end;
$function$;

create or replace function public.blox_list_guilds_v1()
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
declare v_uid uuid:=auth.uid(); v_result jsonb;
begin
 if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',g.guild_id,'n',g.name,'s',g.slogan,'lv',greatest(1,1+floor(g.honor/3000)::integer),'h',g.honor,'m',m.member_count,'mx',g.member_limit,'ap',g.requires_approval,'ld',coalesce(p.display_name,'JOGADOR')) order by g.honor desc,g.created_at),'[]'::jsonb)
 into v_result from public.blox_guilds g join (select guild_id,count(*)::integer member_count from public.blox_guild_members group by guild_id) m using(guild_id) join public.blox_profiles p on p.account_uuid=g.leader_uuid;
 return v_result;
end;
$function$;

create or replace function public.blox_my_guild_v1()
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
declare v_uid uuid:=auth.uid(); v_g public.blox_guilds%rowtype; v_role text; v_count integer; v_members jsonb;
begin
 if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
 select g.* into v_g from public.blox_guild_members m join public.blox_guilds g using(guild_id) where m.account_uuid=v_uid;
 select m.member_role into v_role from public.blox_guild_members m where m.account_uuid=v_uid;
 if v_g.guild_id is null then return null; end if;
 select count(*)::integer into v_count from public.blox_guild_members where guild_id=v_g.guild_id;
 select coalesce(jsonb_agg(jsonb_build_object('id',p.blox_id,'n',p.display_name,'role',m.member_role,'t',extract(epoch from m.joined_at)*1000) order by (m.member_role='leader') desc,m.joined_at),'[]'::jsonb)
 into v_members from public.blox_guild_members m join public.blox_profiles p on p.account_uuid=m.account_uuid where m.guild_id=v_g.guild_id;
 return jsonb_build_object('id',v_g.guild_id,'n',v_g.name,'s',v_g.slogan,'lv',greatest(1,1+floor(v_g.honor/3000)::integer),'h',v_g.honor,'m',v_count,'mx',v_g.member_limit,'ap',v_g.requires_approval,'ld',coalesce((select display_name from public.blox_profiles where account_uuid=v_g.leader_uuid),'JOGADOR'),'ldid',coalesce((select blox_id from public.blox_profiles where account_uuid=v_g.leader_uuid),''),'lead',v_role='leader','notice',v_g.notice,'members',v_members);
end;
$function$;

create or replace function public.blox_join_guild_v1(p_guild_id text)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare v_uid uuid:=auth.uid(); v_g public.blox_guilds%rowtype; v_count integer;
begin
 if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
 perform blox_private.require_permanent_account(v_uid);
 if exists(select 1 from public.blox_guild_members where account_uuid=v_uid) then return jsonb_build_object('ok',false,'reason','already_in_guild'); end if;
 select * into v_g from public.blox_guilds where guild_id=p_guild_id for update;
 if not found then return jsonb_build_object('ok',false,'reason','guild_not_found'); end if;
 select count(*)::integer into v_count from public.blox_guild_members where guild_id=p_guild_id;
 if v_count>=v_g.member_limit then return jsonb_build_object('ok',false,'reason','guild_full'); end if;
 if v_g.requires_approval then insert into public.blox_guild_join_requests(guild_id,account_uuid) values(p_guild_id,v_uid) on conflict do nothing; return jsonb_build_object('ok',true,'status','pending'); end if;
 insert into public.blox_guild_members(guild_id,account_uuid,member_role) values(p_guild_id,v_uid,'member');
 return jsonb_build_object('ok',true,'status','joined');
end;
$function$;

create or replace function public.blox_guild_requests_v1()
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
declare v_uid uuid:=auth.uid(); v_result jsonb;
begin
 if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('guild_id',r.guild_id,'blox_id',p.blox_id,'display_name',p.display_name,'created_at',r.created_at) order by r.created_at),'[]'::jsonb)
 into v_result from public.blox_guild_join_requests r join public.blox_guilds g using(guild_id) join public.blox_guild_members own on own.guild_id=g.guild_id and own.account_uuid=v_uid and own.member_role='leader' join public.blox_profiles p on p.account_uuid=r.account_uuid;
 return v_result;
end;
$function$;

create or replace function public.blox_guild_respond_v1(p_guild_id text,p_blox_id text,p_accept boolean)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare v_uid uuid:=auth.uid(); v_target uuid; v_g public.blox_guilds%rowtype; v_count integer;
begin
 if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
 select g.* into v_g from public.blox_guilds g join public.blox_guild_members m using(guild_id) where g.guild_id=p_guild_id and m.account_uuid=v_uid and m.member_role='leader' for update of g;
 if v_g.guild_id is null then return jsonb_build_object('ok',false,'reason','leader_required'); end if;
 select account_uuid into v_target from public.blox_profiles where blox_id=p_blox_id;
 if v_target is null or not exists(select 1 from public.blox_guild_join_requests where guild_id=p_guild_id and account_uuid=v_target) then return jsonb_build_object('ok',false,'reason','request_not_found'); end if;
 delete from public.blox_guild_join_requests where guild_id=p_guild_id and account_uuid=v_target;
 if coalesce(p_accept,false) then
   select count(*)::integer into v_count from public.blox_guild_members where guild_id=p_guild_id;
   if v_count>=v_g.member_limit then return jsonb_build_object('ok',false,'reason','guild_full'); end if;
   insert into public.blox_guild_members(guild_id,account_uuid,member_role) values(p_guild_id,v_target,'member') on conflict(account_uuid) do nothing;
   if not found then return jsonb_build_object('ok',false,'reason','player_already_in_guild'); end if;
   return jsonb_build_object('ok',true,'status','joined');
 end if;
 return jsonb_build_object('ok',true,'status','declined');
end;
$function$;

create or replace function public.blox_leave_guild_v1()
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare v_uid uuid:=auth.uid(); v_guild_id text; v_role text; v_next uuid;
begin
 if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
 select guild_id,member_role into v_guild_id,v_role from public.blox_guild_members where account_uuid=v_uid for update;
 if v_guild_id is null then return jsonb_build_object('ok',false,'reason','not_in_guild'); end if;
 if v_role='leader' then
   select account_uuid into v_next from public.blox_guild_members where guild_id=v_guild_id and account_uuid<>v_uid order by joined_at limit 1;
   if v_next is null then delete from public.blox_guilds where guild_id=v_guild_id;
   else update public.blox_guilds set leader_uuid=v_next,updated_at=now() where guild_id=v_guild_id; update public.blox_guild_members set member_role=case when account_uuid=v_next then 'leader' else 'member' end where guild_id=v_guild_id; end if;
 end if;
 delete from public.blox_guild_members where guild_id=v_guild_id and account_uuid=v_uid;
 return jsonb_build_object('ok',true,'guild_id',v_guild_id);
end;
$function$;

create or replace function public.blox_chat_send_v1(p_scope text,p_scope_id text,p_body text)
returns jsonb language plpgsql security definer set search_path = '' as $function$
declare v_uid uuid:=auth.uid(); v_body text; v_row public.blox_persistent_chat%rowtype; v_profile public.blox_profiles%rowtype;
begin
 if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
 v_body:=left(regexp_replace(coalesce(p_body,''),'[[:cntrl:]]',' ','g'),280);
 if p_scope not in ('guild','room') or p_scope_id is null or length(p_scope_id)>128 or length(trim(v_body))<1 then raise exception 'invalid_chat_message' using errcode='22023'; end if;
 if p_scope='guild' and not exists(select 1 from public.blox_guild_members where guild_id=p_scope_id and account_uuid=v_uid) then raise exception 'guild_membership_required' using errcode='42501'; end if;
 if p_scope='room' and not exists(select 1 from public.blox_match_members where room_id=p_scope_id and account_uuid=v_uid and not is_spectator) then raise exception 'room_membership_required' using errcode='42501'; end if;
 select * into v_profile from public.blox_profiles where account_uuid=v_uid;
 insert into public.blox_persistent_chat(scope,scope_id,account_uuid,body) values(p_scope,p_scope_id,v_uid,trim(v_body)) returning * into v_row;
 return jsonb_build_object('id',v_row.message_id,'account_uuid',v_uid,'blox_id',v_profile.blox_id,'name',v_profile.display_name,'body',v_row.body,'created_at',v_row.created_at);
end;
$function$;

create or replace function public.blox_chat_list_v1(p_scope text,p_scope_id text,p_limit integer default 60)
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
declare v_uid uuid:=auth.uid(); v_result jsonb;
begin
 if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
 if p_scope='guild' then
   if not exists(select 1 from public.blox_guild_members where guild_id=p_scope_id and account_uuid=v_uid) then raise exception 'guild_membership_required' using errcode='42501'; end if;
 elsif p_scope='room' then
   if not exists(select 1 from public.blox_match_members where room_id=p_scope_id and account_uuid=v_uid) then raise exception 'room_membership_required' using errcode='42501'; end if;
 else raise exception 'invalid_chat_scope' using errcode='22023'; end if;
 select coalesce(jsonb_agg(row_to_json(x)::jsonb order by x.message_id),'[]'::jsonb) into v_result from (
   select c.message_id,p.blox_id,p.display_name as name,c.body,c.created_at,c.account_uuid
   from public.blox_persistent_chat c join public.blox_profiles p on p.account_uuid=c.account_uuid
   where c.scope=p_scope and c.scope_id=p_scope_id order by c.message_id desc limit greatest(1,least(coalesce(p_limit,60),100))
 ) x;
 return v_result;
end;
$function$;

revoke all on function public.blox_my_roulette_state_v1() from public,anon;
revoke all on function public.blox_create_guild_v1(text,text,text,boolean,uuid) from public,anon;
revoke all on function public.blox_list_guilds_v1() from public,anon;
revoke all on function public.blox_my_guild_v1() from public,anon;
revoke all on function public.blox_join_guild_v1(text) from public,anon;
revoke all on function public.blox_guild_requests_v1() from public,anon;
revoke all on function public.blox_guild_respond_v1(text,text,boolean) from public,anon;
revoke all on function public.blox_leave_guild_v1() from public,anon;
revoke all on function public.blox_chat_send_v1(text,text,text) from public,anon;
revoke all on function public.blox_chat_list_v1(text,text,integer) from public,anon;
grant execute on function public.blox_my_roulette_state_v1() to authenticated;
grant execute on function public.blox_create_guild_v1(text,text,text,boolean,uuid) to authenticated;
grant execute on function public.blox_list_guilds_v1() to authenticated;
grant execute on function public.blox_my_guild_v1() to authenticated;
grant execute on function public.blox_join_guild_v1(text) to authenticated;
grant execute on function public.blox_guild_requests_v1() to authenticated;
grant execute on function public.blox_guild_respond_v1(text,text,boolean) to authenticated;
grant execute on function public.blox_leave_guild_v1() to authenticated;
grant execute on function public.blox_chat_send_v1(text,text,text) to authenticated;
grant execute on function public.blox_chat_list_v1(text,text,integer) to authenticated;

create or replace function public.blox_my_guild_requests_v1()
returns jsonb language plpgsql stable security definer set search_path = '' as $function$
declare v_uid uuid:=auth.uid(); v_result jsonb;
begin
 if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('guild_id',r.guild_id,'created_at',r.created_at) order by r.created_at),'[]'::jsonb)
 into v_result from public.blox_guild_join_requests r where r.account_uuid=v_uid;
 return v_result;
end;
$function$;
revoke all on function public.blox_my_guild_requests_v1() from public,anon;
grant execute on function public.blox_my_guild_requests_v1() to authenticated;

-- One-time test code: inserted once only; reapplying migration never resets its usage counter.
insert into public.blox_game_config(config_key,config,version,is_active) values ('v2:code:bloxtest42q9','{"uses":0,"max_uses":1,"reward":{"currencies":{"BLOXCOIN":1}}}'::jsonb,1,true) on conflict(config_key) do nothing;

-- Restrict the one-time test code to the founder account; all other codes remain unrestricted.
create or replace function public.blox_redeem_code_v2(p_code text, p_request_id uuid)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'pg_catalog','public','auth','blox_private'
as $function$
declare v_uid uuid:=auth.uid(); v_code text; v_old jsonb; v_state public.blox_game_state%rowtype;
        v_cfg jsonb; v_reward jsonb; v_missing jsonb; v_result jsonb;
        v_max bigint; v_used bigint;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
  perform blox_private.require_permanent_account(v_uid);
  v_code:=upper(regexp_replace(coalesce(p_code,''),'[^A-Za-z0-9]','','g'));
  if length(v_code)<4 or length(v_code)>32 then raise exception 'invalid_code_format' using errcode='22023'; end if;
  select * into v_state from public.blox_game_state where account_uuid=v_uid for update;
  if not found then raise exception 'game_state_missing' using errcode='P0002'; end if;
  v_old:=blox_private.start_operation(v_uid,p_request_id,'code_redeem',jsonb_build_object('code',v_code));
  if v_old is not null then return v_old; end if;
  if exists(select 1 from public.blox_game_operations op
      where op.account_uuid=v_uid and op.operation_kind='code_redeem' and op.status='succeeded'
        and op.request_payload->>'code'=v_code) then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','already_redeemed'));
  end if;
  select config into v_cfg from public.blox_game_config where config_key='v2:code:'||lower(v_code) and is_active for update;
  if v_cfg is null then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','invalid_code'));
  end if;
  if coalesce(v_cfg->>'allowed_blox_id','')<>'' and not exists(
      select 1 from public.blox_profiles p where p.account_uuid=v_uid and p.blox_id=v_cfg->>'allowed_blox_id'
  ) then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','not_eligible'));
  end if;
  v_reward:=v_cfg->'reward';
  v_missing:=blox_private.missing_reward(v_uid,v_reward);
  v_max:=nullif(v_cfg->>'max_uses','')::bigint;
  v_used:=coalesce(nullif(v_cfg->>'uses','')::bigint,0);
  if v_used<0 or (v_max is not null and (v_max<1 or v_used>=v_max)) then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','code_used'));
  end if;
  if jsonb_array_length(v_missing->'items')=0 and jsonb_array_length(v_missing->'emotes')=0
     and (select count(*) from jsonb_object_keys(v_missing->'currencies'))=0 and (select count(*) from jsonb_object_keys(v_missing->'pass'))=0 then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','already_owned'));
  end if;
  v_result:=blox_private.apply_reward(v_uid,v_reward);
update public.blox_game_config set config=jsonb_set(config,'{uses}',to_jsonb(v_used+1),true),updated_at=now()
   where config_key='v2:code:'||lower(v_code);
  return blox_private.finish_operation(v_uid,p_request_id,'succeeded',jsonb_build_object('ok',true,'code',v_code,'grant',v_result));
end;
$function$;
update public.blox_game_config set config=jsonb_set(config,'{allowed_blox_id}',to_jsonb('00000001'::text),true),updated_at=now()
where config_key='v2:code:bloxtest42q9' and is_active and coalesce((config->>'uses')::integer,0)=0;

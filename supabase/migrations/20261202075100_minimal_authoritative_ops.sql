-- Minimal local/dev implementation. Depends on the existing V9 public.blox_game_state
-- contract; in this directory only, migration 20261202075000 supplies a synthetic empty baseline.
-- No production data, shop prices, pass rewards, roulette odds or live config are seeded here.
begin;

alter table public.blox_game_state
  add column pass_state jsonb not null default '{}'::jsonb
  check (jsonb_typeof(pass_state) = 'object');

-- A single server-owned JSON configuration store avoids a separate catalog/reward/odds
-- table while keeping all economic decisions outside the untrusted browser client.
create table public.blox_game_config (
  config_key text primary key check (config_key ~ '^[a-z0-9][a-z0-9_.:-]{0,100}$'),
  config jsonb not null check (jsonb_typeof(config) = 'object'),
  version integer not null default 1 check (version > 0),
  is_active boolean not null default false,
  updated_at timestamptz not null default now()
);
alter table public.blox_game_config enable row level security;
revoke all on public.blox_game_config from public, anon, authenticated;

-- One append-only operation receipt provides idempotency and compact audit history
-- for purchases, Pass claims, roulette spins and equipment saves.
create table public.blox_game_operations (
  operation_id bigint generated always as identity primary key,
  account_uuid uuid not null references auth.users(id) on delete restrict,
  request_id uuid not null,
  operation_kind text not null check (operation_kind in ('purchase', 'pass_claim', 'roulette_spin', 'equipment_save', 'code_redeem')),
  request_payload jsonb not null check (jsonb_typeof(request_payload) = 'object'),
  status text not null check (status in ('pending', 'succeeded', 'rejected')),
  result jsonb,
  created_at timestamptz not null default now(),
  unique (account_uuid, request_id),
  check ((status = 'pending' and result is null) or (status <> 'pending' and result is not null))
);
alter table public.blox_game_operations enable row level security;
revoke all on public.blox_game_operations from public, anon, authenticated;
revoke all on sequence public.blox_game_operations_operation_id_seq from public, anon, authenticated;

create schema blox_private;
revoke all on schema blox_private from public, anon, authenticated;

create function blox_private.require_permanent_account(p_uid uuid)
returns void language plpgsql security definer
set search_path = pg_catalog, auth, blox_private
as $$
declare v_anonymous boolean;
begin
  if p_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
  select coalesce(is_anonymous,false) into v_anonymous from auth.users where id=p_uid;
  if not found then raise exception 'authentication_required' using errcode='28000'; end if;
  if v_anonymous then raise exception 'permanent_account_required' using errcode='42501'; end if;
end;
$$;

create function blox_private.start_operation(
  p_uid uuid, p_request_id uuid, p_kind text, p_payload jsonb
) returns jsonb
language plpgsql security definer
set search_path = pg_catalog, public, auth, blox_private
as $$
declare v_inserted integer; v_row public.blox_game_operations%rowtype;
begin
  if p_request_id is null then raise exception 'request_id_required' using errcode='22023'; end if;
  insert into public.blox_game_operations(account_uuid,request_id,operation_kind,request_payload,status)
  values(p_uid,p_request_id,p_kind,p_payload,'pending')
  on conflict(account_uuid,request_id) do nothing;
  get diagnostics v_inserted = row_count;
  if v_inserted = 1 then return null; end if;
  select * into v_row from public.blox_game_operations
   where account_uuid=p_uid and request_id=p_request_id for update;
  if v_row.operation_kind <> p_kind or v_row.request_payload <> p_payload then
    raise exception 'idempotency_key_reused_with_different_request' using errcode='22023';
  end if;
  if v_row.status = 'pending' then
    raise exception 'incomplete_operation_record' using errcode='55000';
  end if;
  return v_row.result;
end;
$$;

create function blox_private.finish_operation(
  p_uid uuid, p_request_id uuid, p_status text, p_result jsonb
) returns jsonb
language plpgsql security definer
set search_path = pg_catalog, public, auth, blox_private
as $$
begin
  update public.blox_game_operations
     set status=p_status,result=p_result
   where account_uuid=p_uid and request_id=p_request_id and status='pending';
  if not found then raise exception 'operation_receipt_missing' using errcode='55000'; end if;
  return p_result;
end;
$$;

create function blox_private.currency_balance(p_uid uuid, p_currency text)
returns bigint language plpgsql security definer
set search_path = pg_catalog, public, auth, blox_private
as $$
declare v_balance bigint;
begin
  select case p_currency
    when 'BLOXCOIN' then bloxcoin
    when 'BLOXDIMA' then bloxdima
    when 'FICHAS' then fichas
    when 'CUBEFRAG' then cubefrag::bigint
    when 'MAGICCUBE' then magiccube::bigint
    else null end
  into v_balance from public.blox_game_state where account_uuid=p_uid;
  return v_balance;
end;
$$;

create function blox_private.change_currency(p_uid uuid, p_currency text, p_delta bigint)
returns boolean language plpgsql security definer
set search_path = pg_catalog, public, auth, blox_private
as $$
begin
  if p_currency not in ('BLOXCOIN','BLOXDIMA','FICHAS','CUBEFRAG','MAGICCUBE') then return false; end if;
  if p_currency in ('CUBEFRAG','MAGICCUBE') and abs(p_delta) > 2147483647 then return false; end if;
  update public.blox_game_state set
    bloxcoin = bloxcoin + case when p_currency='BLOXCOIN' then p_delta else 0 end,
    bloxdima = bloxdima + case when p_currency='BLOXDIMA' then p_delta else 0 end,
    fichas = fichas + case when p_currency='FICHAS' then p_delta else 0 end,
    cubefrag = cubefrag + case when p_currency='CUBEFRAG' then p_delta::integer else 0 end,
    magiccube = magiccube + case when p_currency='MAGICCUBE' then p_delta::integer else 0 end,
    updated_at=now()
  where account_uuid=p_uid
    and case p_currency
      when 'BLOXCOIN' then bloxcoin + p_delta >= 0
      when 'BLOXDIMA' then bloxdima + p_delta >= 0
      when 'FICHAS' then fichas + p_delta >= 0
      when 'CUBEFRAG' then cubefrag::bigint + p_delta between 0 and 2147483647
      when 'MAGICCUBE' then magiccube::bigint + p_delta between 0 and 2147483647
      else false end;
  return found;
end;
$$;

create function blox_private.missing_reward(p_uid uuid, p_reward jsonb)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, blox_private
as $$
declare v_inv integer[]; v_ems text[]; v_items integer[] := '{}'; v_new_items integer[] := '{}';
        v_emotes text[] := '{}'; v_new_emotes text[] := '{}'; v_curr jsonb := '{}'::jsonb;
        v_x jsonb; v_id integer; v_emote text; v_currency text; v_amount bigint;
        v_pass jsonb; v_pass_xp integer; v_pass_season_key text; v_out jsonb;
begin
  if p_reward is null or jsonb_typeof(p_reward)<>'object'
     or exists (select 1 from jsonb_object_keys(p_reward) as t(key) where t.key not in ('items','emotes','currencies','pass')) then
    raise exception 'invalid_reward_shape' using errcode='22023';
  end if;
  if p_reward ? 'items' then
    if jsonb_typeof(p_reward->'items')<>'array' then raise exception 'invalid_reward_items' using errcode='22023'; end if;
    for v_x in select value from jsonb_array_elements(p_reward->'items') loop
      if jsonb_typeof(v_x)<>'number' or (v_x#>>'{}') !~ '^(0|[1-9][0-9]{0,6})$' then raise exception 'invalid_reward_item_id' using errcode='22023'; end if;
      v_id := (v_x#>>'{}')::integer;
      if not (v_id=any(v_items)) then v_items := array_append(v_items,v_id); end if;
    end loop;
  end if;
  if p_reward ? 'emotes' then
    if jsonb_typeof(p_reward->'emotes')<>'array' then raise exception 'invalid_reward_emotes' using errcode='22023'; end if;
    for v_x in select value from jsonb_array_elements(p_reward->'emotes') loop
      if jsonb_typeof(v_x)<>'string' then raise exception 'invalid_reward_emote_id' using errcode='22023'; end if;
      v_emote := v_x#>>'{}';
      if v_emote !~ '^[a-z][a-z0-9_]{0,31}$' then raise exception 'invalid_reward_emote_id' using errcode='22023'; end if;
      if not (v_emote=any(v_emotes)) then v_emotes := array_append(v_emotes,v_emote); end if;
    end loop;
  end if;
  if p_reward ? 'currencies' then
    if jsonb_typeof(p_reward->'currencies')<>'object' then raise exception 'invalid_reward_currencies' using errcode='22023'; end if;
    v_curr := p_reward->'currencies';
    for v_currency,v_x in select key,value from jsonb_each(v_curr) loop
      if v_currency not in ('BLOXCOIN','BLOXDIMA','FICHAS','CUBEFRAG','MAGICCUBE')
         or jsonb_typeof(v_x)<>'number' or (v_x#>>'{}') !~ '^[1-9][0-9]{0,12}$' then
        raise exception 'invalid_reward_currency' using errcode='22023';
      end if;
      v_amount := (v_x#>>'{}')::bigint;
      if v_currency in ('CUBEFRAG','MAGICCUBE') and v_amount>2147483647 then raise exception 'reward_amount_out_of_range' using errcode='22023'; end if;
    end loop;
  end if;
  if p_reward ? 'pass' then
    v_pass:=p_reward->'pass';
    if jsonb_typeof(v_pass)<>'object'
       or exists(select 1 from jsonb_object_keys(v_pass) as t(key) where t.key not in ('paid','xp_add','season_key')) then
      raise exception 'invalid_reward_pass' using errcode='22023';
    end if;
    if v_pass ? 'paid' and (jsonb_typeof(v_pass->'paid')<>'boolean' or v_pass->>'paid'<>'true') then
      raise exception 'invalid_reward_pass_paid' using errcode='22023';
    end if;
    if v_pass ? 'xp_add' then
      if jsonb_typeof(v_pass->'xp_add')<>'number' or (v_pass->>'xp_add') !~ '^[1-9][0-9]{0,4}$' then
        raise exception 'invalid_reward_pass_xp' using errcode='22023';
      end if;
      v_pass_xp:=(v_pass->>'xp_add')::integer;
      if v_pass_xp>10000 then raise exception 'reward_pass_xp_out_of_range' using errcode='22023'; end if;
    end if;
    if v_pass ? 'season_key' then
      if jsonb_typeof(v_pass->'season_key')<>'string' or (v_pass->>'season_key') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
        raise exception 'invalid_reward_pass_season_key' using errcode='22023';
      end if;
      v_pass_season_key:=v_pass->>'season_key';
    end if;
    if (select count(*) from jsonb_object_keys(v_pass))=0 then raise exception 'empty_reward_pass' using errcode='22023'; end if;
  end if;
  select inventory,emote_inventory into v_inv,v_ems
    from public.blox_game_state where account_uuid=p_uid for update;
  if not found then raise exception 'game_state_missing' using errcode='P0002'; end if;
  select coalesce(array_agg(x order by ord), '{}') into v_new_items
  from (select distinct on (u.x) u.x,u.ord from unnest(v_items) with ordinality u(x,ord)
        where not (u.x=any(coalesce(v_inv,'{}'::integer[]))) order by u.x,u.ord) q;
  select coalesce(array_agg(x order by ord), '{}') into v_new_emotes
  from (select distinct on (u.x) u.x,u.ord from unnest(v_emotes) with ordinality u(x,ord)
        where not (u.x=any(coalesce(v_ems,'{}'::text[]))) order by u.x,u.ord) q;
  v_out:=jsonb_build_object('items',to_jsonb(v_new_items),'emotes',to_jsonb(v_new_emotes),'currencies',v_curr);
  if v_pass is not null then v_out:=v_out||jsonb_build_object('pass',v_pass); end if;
  return v_out;
end;
$$;

create function blox_private.apply_reward(p_uid uuid, p_reward jsonb)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, blox_private
as $$
declare v_missing jsonb; v_items integer[]; v_emotes text[]; v_currency text; v_amount bigint;
        v_pass_state jsonb; v_pass_patch jsonb; v_pass_xp integer;
begin
  v_missing := blox_private.missing_reward(p_uid,p_reward);
  select coalesce(array_agg(value::integer), '{}') into v_items
    from jsonb_array_elements_text(v_missing->'items');
  select coalesce(array_agg(value), '{}') into v_emotes
    from jsonb_array_elements_text(v_missing->'emotes');
  update public.blox_game_state set
    inventory=array_cat(coalesce(inventory,'{}'::integer[]),v_items),
    emote_inventory=array_cat(coalesce(emote_inventory,'{}'::text[]),v_emotes),
    updated_at=now()
  where account_uuid=p_uid;
  v_pass_patch:=coalesce(v_missing->'pass','{}'::jsonb);
  if jsonb_typeof(v_pass_patch)='object' and (select count(*) from jsonb_object_keys(v_pass_patch))>0 then
    select coalesce(pass_state,'{}'::jsonb) into v_pass_state from public.blox_game_state where account_uuid=p_uid for update;
    if v_pass_patch ? 'season_key' and v_pass_state ? 'season_key'
       and (v_pass_state->>'season_key') is distinct from (v_pass_patch->>'season_key') then
      raise exception 'pass_season_mismatch' using errcode='22023';
    end if;
    v_pass_xp:=coalesce((v_pass_state->>'xp')::integer,0);
    if v_pass_patch ? 'xp_add' then
      v_pass_xp:=least(10000,v_pass_xp+(v_pass_patch->>'xp_add')::integer);
      v_pass_patch:=v_pass_patch-'xp_add';
      v_pass_patch:=jsonb_set(v_pass_patch,'{xp}',to_jsonb(v_pass_xp),true);
    end if;
    if v_pass_state ? 'claimed' and not (v_pass_patch ? 'claimed') then
      v_pass_patch:=jsonb_set(v_pass_patch,'{claimed}',v_pass_state->'claimed',true);
    end if;
    update public.blox_game_state set pass_state=v_pass_state||v_pass_patch,updated_at=now() where account_uuid=p_uid;
  end if;
  for v_currency,v_amount in
    select key,(value#>>'{}')::bigint from jsonb_each(v_missing->'currencies')
  loop
    if not blox_private.change_currency(p_uid,v_currency,v_amount) then raise exception 'reward_currency_write_failed' using errcode='22003'; end if;
  end loop;
  return v_missing;
end;
$$;

create function public.blox_purchase_v2(p_product_key text, p_request_id uuid)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, blox_private
as $$
declare v_uid uuid:=auth.uid(); v_old jsonb; v_state public.blox_game_state%rowtype;
        v_shop jsonb; v_product jsonb; v_price jsonb; v_reward jsonb; v_missing jsonb; v_pass_cfg jsonb;
        v_currency text; v_cost bigint; v_policy text; v_result jsonb; v_duplicate boolean; v_pass_season_key text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
  perform blox_private.require_permanent_account(v_uid);
  if p_product_key is null or p_product_key !~ '^[a-z0-9][a-z0-9_.-]{0,63}$' then raise exception 'invalid_product_key' using errcode='22023'; end if;
  select * into v_state from public.blox_game_state where account_uuid=v_uid for update;
  if not found then raise exception 'game_state_missing' using errcode='P0002'; end if;
  v_old := blox_private.start_operation(v_uid,p_request_id,'purchase',jsonb_build_object('product_key',p_product_key));
  if v_old is not null then return v_old; end if;
  select config into v_shop from public.blox_game_config where config_key='v2:shop' and is_active;
  v_product := v_shop->'products'->p_product_key;
  if v_product is null then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','product_unavailable'));
  end if;
  v_price:=v_product->'price'; v_reward:=v_product->'reward';
  v_currency:=v_price->>'currency';
  if jsonb_typeof(v_price)<>'object' or v_currency not in ('BLOXCOIN','BLOXDIMA','FICHAS','CUBEFRAG','MAGICCUBE')
     or coalesce((v_price->>'amount') !~ '^[1-9][0-9]{0,12}$',true)
     or jsonb_typeof(v_reward)<>'object' then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','invalid_server_product_config'));
  end if;
  v_cost:=(v_price->>'amount')::bigint;
  if v_reward ? 'pass' then
    select config into v_pass_cfg from public.blox_game_config where config_key='v2:pass' and is_active;
    if v_pass_cfg is null or coalesce(v_pass_cfg->>'season_key','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
      return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','pass_season_not_configured'));
    end if;
    v_pass_season_key:=v_pass_cfg->>'season_key';
    v_reward:=jsonb_set(v_reward,'{pass,season_key}',to_jsonb(v_pass_season_key),true);
    if coalesce(v_reward->'pass'->>'xp_add','')<>'' and coalesce((v_state.pass_state->>'xp')::integer,0)>=10000 then
      return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','pass_xp_at_max'));
    end if;
  end if;
  if v_currency in ('CUBEFRAG','MAGICCUBE') and v_cost>2147483647 then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','invalid_server_product_config'));
  end if;
  v_policy:=v_product->>'duplicate_policy';
  if v_policy not in ('reject_if_owned','grant_missing') then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','duplicate_policy_not_configured'));
  end if;
  v_missing:=blox_private.missing_reward(v_uid,v_reward);
  if coalesce(v_reward->'pass'->>'xp_add','')<>'' and coalesce(v_state.pass_state->>'paid','false')<>'true' then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','pass_premium_required'));
  end if;
  if v_reward->'pass'->>'paid'='true' and coalesce(v_state.pass_state->>'paid','false')='true' then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','pass_already_premium'));
  end if;
  select exists(select 1 from jsonb_array_elements_text(coalesce(v_reward->'items','[]'::jsonb)) as t(value)
                where t.value::integer=any(coalesce(v_state.inventory,'{}'::integer[])))
      or exists(select 1 from jsonb_array_elements_text(coalesce(v_reward->'emotes','[]'::jsonb)) as t(value)
                where t.value=any(coalesce(v_state.emote_inventory,'{}'::text[])))
    into v_duplicate;
  if v_policy='reject_if_owned' and v_duplicate then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','already_owned'));
  end if;
  if jsonb_array_length(v_missing->'items')=0 and jsonb_array_length(v_missing->'emotes')=0
     and (select count(*) from jsonb_object_keys(v_missing->'currencies'))=0
     and (select count(*) from jsonb_object_keys(coalesce(v_missing->'pass','{}'::jsonb)))=0 then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','already_owned'));
  end if;
  if blox_private.currency_balance(v_uid,v_currency)<v_cost then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','insufficient_funds'));
  end if;
  if not blox_private.change_currency(v_uid,v_currency,-v_cost) then raise exception 'atomic_debit_failed' using errcode='40001'; end if;
  v_result:=blox_private.apply_reward(v_uid,v_missing);
  return blox_private.finish_operation(v_uid,p_request_id,'succeeded',jsonb_build_object('ok',true,'product_key',p_product_key,'charged',jsonb_build_object('currency',v_currency,'amount',v_cost),'grant',v_result));
end;
$$;

create function public.blox_redeem_code_v2(p_code text, p_request_id uuid)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, blox_private
as $$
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
$$;

create function public.blox_claim_pass_reward_v2(p_reward_key text, p_request_id uuid)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, blox_private
as $$
declare v_uid uuid:=auth.uid(); v_old jsonb; v_state public.blox_game_state%rowtype;
        v_cfg jsonb; v_reward jsonb; v_claimed jsonb; v_result jsonb; v_season_key text; v_required integer;
        v_grant jsonb; v_missing jsonb; v_duplicate boolean;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
  perform blox_private.require_permanent_account(v_uid);
  if p_reward_key is null or p_reward_key !~ '^[a-zA-Z0-9_.:-]{1,100}$' then raise exception 'invalid_reward_key' using errcode='22023'; end if;
  select * into v_state from public.blox_game_state where account_uuid=v_uid for update;
  if not found then raise exception 'game_state_missing' using errcode='P0002'; end if;
  v_old:=blox_private.start_operation(v_uid,p_request_id,'pass_claim',jsonb_build_object('reward_key',p_reward_key));
  if v_old is not null then return v_old; end if;
  select config into v_cfg from public.blox_game_config where config_key='v2:pass' and is_active;
  if v_cfg is null then return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','pass_not_configured')); end if;
  v_season_key:=v_cfg->>'season_key';
  if v_season_key !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
     or (v_state.pass_state->>'season_key') is distinct from v_season_key
     or coalesce((v_state.pass_state->>'xp')::integer,-1)<0 then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','pass_progress_unavailable'));
  end if;
  select value into v_reward from jsonb_array_elements(coalesce(v_cfg->'rewards','[]'::jsonb)) where value->>'key'=p_reward_key;
  if v_reward is null or jsonb_typeof(v_reward->'reward')<>'object'
     or coalesce((v_reward->>'level')::integer,0)<1
     or coalesce((v_reward->>'required_xp')::integer,-1)<0 then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','reward_unavailable'));
  end if;
  if (v_state.pass_state->>'xp')::integer < (v_reward->>'required_xp')::integer then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','reward_locked'));
  end if;
  if v_reward->>'track'='premium' and coalesce(v_state.pass_state->>'paid','false')<>'true' then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','pass_premium_required'));
  end if;
  v_claimed:=coalesce(v_state.pass_state->'claimed','[]'::jsonb);
  if jsonb_typeof(v_claimed)<>'array' then raise exception 'invalid_pass_state' using errcode='22023'; end if;
  if exists(select 1 from jsonb_array_elements_text(v_claimed) as t(value) where t.value=p_reward_key) then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','already_claimed'));
  end if;
  v_missing:=blox_private.missing_reward(v_uid,v_reward->'reward');
  select exists(select 1 from jsonb_array_elements_text(coalesce(v_reward->'reward'->'items','[]'::jsonb)) as t(value)
                where t.value::integer=any(coalesce(v_state.inventory,'{}'::integer[])))
      or exists(select 1 from jsonb_array_elements_text(coalesce(v_reward->'reward'->'emotes','[]'::jsonb)) as t(value)
                where t.value=any(coalesce(v_state.emote_inventory,'{}'::text[])))
    into v_duplicate;
  v_grant:=v_reward->'reward';
  if v_duplicate then
    if v_reward->>'duplicate_policy'='grant_missing' then
      v_grant:=v_missing;
    elsif jsonb_typeof(v_reward->'duplicate_reward')='object' then
      v_grant:=v_reward->'duplicate_reward';
    else
      return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','duplicate_policy_not_configured'));
    end if;
  end if;
  v_result:=blox_private.apply_reward(v_uid,v_grant);
  update public.blox_game_state set pass_state=jsonb_set(
    coalesce(pass_state,'{}'::jsonb),'{claimed}',v_claimed||jsonb_build_array(p_reward_key),true),updated_at=now()
    where account_uuid=v_uid;
  return blox_private.finish_operation(v_uid,p_request_id,'succeeded',jsonb_build_object('ok',true,'reward_key',p_reward_key,'grant',v_result));
end;
$$;

create function public.blox_spin_roulette_v2(p_roulette_key text, p_request_id uuid)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, blox_private
as $$
declare v_uid uuid:=auth.uid(); v_old jsonb; v_state public.blox_game_state%rowtype;
        v_cfg jsonb; v_rewards jsonb; v_entry jsonb; v_selected jsonb; v_reward jsonb; v_comp jsonb;
        v_currency text; v_cost bigint; v_total bigint:=0; v_cumulative bigint:=0;
        v_rand bigint; v_limit numeric; v_roll bigint; v_missing jsonb; v_result jsonb;
        v_key text; v_weight integer; v_duplicate boolean:=false; v_free_once boolean:=false; v_free boolean:=false;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
  perform blox_private.require_permanent_account(v_uid);
  if p_roulette_key is null or p_roulette_key !~ '^[a-z0-9][a-z0-9_.-]{0,63}$' then raise exception 'invalid_roulette_key' using errcode='22023'; end if;
  select * into v_state from public.blox_game_state where account_uuid=v_uid for update;
  if not found then raise exception 'game_state_missing' using errcode='P0002'; end if;
  v_old:=blox_private.start_operation(v_uid,p_request_id,'roulette_spin',jsonb_build_object('roulette_key',p_roulette_key));
  if v_old is not null then return v_old; end if;
  select config into v_cfg from public.blox_game_config where config_key='v2:roulette:'||p_roulette_key and is_active;
  if v_cfg is null then return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','roulette_not_configured')); end if;
  v_currency:=v_cfg->>'cost_currency';
  if v_currency not in ('BLOXCOIN','BLOXDIMA','FICHAS','CUBEFRAG','MAGICCUBE')
     or coalesce((v_cfg->>'cost_amount') !~ '^[1-9][0-9]{0,12}$',true) then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','invalid_roulette_config'));
  end if;
  v_cost:=(v_cfg->>'cost_amount')::bigint;
  v_free_once:=coalesce((v_cfg->>'free_once')::boolean,false);
  if v_free_once and not exists(
    select 1 from public.blox_game_operations op
     where op.account_uuid=v_uid and op.operation_kind='roulette_spin' and op.status='succeeded'
       and op.request_payload->>'roulette_key'=p_roulette_key
       and op.result->'charged'->>'amount'='0'
  ) then
    v_free:=true;
    v_cost:=0;
  end if;
  -- Paid draws remain disabled unless a separately reviewed V2 config explicitly enables them.
  if not v_free and coalesce((v_cfg->>'paid_enabled')::boolean,false) is not true then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','paid_spins_disabled'));
  end if;
  v_rewards:=v_cfg->'rewards';
  if jsonb_typeof(v_rewards)<>'array' or jsonb_array_length(v_rewards)=0 then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','invalid_roulette_config'));
  end if;
  for v_entry in select value from jsonb_array_elements(v_rewards) loop
    if coalesce((v_entry->>'weight') !~ '^[1-9][0-9]{0,7}$',true)
       or jsonb_typeof(v_entry->'reward')<>'object' then
      return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','invalid_roulette_config'));
    end if;
    v_total:=v_total+(v_entry->>'weight')::bigint;
  end loop;
  if v_total<1 or v_total>1000000000 then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','invalid_roulette_config'));
  end if;
  -- UUID v4 is generated by PostgreSQL's cryptographic RNG. Rejection sampling avoids modulo bias.
  v_limit:=floor(4294967296::numeric/v_total)*v_total;
  loop
    v_rand:=(('x'||substr(replace(gen_random_uuid()::text,'-',''),1,8))::bit(32)::bigint);
    exit when v_rand<v_limit;
  end loop;
  v_roll:=v_rand % v_total;
  for v_entry in select value from jsonb_array_elements(v_rewards) loop
    v_cumulative:=v_cumulative+(v_entry->>'weight')::bigint;
    if v_roll<v_cumulative then v_selected:=v_entry; exit; end if;
  end loop;
  v_reward:=v_selected->'reward';
  v_key:=v_selected->>'key';
  if v_key is null or v_key !~ '^[a-zA-Z0-9_.:-]{1,100}$' then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','invalid_roulette_config'));
  end if;
  v_missing:=blox_private.missing_reward(v_uid,v_reward);
  -- A multi-item bundle is a duplicate only when the whole prize is already owned;
  -- partially owned bundles grant the missing pieces, matching the published game.
  v_duplicate:=
    (jsonb_array_length(coalesce(v_reward->'items','[]'::jsonb))>0
      or jsonb_array_length(coalesce(v_reward->'emotes','[]'::jsonb))>0)
    and jsonb_array_length(v_missing->'items')=0
    and jsonb_array_length(v_missing->'emotes')=0;
  if v_duplicate then
    v_comp:=v_selected->'duplicate_reward';
    if v_comp is null or jsonb_typeof(v_comp)<>'object' then
      return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','duplicate_policy_not_configured'));
    end if;
    v_reward:=v_comp;
  end if;
  if blox_private.currency_balance(v_uid,v_currency)<v_cost then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','insufficient_funds'));
  end if;
  if not blox_private.change_currency(v_uid,v_currency,-v_cost) then raise exception 'atomic_debit_failed' using errcode='40001'; end if;
  v_result:=blox_private.apply_reward(v_uid,v_reward);
  return blox_private.finish_operation(v_uid,p_request_id,'succeeded',jsonb_build_object('ok',true,'roulette_key',p_roulette_key,'reward_key',v_key,'duplicate',v_duplicate,'free',v_free,'charged',jsonb_build_object('currency',v_currency,'amount',v_cost),'grant',v_result));
end;
$$;

create function public.blox_save_my_equipment_v2(p_equipped jsonb, p_request_id uuid)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, blox_private
as $$
declare v_uid uuid:=auth.uid(); v_old jsonb; v_state public.blox_game_state%rowtype;
        v_cfg jsonb; v_slots jsonb; k text; v jsonb; v_item integer; v_emote text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
  if p_equipped is null or jsonb_typeof(p_equipped)<>'object'
     or (select count(*) from jsonb_object_keys(p_equipped))>12 then raise exception 'invalid_equipment_object' using errcode='22023'; end if;
  select * into v_state from public.blox_game_state where account_uuid=v_uid for update;
  if not found then raise exception 'game_state_missing' using errcode='P0002'; end if;
  v_old:=blox_private.start_operation(v_uid,p_request_id,'equipment_save',jsonb_build_object('equipped',p_equipped));
  if v_old is not null then return v_old; end if;
  select config->'item_slots' into v_slots from public.blox_game_config where config_key='v2:equipment' and is_active;
  if jsonb_typeof(v_slots)<>'object' then
    return blox_private.finish_operation(v_uid,p_request_id,'rejected',jsonb_build_object('ok',false,'reason','equipment_catalog_not_configured'));
  end if;
  for k,v in select key,value from jsonb_each(p_equipped) loop
    if k='ems' then
      if jsonb_typeof(v)<>'array' or jsonb_array_length(v)>8 then raise exception 'invalid_emote_slots' using errcode='22023'; end if;
      for v_emote in select jsonb_array_elements_text(v) loop
        if v_emote<>'' and (not (v_emote=any(coalesce(v_state.emote_inventory,'{}'::text[])))
           or (select count(*) from jsonb_array_elements_text(v) as t(value) where t.value=v_emote)>1) then raise exception 'emote_not_owned_or_repeated' using errcode='42501'; end if;
      end loop;
    elsif k='em' then
      if jsonb_typeof(v) not in ('string','null') then raise exception 'invalid_emote_selection' using errcode='22023'; end if;
      v_emote:=coalesce(v#>>'{}','');
      if v_emote<>'' and not (v_emote=any(coalesce(v_state.emote_inventory,'{}'::text[]))) then raise exception 'emote_not_owned' using errcode='42501'; end if;
    elsif k ~ '^[0-6]$' then
      if jsonb_typeof(v)<>'number' or (v#>>'{}') !~ '^(0|[1-9][0-9]{0,6})$' then raise exception 'invalid_equipment_item' using errcode='22023'; end if;
      v_item:=(v#>>'{}')::integer;
      if v_item not in (98,99,1999,2999,3999,4999,6999)
         and not (v_item=any(coalesce(v_state.inventory,'{}'::integer[]))) then raise exception 'item_not_owned' using errcode='42501'; end if;
      if v_item in (98,99,1999,2999,3999,4999,6999) then
        if not ((k='0' and v_item=99) or (k='1' and v_item=1999) or (k='2' and v_item=2999)
             or (k='3' and v_item=3999) or (k='4' and v_item=4999) or (k='5' and v_item=98) or (k='6' and v_item=6999)) then
          raise exception 'fallback_wrong_slot' using errcode='22023';
        end if;
      elsif (v_slots ->> (v_item::text)) is distinct from k then
        raise exception 'item_wrong_slot_or_missing_catalog_entry' using errcode='22023';
      end if;
    else
      raise exception 'unknown_equipment_slot' using errcode='22023';
    end if;
  end loop;
  update public.blox_game_state set equipped=p_equipped,updated_at=now() where account_uuid=v_uid;
  return blox_private.finish_operation(v_uid,p_request_id,'succeeded',jsonb_build_object('ok',true,'equipped',p_equipped));
end;
$$;

create function public.blox_my_pass_state_v2()
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth
as $$
declare v_uid uuid:=auth.uid(); v_state jsonb;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
  select pass_state into v_state from public.blox_game_state where account_uuid=v_uid;
  if not found then raise exception 'game_state_missing' using errcode='P0002'; end if;
  return coalesce(v_state,'{}'::jsonb);
end;
$$;

create function public.blox_my_operation_history_v2(p_limit integer default 50)
returns jsonb language plpgsql stable security definer
set search_path = pg_catalog, public, auth
as $$
declare v_uid uuid:=auth.uid(); v_history jsonb;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
  if p_limit is null or p_limit<1 or p_limit>100 then raise exception 'invalid_history_limit' using errcode='22023'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
      'request_id',request_id,'kind',operation_kind,'payload',request_payload,
      'status',status,'result',result,'created_at',created_at
    ) order by created_at desc,operation_id desc),'[]'::jsonb)
    into v_history from (
      select operation_id,request_id,operation_kind,request_payload,status,result,created_at
      from public.blox_game_operations where account_uuid=v_uid
      order by created_at desc,operation_id desc limit p_limit
    ) q;
  return v_history;
end;
$$;

-- No API can read/write configuration or receipts directly. Only authenticated users
-- can call the account-scoped RPCs; anon receives no execution rights.
revoke all on function blox_private.require_permanent_account(uuid) from public,anon,authenticated;
revoke all on function blox_private.start_operation(uuid,uuid,text,jsonb) from public,anon,authenticated;
revoke all on function blox_private.finish_operation(uuid,uuid,text,jsonb) from public,anon,authenticated;
revoke all on function blox_private.currency_balance(uuid,text) from public,anon,authenticated;
revoke all on function blox_private.change_currency(uuid,text,bigint) from public,anon,authenticated;
revoke all on function blox_private.missing_reward(uuid,jsonb) from public,anon,authenticated;
revoke all on function blox_private.apply_reward(uuid,jsonb) from public,anon,authenticated;
revoke all on function public.blox_purchase_v2(text,uuid) from public,anon,authenticated;
revoke all on function public.blox_redeem_code_v2(text,uuid) from public,anon,authenticated;
revoke all on function public.blox_claim_pass_reward_v2(text,uuid) from public,anon,authenticated;
revoke all on function public.blox_spin_roulette_v2(text,uuid) from public,anon,authenticated;
revoke all on function public.blox_save_my_equipment_v2(jsonb,uuid) from public,anon,authenticated;
revoke all on function public.blox_my_pass_state_v2() from public,anon,authenticated;
revoke all on function public.blox_my_operation_history_v2(integer) from public,anon,authenticated;
grant execute on function public.blox_my_pass_state_v2() to authenticated;
grant execute on function public.blox_my_operation_history_v2(integer) to authenticated;
grant execute on function public.blox_purchase_v2(text,uuid) to authenticated;
grant execute on function public.blox_redeem_code_v2(text,uuid) to authenticated;
grant execute on function public.blox_claim_pass_reward_v2(text,uuid) to authenticated;
grant execute on function public.blox_spin_roulette_v2(text,uuid) to authenticated;
grant execute on function public.blox_save_my_equipment_v2(jsonb,uuid) to authenticated;

commit;

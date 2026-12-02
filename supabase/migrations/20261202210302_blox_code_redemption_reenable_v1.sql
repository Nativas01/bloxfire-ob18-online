-- Re-enable account-authenticated code redemption for configured reward types.
-- Does not create/activate codes or modify any existing account balances/inventories.
create or replace function public.blox_redeem_code_v2(p_code text, p_request_id uuid)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'pg_catalog', 'public', 'auth', 'blox_private'
as $function$
declare v_uid uuid:=auth.uid(); v_code text; v_old jsonb; v_state public.blox_game_state%rowtype;
        v_cfg jsonb; v_reward jsonb; v_missing jsonb; v_mail_key text;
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
  v_mail_key:='code_'||substr(md5(v_uid::text||':'||v_code),1,32);
  insert into public.blox_game_mail(account_uuid,message_key,category,title,body,reward,expires_at)
  values(v_uid,v_mail_key,1,'Recompensa de código','Você resgatou o código '||v_code||'. Toque em COLETAR no Correio para receber a recompensa.',v_reward,now()+interval '30 days');
  update public.blox_game_config set config=jsonb_set(config,'{uses}',to_jsonb(v_used+1),true),updated_at=now()
   where config_key='v2:code:'||lower(v_code);
  return blox_private.finish_operation(v_uid,p_request_id,'succeeded',jsonb_build_object('ok',true,'code',v_code,'delivery','mail','mail_message_key',v_mail_key));
end;
$function$;

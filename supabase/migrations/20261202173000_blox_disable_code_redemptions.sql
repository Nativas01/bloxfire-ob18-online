-- Permanently disable code redemption until a deliberate, reviewed re-enable change.
-- Keep existing code rows and redemption history intact; only deactivate them.
update public.blox_game_config
   set is_active=false, updated_at=now()
 where config_key like 'v2:code:%' and is_active is distinct from false;

-- Fail closed at the server RPC, even if a code configuration is added later.
create or replace function public.blox_redeem_code_v2(p_code text, p_request_id uuid)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'pg_catalog', 'public', 'auth', 'blox_private'
as $function$
begin
  return jsonb_build_object('ok',false,'reason','invalid_code');
end;
$function$;

-- BLOXFIRE founder-only, read-only security audit v1.
-- Creates only an audit-report table and RPCs; never writes game state.
create table if not exists public.blox_security_audit_runs (
  audit_id uuid primary key default gen_random_uuid(),
  account_uuid uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  report jsonb not null check (jsonb_typeof(report) = 'object')
);

alter table public.blox_security_audit_runs enable row level security;
revoke all on public.blox_security_audit_runs from public, anon, authenticated;

create or replace function public.blox_founder_security_audit_access_v1()
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare v_uid uuid := auth.uid();
begin
  if v_uid is null then return false; end if;
  return v_uid = 'c0196e46-d9c0-4905-ba1a-1ff19644b00e'::uuid
     and exists (select 1 from public.blox_profiles p where p.account_uuid = v_uid and p.blox_id = '00000001');
end;
$function$;

create or replace function public.blox_founder_security_audit_v1()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_uid uuid := auth.uid();
  v_audit_id uuid;
  v_send_policy text;
  v_game_state_rls boolean := false;
  v_game_state_direct_write boolean := true;
  v_start_def text := '';
  v_equipment_def text := '';
  v_findings jsonb := '[]'::jsonb;
  v_report jsonb;
begin
  if v_uid is null or v_uid <> 'c0196e46-d9c0-4905-ba1a-1ff19644b00e'::uuid
     or not exists (select 1 from public.blox_profiles p where p.account_uuid = v_uid and p.blox_id = '00000001') then
    raise exception 'founder_only' using errcode = '42501';
  end if;

  select with_check into v_send_policy
    from pg_catalog.pg_policies
   where schemaname = 'realtime' and tablename = 'messages'
     and policyname = 'blox_room_realtime_member_send' and cmd = 'INSERT'
   limit 1;

  select c.relrowsecurity into v_game_state_rls
    from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid = c.relnamespace
   where n.nspname = 'public' and c.relname = 'blox_game_state';
  v_game_state_direct_write := coalesce(
    has_table_privilege('authenticated', 'public.blox_game_state', 'INSERT') or
    has_table_privilege('authenticated', 'public.blox_game_state', 'UPDATE') or
    has_table_privilege('authenticated', 'public.blox_game_state', 'DELETE'), true);

  select pg_catalog.pg_get_functiondef(p.oid) into v_start_def
    from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
   where n.nspname='public' and p.proname='blox_start_room_v2'
   order by p.oid desc limit 1;
  select pg_catalog.pg_get_functiondef(p.oid) into v_equipment_def
    from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
   where n.nspname='public' and p.proname='blox_save_my_equipment_v2'
   order by p.oid desc limit 1;

  if v_send_policy is not null then
    v_findings := v_findings || jsonb_build_array(jsonb_build_object(
      'id','realtime_room_event_integrity',
      'system','Multiplayer / Realtime',
      'severity','high',
      'status','needs_review',
      'title','A autorização do canal não valida o conteúdo dos eventos',
      'evidence',left(v_send_policy,500),
      'consequence','Um participante autorizado pode enviar mensagens de evento modificadas. Clientes que confiem em dano, headshot ou eliminação informados pelo remetente podem apresentar resultados falsos na partida.',
      'recommendation','Mover validação de acertos, dano e eliminações para uma autoridade no servidor; limitar broadcasts a estado visual não autoritativo e validar tipo, tamanho, frequência e origem de cada mensagem.'
    ));
  else
    v_findings := v_findings || jsonb_build_array(jsonb_build_object(
      'id','realtime_room_event_integrity','system','Multiplayer / Realtime','severity','info','status','not_detected',
      'title','Política de envio da sala não encontrada com o identificador esperado',
      'evidence','A política de envio pesquisada não foi localizada; isso não comprova a segurança do canal.',
      'consequence','A configuração ativa pode usar outro nome ou política e requer revisão manual.',
      'recommendation','Revisar as políticas Realtime e validar eventos no servidor antes de confiar em resultados de combate.'
    ));
  end if;

  if coalesce(v_game_state_rls,false) and not coalesce(v_game_state_direct_write,true) then
    v_findings := v_findings || jsonb_build_array(jsonb_build_object(
      'id','persistent_game_state_direct_write','system','Inventário / moedas / progresso','severity','info','status','pass',
      'title','Escrita direta em estado persistente está bloqueada',
      'evidence','RLS está habilitado em blox_game_state e authenticated não possui INSERT/UPDATE/DELETE direto na tabela.',
      'consequence','As alterações persistentes dependem das RPCs autorizadas do servidor.',
      'recommendation','Manter RLS e privilégios mínimos; revisar cada RPC de escrita separadamente.'
    ));
  else
    v_findings := v_findings || jsonb_build_array(jsonb_build_object(
      'id','persistent_game_state_direct_write','system','Inventário / moedas / progresso','severity','critical','status','needs_fix',
      'title','Acesso direto de escrita ao estado persistente requer bloqueio',
      'evidence',format('RLS habilitado: %s; privilégio direto de escrita para authenticated: %s.',coalesce(v_game_state_rls,false),coalesce(v_game_state_direct_write,true)),
      'consequence','Um cliente pode tentar alterar dados persistentes fora das RPCs validadas.',
      'recommendation','Revogar escrita direta, manter RLS habilitado e encaminhar mudanças apenas por RPCs que validem e registrem cada operação.'
    ));
  end if;

  if position('host_only' in coalesce(v_start_def,''))>0 and position('v_room.host_id<>v_uid' in coalesce(v_start_def,''))>0 then
    v_findings := v_findings || jsonb_build_array(jsonb_build_object(
      'id','room_start_host_authorization','system','Salas privadas','severity','info','status','pass',
      'title','A RPC de início exige o anfitrião autenticado',
      'evidence','A definição ativa de blox_start_room_v2 compara o anfitrião da sala com auth.uid() e rejeita chamadas não autorizadas.',
      'consequence','O início da sala não depende apenas de um controle visual no cliente.',
      'recommendation','Preservar a validação server-side e adicionar testes negativos automatizados para não anfitriões.'
    ));
  else
    v_findings := v_findings || jsonb_build_array(jsonb_build_object(
      'id','room_start_host_authorization','system','Salas privadas','severity','high','status','needs_review',
      'title','Não foi possível confirmar a validação do anfitrião na RPC de início',
      'evidence','A definição ativa não correspondeu às verificações esperadas.',
      'consequence','Uma chamada direta pode contornar a interface se a RPC não validar autorização.',
      'recommendation','Exigir auth.uid() igual ao host_id no servidor antes de mudar o estado da sala.'
    ));
  end if;

  if position('item_not_owned' in coalesce(v_equipment_def,''))>0 and position('emote_not_owned' in coalesce(v_equipment_def,''))>0 then
    v_findings := v_findings || jsonb_build_array(jsonb_build_object(
      'id','equipment_ownership_validation','system','Inventário / equipamento','severity','info','status','pass',
      'title','A RPC de equipamento contém validação server-side de posse',
      'evidence','A definição ativa rejeita item_not_owned e emote_not_owned antes de confirmar o equipamento.',
      'consequence','A interface não é a única barreira para equipar itens.',
      'recommendation','Manter a validação do catálogo e da posse no servidor e cobrir os slots por testes automatizados.'
    ));
  else
    v_findings := v_findings || jsonb_build_array(jsonb_build_object(
      'id','equipment_ownership_validation','system','Inventário / equipamento','severity','high','status','needs_review',
      'title','Não foi possível confirmar a validação de posse na RPC de equipamento',
      'evidence','A definição ativa não contém todas as rejeições de posse esperadas.',
      'consequence','Uma solicitação manipulada pode tentar equipar item não possuído.',
      'recommendation','Validar posse e slot exclusivamente com dados do servidor.'
    ));
  end if;

  v_report := jsonb_build_object(
    'version',1,
    'scope','read_only_server_configuration_review',
    'generated_at',clock_timestamp(),
    'summary',jsonb_build_object(
      'checks',jsonb_array_length(v_findings),
      'high_or_critical', (select count(*) from jsonb_array_elements(v_findings) f where f->>'severity' in ('high','critical') and f->>'status' <> 'pass'),
      'scope_note','Leitura de configuração e definições do servidor; não envia payloads de ataque nem altera partidas ou contas.'
    ),
    'findings',v_findings
  );
  insert into public.blox_security_audit_runs(account_uuid,report) values(v_uid,v_report) returning audit_id into v_audit_id;
  return jsonb_build_object('audit_id',v_audit_id,'report',v_report);
end;
$function$;

create or replace function public.blox_founder_security_audit_history_v1(p_limit integer default 5)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare v_uid uuid := auth.uid(); v_rows jsonb;
begin
  if v_uid is null or v_uid <> 'c0196e46-d9c0-4905-ba1a-1ff19644b00e'::uuid
     or not exists (select 1 from public.blox_profiles p where p.account_uuid = v_uid and p.blox_id = '00000001') then
    raise exception 'founder_only' using errcode = '42501';
  end if;
  if p_limit is null or p_limit < 1 or p_limit > 20 then raise exception 'invalid_limit' using errcode='22023'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('audit_id',audit_id,'created_at',created_at,'report',report) order by created_at desc),'[]'::jsonb)
    into v_rows from (select audit_id,created_at,report from public.blox_security_audit_runs where account_uuid=v_uid order by created_at desc limit p_limit) q;
  return v_rows;
end;
$function$;

revoke all on function public.blox_founder_security_audit_access_v1() from public, anon;
revoke all on function public.blox_founder_security_audit_v1() from public, anon;
revoke all on function public.blox_founder_security_audit_history_v1(integer) from public, anon;
grant execute on function public.blox_founder_security_audit_access_v1() to authenticated;
grant execute on function public.blox_founder_security_audit_v1() to authenticated;
grant execute on function public.blox_founder_security_audit_history_v1(integer) to authenticated;

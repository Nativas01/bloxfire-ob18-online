begin;

create table public.blox_game_mail (
  account_uuid uuid not null references auth.users(id) on delete restrict,
  message_key text not null check (message_key ~ '^[a-z0-9_]{1,64}$'),
  category smallint not null check (category between 0 and 2),
  title text not null check (char_length(title) between 1 and 120),
  body text not null check (char_length(body) <= 4000),
  reward jsonb not null default '{}'::jsonb check (jsonb_typeof(reward) = 'object'),
  created_at timestamptz not null default now(),
  expires_at timestamptz,
  read_at timestamptz,
  claimed_at timestamptz,
  deleted_at timestamptz,
  primary key (account_uuid, message_key)
);
alter table public.blox_game_mail enable row level security;
revoke all on public.blox_game_mail from public, anon, authenticated;

create or replace function public.blox_my_pass_state_v2()
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth
as $$
declare v_uid uuid := auth.uid(); v_state jsonb; v_season text;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
  select config->>'season_key' into v_season from public.blox_game_config
    where config_key='v2:pass' and is_active;
  if v_season is not null and v_season ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
    update public.blox_game_state set pass_state=jsonb_build_object(
      'season_key',v_season,'xp',0,'paid',false,'claimed','[]'::jsonb),updated_at=now()
      where account_uuid=v_uid and pass_state='{}'::jsonb;
  end if;
  select pass_state into v_state from public.blox_game_state where account_uuid=v_uid;
  if not found then raise exception 'game_state_missing' using errcode='P0002'; end if;
  return coalesce(v_state,'{}'::jsonb);
end;
$$;

create function public.blox_my_mail_v2()
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth
as $$
declare v_uid uuid:=auth.uid(); v_rows jsonb;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
  insert into public.blox_game_mail(account_uuid,message_key,category,title,body,reward,expires_at)
  values
    (v_uid,'a1',0,'Chegou a Guilda!','Crie a sua guilda ou entre em uma, chame os amigos e jogue em equipe. Toque no ícone da guilda, no topo do lobby, para ver as guildas, a sua guilda e os membros.','{}'::jsonb,now()+interval '30 days'),
    (v_uid,'a2',0,'Emotes no Cofre e na Loja','Agora você pode comprar emotes na Loja e equipar no Cofre. Toque em um emote para ver a prévia no seu boneco e use durante a partida.','{}'::jsonb,now()+interval '30 days'),
    (v_uid,'a3',0,'Sorte Royale','Gire a Sorte Royale e tente ganhar peças e skins raras. Tudo o que você ganha é enviado direto para o seu Cofre.','{}'::jsonb,now()+interval '30 days'),
    (v_uid,'a4',0,'Salas Personalizadas','Crie uma sala, convide os amigos e monte a sua própria partida. Abra o modo de jogo, no lobby, e toque em PERSONALIZADA.','{}'::jsonb,now()+interval '30 days'),
    (v_uid,'a5',0,'Chat da Equipe','Converse com a sua equipe sem sair do lobby. A última mensagem aparece em cima do seu boneco.','{}'::jsonb,now()+interval '30 days'),
    (v_uid,'s1',1,'Bem-vindo ao BLOXFIRE!','Aqui no Correio você acompanha as novidades do jogo. As mensagens ficam disponíveis por alguns dias e depois somem. Você pode excluir as que já leu.','{}'::jsonb,now()+interval '30 days'),
    (v_uid,'beta_veterano',1,'Bem-vindo de volta, veterano.','Um presente especial espera por você. Toque em COLETAR para receber sua Jaqueta Beta.','{"items":[128]}'::jsonb,now()+interval '30 days')
  on conflict(account_uuid,message_key) do nothing;
  select coalesce(jsonb_agg(jsonb_build_object(
      'id',message_key,'t',category,'ti',title,'x',body,'reward',reward,
      'created_at',created_at,'expires_at',expires_at,'read',read_at is not null,
      'claimed',claimed_at is not null,'deleted',deleted_at is not null
    ) order by created_at,message_key),'[]'::jsonb)
    into v_rows from public.blox_game_mail
    where account_uuid=v_uid and (expires_at is null or expires_at>now());
  return v_rows;
end;
$$;

create function public.blox_mail_mark_read_v2(p_message_key text)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth
as $$
declare v_uid uuid:=auth.uid();
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
  if p_message_key is null or p_message_key !~ '^[a-z0-9_]{1,64}$' then raise exception 'invalid_message_key' using errcode='22023'; end if;
  update public.blox_game_mail set read_at=coalesce(read_at,now())
    where account_uuid=v_uid and message_key=p_message_key and deleted_at is null;
  if not found then raise exception 'mail_not_found' using errcode='P0002'; end if;
  return jsonb_build_object('ok',true,'message_key',p_message_key);
end;
$$;

create function public.blox_mail_delete_v2(p_message_key text)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth
as $$
declare v_uid uuid:=auth.uid(); v_reward jsonb; v_claimed timestamptz;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
  if p_message_key is null or p_message_key !~ '^[a-z0-9_]{1,64}$' then raise exception 'invalid_message_key' using errcode='22023'; end if;
  select reward,claimed_at into v_reward,v_claimed from public.blox_game_mail
    where account_uuid=v_uid and message_key=p_message_key for update;
  if not found then raise exception 'mail_not_found' using errcode='P0002'; end if;
  if v_reward <> '{}'::jsonb and v_claimed is null then raise exception 'collect_reward_before_delete' using errcode='55000'; end if;
  update public.blox_game_mail set deleted_at=coalesce(deleted_at,now()),read_at=coalesce(read_at,now())
    where account_uuid=v_uid and message_key=p_message_key;
  return jsonb_build_object('ok',true,'message_key',p_message_key);
end;
$$;

create function public.blox_mail_claim_v2(p_message_key text)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, auth, blox_private
as $$
declare v_uid uuid:=auth.uid(); v_reward jsonb; v_claimed timestamptz; v_grant jsonb;
begin
  if v_uid is null then raise exception 'authentication_required' using errcode='28000'; end if;
  perform blox_private.require_permanent_account(v_uid);
  if p_message_key is null or p_message_key !~ '^[a-z0-9_]{1,64}$' then raise exception 'invalid_message_key' using errcode='22023'; end if;
  select reward,claimed_at into v_reward,v_claimed from public.blox_game_mail
    where account_uuid=v_uid and message_key=p_message_key and deleted_at is null for update;
  if not found then raise exception 'mail_not_found' using errcode='P0002'; end if;
  if v_claimed is not null then return jsonb_build_object('ok',false,'reason','already_claimed'); end if;
  if v_reward='{}'::jsonb then raise exception 'mail_has_no_reward' using errcode='22023'; end if;
  v_grant:=blox_private.apply_reward(v_uid,v_reward);
  update public.blox_game_mail set claimed_at=now(),read_at=coalesce(read_at,now())
    where account_uuid=v_uid and message_key=p_message_key;
  return jsonb_build_object('ok',true,'message_key',p_message_key,'grant',v_grant);
end;
$$;

revoke all on function public.blox_my_mail_v2() from public,anon,authenticated;
revoke all on function public.blox_mail_mark_read_v2(text) from public,anon,authenticated;
revoke all on function public.blox_mail_delete_v2(text) from public,anon,authenticated;
revoke all on function public.blox_mail_claim_v2(text) from public,anon,authenticated;
grant execute on function public.blox_my_pass_state_v2() to authenticated;
grant execute on function public.blox_my_mail_v2() to authenticated;
grant execute on function public.blox_mail_mark_read_v2(text) to authenticated;
grant execute on function public.blox_mail_delete_v2(text) to authenticated;
grant execute on function public.blox_mail_claim_v2(text) to authenticated;
commit;

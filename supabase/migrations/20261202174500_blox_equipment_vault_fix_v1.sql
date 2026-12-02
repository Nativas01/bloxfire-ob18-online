-- V26: expose the game's derived wardrobe pieces to the authoritative equipment RPC.
-- These generated IDs represent the corresponding owned base skin in a specific slot.
-- No account inventory, currency, or equipped row is changed by this migration.
begin;

do $$
declare
  v_rows integer;
begin
  update public.blox_game_config
     set config = jsonb_set(
       coalesce(config, '{}'::jsonb),
       '{item_slots}',
       coalesce(config->'item_slots', '{}'::jsonb) || jsonb_build_object(
         '1001','1','1002','1','1003','1','1004','1','1099','1',
         '2001','2','2002','2','2003','2','2004','2','2099','2',
         '3001','3','3002','3','3003','3','3004','3','3099','3',
         '4001','4','4002','4','4003','4','4004','4','4099','4',
         '5001','5','5002','5','5003','5','5004','5','5099','5',
         '6001','6','6002','6','6003','6','6004','6','6099','6'
       ),
       true
     )
   where config_key = 'v2:equipment' and is_active;
  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise exception 'expected one active v2:equipment config row, got %', v_rows;
  end if;
end;
$$;

create or replace function public.blox_save_my_equipment_v2(p_equipped jsonb, p_request_id uuid)
returns jsonb
language plpgsql
security definer
set search_path to 'pg_catalog', 'public', 'auth', 'blox_private'
as $function$
declare
  v_uid uuid := auth.uid();
  v_old jsonb;
  v_state public.blox_game_state%rowtype;
  v_slots jsonb;
  k text;
  v jsonb;
  v_item integer;
  v_emote text;
  v_base_item integer;
begin
  if v_uid is null then
    raise exception 'authentication_required' using errcode='28000';
  end if;
  if p_equipped is null or jsonb_typeof(p_equipped) <> 'object'
     or (select count(*) from jsonb_object_keys(p_equipped)) > 12 then
    raise exception 'invalid_equipment_object' using errcode='22023';
  end if;
  select * into v_state
    from public.blox_game_state
   where account_uuid = v_uid
   for update;
  if not found then
    raise exception 'game_state_missing' using errcode='P0002';
  end if;
  v_old := blox_private.start_operation(
    v_uid, p_request_id, 'equipment_save', jsonb_build_object('equipped', p_equipped)
  );
  if v_old is not null then
    return v_old;
  end if;
  select config->'item_slots' into v_slots
    from public.blox_game_config
   where config_key = 'v2:equipment' and is_active;
  if jsonb_typeof(v_slots) <> 'object' then
    return blox_private.finish_operation(
      v_uid, p_request_id, 'rejected',
      jsonb_build_object('ok', false, 'reason', 'equipment_catalog_not_configured')
    );
  end if;

  for k, v in select key, value from jsonb_each(p_equipped) loop
    if k = 'ems' then
      if jsonb_typeof(v) <> 'array' or jsonb_array_length(v) > 8 then
        raise exception 'invalid_emote_slots' using errcode='22023';
      end if;
      for v_emote in select jsonb_array_elements_text(v) loop
        if v_emote <> '' and (
          not (v_emote = any(coalesce(v_state.emote_inventory, '{}'::text[])))
          or (select count(*) from jsonb_array_elements_text(v) as t(value)
               where t.value = v_emote) > 1
        ) then
          raise exception 'emote_not_owned_or_repeated' using errcode='42501';
        end if;
      end loop;
    elsif k = 'em' then
      if jsonb_typeof(v) not in ('string', 'null') then
        raise exception 'invalid_emote_selection' using errcode='22023';
      end if;
      v_emote := coalesce(v#>>'{}', '');
      if v_emote <> '' and not (v_emote = any(coalesce(v_state.emote_inventory, '{}'::text[]))) then
        raise exception 'emote_not_owned' using errcode='42501';
      end if;
    elsif k ~ '^[0-6]$' then
      if jsonb_typeof(v) <> 'number' or (v#>>'{}') !~ '^(0|[1-9][0-9]{0,6})$' then
        raise exception 'invalid_equipment_item' using errcode='22023';
      end if;
      v_item := (v#>>'{}')::integer;
      v_base_item := v_item % 1000;

      -- A generated wardrobe part (for example 4001) is selectable when
      -- its source outfit (1) is owned. Skin 99 is the built-in default.
      if v_item not in (98, 99, 1999, 2999, 3999, 4999, 6999)
         and not (v_item = any(coalesce(v_state.inventory, '{}'::integer[])))
         and not (
           (v_slots ->> v_item::text) is not distinct from k
           and (v_base_item = 99
                or v_base_item = any(coalesce(v_state.inventory, '{}'::integer[])))
         ) then
        raise exception 'item_not_owned' using errcode='42501';
      end if;

      if v_item in (98, 99, 1999, 2999, 3999, 4999, 6999) then
        if not ((k = '0' and v_item = 99) or (k = '1' and v_item = 1999)
             or (k = '2' and v_item = 2999) or (k = '3' and v_item = 3999)
             or (k = '4' and v_item = 4999) or (k = '5' and v_item = 98)
             or (k = '6' and v_item = 6999)) then
          raise exception 'fallback_wrong_slot' using errcode='22023';
        end if;
      elsif (v_slots ->> v_item::text) is distinct from k then
        raise exception 'item_wrong_slot_or_missing_catalog_entry' using errcode='22023';
      end if;
    else
      raise exception 'unknown_equipment_slot' using errcode='22023';
    end if;
  end loop;

  update public.blox_game_state
     set equipped = p_equipped, updated_at = now()
   where account_uuid = v_uid;
  return blox_private.finish_operation(
    v_uid, p_request_id, 'succeeded', jsonb_build_object('ok', true, 'equipped', p_equipped)
  );
end;
$function$;

commit;

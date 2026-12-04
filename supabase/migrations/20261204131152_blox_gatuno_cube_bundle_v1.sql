DO $migration$
DECLARE
  v_rows integer;
BEGIN
  UPDATE public.blox_game_config
     SET config = jsonb_set(
       COALESCE(config, '{}'::jsonb),
       ARRAY['products', 'bundle_132'],
       jsonb_build_object(
         'price', jsonb_build_object('currency', 'MAGICCUBE', 'amount', 1),
         'reward', jsonb_build_object('items', jsonb_build_array(133, 134, 135)),
         'duplicate_policy', 'grant_missing'
       ),
       true
     )
   WHERE config_key = 'v2:shop'
     AND is_active
     AND NOT (COALESCE(config->'products', '{}'::jsonb) ? 'bundle_132');

  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows <> 1 THEN
    RAISE EXCEPTION 'Expected exactly one active shop config row without bundle_132; changed % rows', v_rows;
  END IF;
END
$migration$;

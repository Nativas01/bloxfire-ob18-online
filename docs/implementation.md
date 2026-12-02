# Decisões da persistência V2 em revisão

## Dados existentes e escopo

O projeto existente usa `public.blox_game_state`, com saldos, `inventory integer[]`, `emote_inventory text[]` e `equipped jsonb`; leitura é feita por `blox_my_game_state()`. A candidata V2 reaproveita essa tabela e adiciona apenas `pass_state`. A migração foi executada **somente em um PostgreSQL local descartável com contas sintéticas**. Não foi aplicada ao Supabase hospedado.

O baseline mínimo de teste está em `supabase/tests/fixtures/synthetic_baseline.sql`, fora de `supabase/migrations/`; assim o Supabase CLI não o aplica como migração. Ele não contém dados reais ou IDs da conta fundadora.

## Estruturas e isolamento das configurações

1. `blox_game_config` contém regras privadas em JSON versionado. As chaves de propriedade V2 usam o prefixo `v2:` (`v2:shop`, `v2:pass`, `v2:equipment`, `v2:roulette:*`, `v2:code:*`) e não colidem com chaves legadas genéricas.
2. `blox_game_operations` registra solicitação única por conta, payload, status e resposta para idempotência.
3. `blox_game_state.pass_state` guarda estado server-side do Passe. A migração adiciona a coluna e não substitui saldos, inventário, equipamento, XP geral ou outros dados existentes.

O seed candidato usa `ON CONFLICT DO NOTHING` e deixa todas as chaves `v2:*` inativas. O rollback desativa somente `config_key LIKE 'v2:%'` e revoga execução das RPCs V2; não remove tabelas, registros ou outras configurações.

## RPCs candidatas

- `blox_purchase_v2(product_key, request_id)`: preço/recompensa server-owned, checagem de saldo e concessão atômicas.
- `blox_redeem_code_v2(code, request_id)`: códigos e limites server-side, com idempotência e prevenção de repetição.
- `blox_claim_pass_reward_v2(reward_key, request_id)` e `blox_my_pass_state_v2()`: recompensa e leitura do Passe autenticadas.
- `blox_spin_roulette_v2(roulette_key, request_id)`: resultado e débito decididos no servidor. Giros pagos ficam recusados por padrão; exigem configuração revisada `paid_enabled=true`, ausente da candidata. Sem custo e com `free_once`, o fixture permite apenas o primeiro giro grátis.
- `blox_save_my_equipment_v2(equipped, request_id)`: exige posse, valida emotes, fallback e correspondência de slot usando configuração privada.

Todas são `SECURITY DEFINER`, usam `auth.uid()`, `search_path` fixo e são executáveis somente por `authenticated`; tabelas privadas permanecem sem acesso direto de cliente.

## Passe e resultados de partida

A chave observada no jogo é `BP_KEY='blox_pass_sakura_cb1_v9_reset'`, com reset `2026-11-30`; a candidata usa esse marcador existente, não um número inventado. O cliente não envia XP para resgate. Progresso local não sincronizado ou de outra temporada não é sobrescrito e deixa o Passe online bloqueado. Não existe atestador confiável para vitória/XP; recompensas de partida e patente continuam bloqueadas online.

## Testes realizados e limites

`supabase/tests/run_embedded_postgres.py` iniciou PostgreSQL 18.6 em socket Unix num diretório temporário, executou baseline sintético, migração, seed, suíte de RPCs e rollback, depois parou e apagou o cluster. Foram exercitados compras, saldo, inventário, emotes, Passe, códigos, isolamento/autenticação via claims sintéticos, equipamentos, idempotência, bloqueio de sorteio pago, giro grátis de teste e escopo do rollback. O estado preexistente sintético permaneceu intacto.

29 testes Python estáticos e o parser pglast também passaram. O teste real encontrou e levou à correção de duas falhas de execução: uso de `jsonb_object_length` (inexistente em PostgreSQL) e reprocessamento indevido de recompensa de Passe vazia em compra comum.

O ambiente não tem `supabase` CLI nem `docker`. Assim, não foi possível subir o stack completo do Supabase Local/API/GoTrue/PostgREST. O harness usa PostgreSQL real e um shim de `auth.users`/`auth.uid()`, mas não é teste do OAuth Google, do GoTrue, da API HTTP do Supabase nem da versão 17 configurada para o stack local. Isso permanece pendente antes de qualquer consideração de produção.

Não houve acesso a produção, leitura/escrita de jogador real, operação na conta `00000001`, ativação econômica, merge para `main`, publicação no GitHub Pages ou geração de APK.

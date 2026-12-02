# BLOX FIRE V9 — persistência V2 em revisão isolada

## Isolamento

O trabalho local parte do `index.html` publicado em `main` no commit `b35994ea87a2097f1118fbc10f4dcedbc008f7f0`, SHA-256 `3edba62c577cb27925924655e6c20f581469638367c03a3323869f68b62cf477`. O arquivo original permanece salvo em `sources/` e `backups/`; a integração proposta foi colocada numa branch não-main para revisão. A `main`, GitHub Pages, APK e Supabase hospedado não foram alterados.

**Nenhuma operação foi feita em produção.** Não foram consultados, alterados ou migrados dados reais nem a conta fundadora `00000001`.

## Arquivos

- `supabase/migrations/20261202075100_minimal_authoritative_ops.sql` — migração V2 candidata; somente testes locais até revisão/autorização.
- `supabase/config/seed_source_derived_candidate.sql` — configurações V2 sob chaves `v2:*`, todas inativas; o seed usa `ON CONFLICT DO NOTHING`.
- `supabase/migrations/rollback_disable_v2.sql` — desativa apenas `config_key LIKE 'v2:%'` e revoga RPCs V2, sem apagar dados ou outras configurações.
- `supabase/tests/fixtures/synthetic_baseline.sql` — fixture de teste fora de `supabase/migrations/`, para não ser aplicada pelo migrador do Supabase.
- `supabase/tests/local_integration.sql` — usuários/dados inventados, operações testadas numa transação revertida.
- `supabase/tests/run_embedded_postgres.py` — executa migração, seed, suíte de RPCs e rollback num PostgreSQL descartável isolado por socket Unix; usa apenas UUIDs sintéticos.
- `supabase/tests/requirements-local.txt` — dependências do harness local.
- `reports/branch-review-2026-12-02.md` — resultados, limites e riscos atuais.

## Resultado atual

- 30 testes Python estáticos passaram.
- A migração e as RPCs também passaram no PostgreSQL 18.6 local descartável: preservação de estado preexistente sintético, compras, inventário/emotes, Passe, códigos, equipamento, idempotência, isolamento entre contas, RPC executada sob o role `authenticated`, acesso direto à tabela privada e chamada de RPC negados, giro pago bloqueado e rollback somente V2.
- A gramática externa dos SQLs passou no `pglast`.
- Foram corrigidos problemas que só apareceram no runtime real: `jsonb_object_length` inexistente e objeto de Passe vazio rejeitando compra comum.
- O stack completo do Supabase Local, GoTrue e OAuth não foi testado porque `supabase` e `docker` não estão instalados neste ambiente. O teste local usa PostgreSQL real com shim de `auth.uid()`; não equivale ao fluxo HTTP de autenticação do Supabase.

## Próximas validações necessárias

Antes de qualquer produção: repetir a suíte no Supabase Local/PG 17, testar login Google/GoTrue e a experiência da interface. Manter sorteios pagos desativados, não importar XP local, não sobrescrever progresso antigo do Passe e preservar os registros atuais. Migração de produção, ativação de configuração, merge na `main`, Pages e APK exigem autorizações separadas e explícitas.

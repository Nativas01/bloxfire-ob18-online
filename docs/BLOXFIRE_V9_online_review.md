# BLOXFIRE V9 — auditoria e validação técnica

Branch: `zapia/bloxfire-v9-persistence-v2-20261202` (separada da `main`). Base: `b35994ea87a2097f1118fbc10f4dcedbc008f7f0`. Nesta etapa, apenas os arquivos da branch de revisão foram corrigidos; não houve deploy nem operação em produção.

## Correções aplicadas após execução real

1. **Rollback isolado:** as configurações V2 agora vivem apenas sob chaves `v2:*`. O rollback desativa somente `config_key LIKE 'v2:%'`; não altera `shop`, `pass`, `equipment` nem outras chaves preexistentes. Ele revoga as RPCs V2 e preserva tabelas, dados e recibos.
2. **Fixture fora das migrações:** o baseline sintético foi movido para `supabase/tests/fixtures/synthetic_baseline.sql`, evitando que o Supabase CLI o trate como migração aplicável ao projeto.
3. **Colisão de configuração: todas as RPCs V2 leem apenas `v2:shop`, `v2:pass`, `v2:equipment`, `v2:roulette:*` e `v2:code:*`. O seed também cria somente essas chaves e mantém tudo inativo. Isso evita tanto colisão quanto rollback acidental de configuração de outra funcionalidade.
4. **Sorteios pagos: a RPC recusa qualquer giro que custe moeda, salvo se uma configuração V2 revisada habilitar explicitamente `paid_enabled=true`. A configuração candidata não habilita esse sinal. O teste local confirma rejeição sem débito; um giro grátis de uso único pode ocorrer no fixture e a repetição paga é recusada.
5. **Passe antigo/local: a integração não envia nem importa XP do navegador. A tela preserva e bloqueia o uso online quando detecta XP, compra, prêmio resgatado ou outro progresso local ainda não sincronizado; o estado local não é substituído silenciosamente. Uma temporada diferente também bloqueia sem reset. A chave candidata Sakura continua sendo o marcador existente `2026-11-30`.
6. **Falhas de runtime corrigidas: o teste real encontrou uso de `jsonb_object_length`, função indisponível no PostgreSQL, e um helper que reprocessava um objeto `pass` vazio como inválido numa compra comum. A migração agora conta chaves usando `jsonb_object_keys`; o helper omite `pass` quando não há recompensa de Passe.

## Testes executados em PostgreSQL isolado

Executei a migração e as RPCs contra um servidor **PostgreSQL 18.6 descartável**, iniciado em socket Unix dentro de diretório temporário. O banco foi apagado ao final. A instância tem um `auth.users`/`auth.uid()` sintético que reproduz a leitura do `sub` usado nos testes; só foram usados UUIDs de fixture. Nenhum dado remoto foi consultado.

Resultado da suíte `supabase/tests/run_embedded_postgres.py`:

- **Migração V2 executada com sucesso** sobre a base sintética.
- Dados preexistentes sintéticos (saldos, patente, nível, XP, inventário, equipamento e emotes) permaneceram iguais; a nova coluna `pass_state` recebeu `{}`.
- Seed candidato inseriu as chaves V2 como inativas; uma chave genérica `shop` preexistente e seu conteúdo permaneceram inalterados.
- **Compra de item:** débito e concessão atômicos, repetição idempotente e saldo insuficiente sem alteração de inventário/saldo.
- **Compra de emote e Passe:** concedeu emote, bloqueou compra de XP sem Passe Premium, comprou Premium com a configuração sintética e testou resgate repetido/recompensa já reivindicada.
- **Códigos:** validou resgate idempotente, limite global sintético, prevenção de resgate repetido pela mesma conta e isolamento de conta.
- **Equipamento:** aceitou item/emote possuído em slot válido; rejeitou item não possuído e slot incorreto.
- **Identidade/autorização:** RPC sem `auth.uid()` foi recusada; a conta B não leu o XP da conta A nem usou saldo dela. Além das verificações de privilégios, executei uma chamada real com `SET ROLE authenticated`: a RPC de compra autorizada funcionou via `SECURITY DEFINER`, leitura direta de configuração privada falhou e `SET ROLE anon` não pôde executar a RPC.
- **Sorteio pago:** foi recusado por padrão, sem consumir saldo nem entregar item; o teste também confirmou apenas o primeiro giro grátis e recusou a repetição paga.
- **Rollback:** desativou a chave `v2:rollback_probe`, manteve ativa e intacta a configuração `legacy:rollback_probe` e não apagou dados.
- O processo descartável foi parado e removido.

Também executei **30 testes Python estáticos**, incluindo contratos do login e das RPCs, namespace de configuração, política do Passe, geradores de patch/seed e segurança do ambiente de desenvolvimento. A gramática dos SQLs passou no parser `pglast`.

## Limite importante: não foi o stack completo do Supabase Local

Este ambiente não tem executáveis `supabase` nem `docker`; portanto, não consegui subir o stack local completo com API, GoTrue, PostgREST e configuração real do Supabase. O PostgreSQL acima é real e executou PL/pgSQL/RPCs, mas a autenticação foi simulada pelo shim local — **não é um teste de login Google/GoTrue nem da API HTTP do Supabase**. A versão testada foi PostgreSQL 18.6, enquanto o projeto de configuração local indica PostgreSQL 17. Antes de produção, ainda é necessário repetir no Supabase Local/PG 17 ou numa instância equivalente e testar o login real.

## Compatibilidade do login e dados protegidos

A inspeção estática confirmou que o fluxo existente continua usando a mesma criação do cliente Supabase, PKCE, `signInWithOAuth`, `linkIdentity`, callback `exchangeCodeForSession`, redirect de APK e `onAuthStateChange`. O patch altera o callback de persistência do equipamento para a RPC V2 e, após carregar o estado de jogo, tenta ler o Passe com a nova RPC. O teste de runtime não incluiu OAuth real, porque GoTrue não estava disponível.

A conta fundadora BLOX ID `00000001` e seu UID não aparecem nos fixtures nem foram consultados, alterados ou migrados. Não há código para importar seu estado.

## Estado, falhas restantes e riscos

- A migração, o seed e os RPCs ainda **não foram aplicados à produção**. O seed mantém toda a configuração candidata desativada.
- Nenhum merge para `main`, publicação no GitHub Pages ou APK de lançamento foi feito.
- O serviço de partidas ainda não fornece uma prova confiável de vencedor/XP; créditos de patente, moedas e XP de partida permanecem bloqueados online.
- O bônus de chance das Roletas ainda é de outra fonte; permanece desativado online. E todos os giros pagos continuam desativados por padrão.
- Códigos Firebase dinâmicos foram excluídos. Históricos de códigos estáticos que só existam no armazenamento local podem não ser recuperáveis; não há importação automática.
- Progresso local antigo do Passe é preservado, mas não se torna autoridade no servidor. Contas com progresso local não sincronizado ficam bloqueadas no Passe online até uma política segura de migração ser definida.
- Testes de UI visual, browser em aparelho, OAuth Google e APK não foram executados.

Arquivos relevantes corrigidos/adicionados nesta auditoria: `supabase/migrations/20261202075100_minimal_authoritative_ops.sql`, `supabase/migrations/rollback_disable_v2.sql`, `supabase/config/seed_source_derived_candidate.sql`, `supabase/config/published_v9_inactive_candidate.json`, `supabase/tests/local_integration.sql`, `supabase/tests/run_embedded_postgres.py`, `supabase/tests/requirements-local.txt`, `tools/build_server_config_candidate.py`, `tools/build_original_patch.py`, `tests/test_dev_safety.py` e `tests/test_source_config_candidate.py`.

**Nenhuma operação em produção está autorizada por este relatório.** Próxima etapa possível: subir o Supabase Local compatível com PG 17, executar a mesma suíte com GoTrue/PostgREST e testar OAuth sem dados reais. Migração de produção, ativação de configuração, merge/publicação e APK continuam aguardando autorizações separadas e explícitas.

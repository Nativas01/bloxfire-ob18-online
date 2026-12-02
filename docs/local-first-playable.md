# BLOX FIRE V9 — preparação do primeiro teste local jogável

## Estado e escopo

A branch de revisão agora contém um pacote de teste local isolado. O HTML publicado e os backups continuam somente leitura. Não há link para projeto hospedado, chave de produção, conta real, migração remota ou APK no processo descrito aqui.

O histórico disponível não continha a implementação SQL original de `blox_register_me`. A migration `20261202075050_local_profile_rpcs.sql` fornece uma implementação nova **somente para o stack sintético local**:

- `blox_register_me()` exige `auth.uid()`, cria um perfil por Auth user, retorna `account_uuid`, `blox_id`, `display_name`, `verified` e é idempotente.
- `blox_id` é um identificador público numérico de 8 dígitos, único; colisões são repetidas. Não é uma credencial.
- `blox_my_game_state()` carrega/cria o estado da mesma conta autenticada e retorna os nomes/formatos consumidos pelo cliente, inclusive saldos.
- `blox_lookup_player(text)` expõe somente ID, nome e verificação a usuários autenticados.
- `blox_set_my_display_name(text)` aceita 3–18 caracteres válidos para cobrir a tela de nome inicial. A tela legada de renomear perfil continua restringindo a 12. A função original não foi recuperada; esta regra é uma decisão de compatibilidade local, não prova da política histórica de produção.

O seed local ativa somente a configuração source-derived do Passe/loja e `v2:roulette:s`, com um giro grátis por conta. **Não define `paid_enabled`**. Giros pagos seguem bloqueados. O seed configura a temporada a partir da chave/reset visível no HTML publicado e não contém saldos ou inventários de jogador.

## Executar numa máquina de desenvolvimento

Pré-requisitos: Docker Desktop/Engine funcionando, Supabase CLI, Python 3 e uma cópia deste repositório na branch `zapia/bloxfire-v9-persistence-v2-20261202`. Esta sandbox de preparação não tem Docker/Podman, socket de container, Supabase CLI nem Node; portanto, os comandos abaixo ainda não foram executados aqui.

1. No clone da branch de revisão, inicie os serviços locais a partir do diretório raiz do projeto:

   ```sh
   supabase start
   supabase status
   ```

2. Faça reset **somente do banco local descartável** para aplicar as migrations e `supabase/seed.sql`:

   ```sh
   supabase db reset
   ```

   Não execute `supabase link`, `supabase db push` nem configure ref de projeto hospedado. O `project_id` local é `bloxfire-persistence-local`; a configuração não contém referência remota.

3. Copie a URL/key *publicável local* impressa pelo CLI para `dev/local-config.js`. Não use service-role/secret key. Em desktop, mantenha os endereços loopback padrão. A flag `__BLOXFIRE_PERSISTENCE_V2_ENABLED` do adaptador auxiliar continua desligada; os handlers da cópia de desenvolvimento usam o cliente local e a gate fail-closed.

4. Sirva a cópia de desenvolvimento em HTTP local:

   ```sh
   python3 -m http.server 3000 --directory dev
   ```

   Abra `http://127.0.0.1:3000`. O painel **CONTA SINTÉTICA · SUPABASE LOCAL** cria/usa e-mail/senha de teste via GoTrue local; senha não é gravada nem enviada a serviço externo. Depois do Auth, a tela só abre quando `blox_register_me` e `blox_my_game_state` respondem para a mesma identidade.

5. Confirme lobby, ID/nome, saldos e, após encerrar completamente a aba/app e abrir novamente, sessão e mesmos saldos/estado. Verifique também no Studio/PostgREST local que o mesmo Auth UID continua ligado ao perfil/estado. Este é o critério mínimo antes de qualquer APK.

## Acesso do celular à máquina de teste

O HTML de desenvolvimento usa `127.0.0.1` por padrão, que no celular apontaria para o próprio aparelho. Para teste por LAN, depois que o desktop stack estiver validado:

- Configure `__BLOXFIRE_LOCAL_SUPABASE_URL` e `__BLOXFIRE_LOCAL_ASSET_ORIGIN` em `dev/local-config.js` com o IP IPv4 privado exato da máquina de teste (`10/8`, `172.16/12` ou `192.168/16`).
- O guard permite tráfego de API/WebSocket apenas ao origin local Supabase configurado e GET/HEAD ao origin da cópia do jogo; só aceita loopback ou IPv4 privado. Hosts Supabase/Firebase públicos e qualquer outro host continuam bloqueados.
- Permita a porta local necessária apenas na rede privada de teste; nunca exponha o stack na internet.
- O repositório/branch revisado ainda não tem `gradlew`, projeto Gradle ou `AndroidManifest.xml`. Para instalar um APK, a dependência concreta é obter/localizar o projeto Android original. `127.0.0.1` não pode ser usado como backend do aparelho.

## Preparação de Passe e roleta

- `supabase/seed.sql` ativa as configs locais source-derived de loja/Passe e o pool `s`; configurações não são para executar em produção.
- Saldo sintético começa em zero. A primeira meta de autenticação/lobby/saldos não exige creditar moeda. Um teste de compras do Passe precisa de fixture de saldo para **apenas** a conta sintética local e uma execução de auditoria no DB local; nunca creditar a conta fundadora.
- A roleta `s` aceita um giro grátis. A RPC escolhe e concede o resultado server-side; o cliente anima apenas a resposta da RPC. A segunda tentativa não deve consumir saldo, pois a compra paga permanece bloqueada.
- A suite `supabase/tests/local_integration.sql` testa registros, nome de 18 caracteres, leitura de perfil/estado, compras, claims e recusa do giro pago; execute-a somente contra o banco local após iniciar o stack. Sintaxe/estáticos não substituem esta execução.

## Critérios que faltam antes de gerar APK

1. Obter ambiente com Docker/runtime e CLI e iniciar/validar Supabase Local completo (Auth, PostgREST, DB, Studio).
2. Executar migrations, seed e suite SQL em PostgreSQL 17 via Supabase Local.
3. Fazer Auth sintético real, verificar RPCs via HTTP/PostgREST, carregar lobby, fechar/abrir, confirmar sessão/UID/perfil/saldos e tráfego exclusivamente local.
4. Localizar projeto Android, definir endereço LAN do servidor, testar no aparelho; só depois avaliar autorização específica para gerar APK.

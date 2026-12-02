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

Pré-requisitos: Docker Desktop/Engine funcionando, Supabase CLI, Python 3 e uma cópia deste repositório na branch `zapia/bloxfire-v9-persistence-v2-20261202`. As instruções abaixo servem para rodar a cópia em máquina própria; esta sandbox de preparação não expõe Docker/Podman. A execução real do stack + Chromium foi concluída em runner Ubuntu e está registrada em [GitHub Actions](https://github.com/Nativas01/bloxfire-ob18-online/actions/runs/46898931793).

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

## Escopo já ligado à cópia local

- **Conta/identidade:** e-mail/senha sintéticos pelo GoTrue local; o fluxo de convidado já existente fica ligado a Auth anônimo. GoTrue persiste sessão no cliente. O perfil e o estado são isolados por `auth.uid()` e recarregados antes de liberar o lobby.
- **Convidado:** pode criar/recuperar perfil temporário e abrir o lobby. A conta anônima perde acesso ao sair/apagar dados/trocar aparelho por definição do Supabase. Compras, códigos, Passe e giros ficam bloqueados no servidor até vincular uma identidade permanente; o cliente não é a única barreira. O fluxo existente de `linkIdentity({provider:'google'})` preserva o mesmo UID se o vínculo for completado.
- **Google:** o cliente mantém OAuth/PKCE e o callback Android existentes. O provedor local está deliberadamente `enabled=false`: faltam OAuth Client ID e Client Secret próprios para ambiente de teste, e não devem ser usados os do projeto hospedado. O teste inicial funciona com conta sintética por e-mail/senha ou convidado; ativar Google requer cadastrar um cliente OAuth de teste para o endereço/callback local e inserir os segredos apenas em arquivo `.env`/variáveis não versionadas.
- **Perfil/estado:** `blox_register_me`, `blox_lookup_player`, `blox_set_my_display_name` e `blox_my_game_state` são implementações locais novas, com RLS/execução autenticada e IDs únicos. Nome inicial aceita 3–18, a tela existente de renomear segue limitando a 12. Saldos, patente, nível, XP, inventário, emotes e equipamento retornam do estado server-side. Não importamos XP do navegador.
- **Economia/inventário:** loja e emotes usam `blox_purchase_v2`; cada operação é atômica e idempotente, valida saldo e entrega de acordo com configuração server-side. Equipamentos usam `blox_save_my_equipment_v2` e verificam posse/slot. `blox_my_operation_history_v2` lista somente o histórico da própria conta; o helper de desenvolvimento expõe `window.__bloxPersistenceV2.history(limit)`.
- **Códigos:** os seis códigos estáticos presentes no cliente V9 têm config local source-derived e `blox_redeem_code_v2` controla tentativas/uso no servidor. Os códigos dinâmicos guardados no Firebase não são migrados sem lista/contrato confiável e autorização. Histórico anterior local não é importado.
- **Roletas:** pools `s`, `d`, `c` e `p` vêm do catálogo V9. `s` e `d` permitem o giro grátis definido no V9; todas têm `paid_enabled=false`. Prêmio e compensação são aplicados em transação server-side; a animação cliente só apresenta `reward_key` do servidor. O bônus de probabilidade Firebase não é copiado nem mostrado.
- **Passe Sakura:** premium, lotes de 50 níveis, reclamações individuais/coletivas e Sakura nível 100 usam RPC/config server-side e recibos idempotentes. Compra e recompensa dependem da config local aprovada derivada da fonte; XP de partidas continua bloqueado porque o cliente/broadcast não atesta resultados. A suíte testa `p_100`, inventário, equip e resgate repetido.
- **Salas/matchmaking:** nova migration local implementa as RPCs V2 de criar/listar/entrar/sair, readiness, mover slot, iniciar, fila solo e finish; tabelas/filas são privadas e acessadas pelas RPCs com usuário autenticado. Realtime privado recebe policy por membro quando a instalação local expõe `realtime.messages`.
- **Limite de combate:** a V9 troca estado de partida por broadcasts entre clientes; não há árbitro de servidor nem atestado confiável. As salas online e matchmaking podem coordenar participantes, mas vitória/derrota, patente, recompensas de partida e XP de conta/Passe não podem ser registrados como verdadeiros. O backend não cria RPC de settle que aceite `win` enviado pelo cliente.

## Bateria sintética automatizada

`supabase/tests/first_playable_integration.sql` é uma transação rollback-only com duas contas permanentes sintéticas e uma conta convidada sintética. Testa isolamento de Auth/estado, bloqueio de recompensas para convidados, compra de item, código, Passe Premium, dois skips, claim Sakura, equip, giro grátis Angelical/idempotência/recusa do giro pago, histórico, criação/entrada/início/finalização de sala e matchmaking solo entre dois perfis. A carteira de 2.000 diamantes/1.000 moedas é atribuída por `UPDATE` dentro da própria fixture SQL e desaparece no `ROLLBACK`; não existe crédito de teste no produto.

Execute também o harness com PostgreSQL descartável (requer Python, `embedded-postgres`, psycopg e binário PG; não é substituto de Supabase Local):

```sh
python3 -m pip install --user -r supabase/tests/requirements-local.txt
python3 supabase/tests/run_embedded_postgres.py
```

Isso valida PL/pgSQL/RPC, roles e cenário sintético num PostgreSQL isolado, mas **não** valida GoTrue, PostgREST, Realtime, OAuth ou WebView Android. O harness usa `crypt`/`gen_salt` determinísticos somente para permitir teste offline quando o pacote PG embutido não inclui `pgcrypto`; não é teste criptográfico. O Supabase Local usa a implementação real de `pgcrypto`. A validação web ponta a ponta já foi concluída no workflow descrito abaixo; não é validação de APK/WebView Android.

## Caminho curto para a execução web real

Foi adicionado `.github/workflows/bloxfire-local-e2e.yml`, um fluxo automático para mudanças na branch de revisão e também manualmente executável em runner Ubuntu com Docker. Ele inicia somente um stack Supabase Local efêmero, aplica migrations/seed, executa as duas suites SQL, abre `dev/` em `127.0.0.1:3000` num Chromium real e testa GoTrue signup/login, perfil/BLOX ID, compras, idempotência, equipamento, código, Passe Sakura, giro grátis Angelical, recusa de giro pago e recuperação de sessão/estado após fechar e abrir a aba do jogo. A carteira de teste é creditada diretamente apenas para o Auth UID sintético recém-criado no banco efêmero. A captura do lobby é guardada por 7 dias como artefato, sem guardar segredo da stack. O workflow também encerra a stack ao final.

A tentativa de subir o runtime nativo nesta sandbox foi bloqueada porque o supervisor tentou criar `/home/sb_1f68fa57800d4d94b6118ec1/.supabase`, caminho indisponível neste container. O caminho curto foi o workflow em runner Ubuntu com Docker: ele executou com sucesso no commit `3e3183b652aecb74132069c8cfac67629477809b`; logs e captura estão no [run concluído](https://github.com/Nativas01/bloxfire-ob18-online/actions/runs/46898931793). O workflow também roda automaticamente em mudanças relevantes da branch de revisão.

O workflow executa o jogo no Chromium headless contra o stack efêmero e encerra o stack ao final; não cria endereço público, de propósito. Para abrir a cópia no seu computador ou celular na mesma rede, rode os passos acima numa máquina com Docker + CLI; no computador abra `http://127.0.0.1:3000`. Para celular, siga a configuração LAN logo abaixo; não exponha as portas do Supabase à internet. A visualização interativa pelo navegador embutido da conversa não esteve disponível por limite de cota, mas a execução Chromium no runner foi real.

## Resultado comprovado no Supabase Local + Chromium

Run `46898931793` concluído com sucesso. O log do Chromium registrou: cadastro GoTrue com e-mail sintético; perfil e BLOX ID associados ao mesmo UID; logout/login com a mesma identidade; compras de dois itens, recibo idempotente, validação de posse/equipamento, resgate de código V9; Passe Sakura Premium + dois lotes de 50 níveis, XP server-side 10.000, claim `p_100` e equipamento das três peças; giro grátis Angelical com prêmio escolhido pelo servidor (`s101`); tentativa seguinte recusada por `paid_spins_disabled`; 12 operações no histórico; fechar a aba e abrir uma nova no mesmo perfil do Chromium, restaurando sessão, ID, saldos, inventário, equipamento e Passe. A carteira sintética final foi 1.000 BLOXCOIN e 250 BLOXDIMA, com seis itens no inventário. A conta temporária foi criada no banco local descartável do runner, e não representa usuário nem saldo de produção. Todas as roletas pagas permaneceram desativadas.

O 401 registrado antes do cadastro é a consulta do estado do Passe feita pelo cliente ainda sem sessão; os fluxos autenticados testados depois passaram. O request de logout aparece cancelado ao recarregar a aba, após o logout já ter sido respondido localmente; o login seguinte e a recuperação da sessão passaram.

## Dependências externas para o APK

1. Uma máquina de desenvolvimento com Docker (ou runtime compatível) e Supabase CLI; iniciar `supabase start` e `supabase db reset`, depois executar as suites acima e validar os endpoints Auth/PostgREST/Realtime.
2. Para Google no ambiente local: OAuth Client ID/Secret de teste e callback do Auth local autorizados. Deixar provedor desligado até os valores serem aplicados fora do Git.
3. Projeto Android Gradle/Manifest e bridge `AndroidApp.openGoogleAuth`; não estão presentes no repositório/branch. Sem isso não há como produzir ou testar um APK nesta etapa.
4. IP privado do computador que rodará o stack, livre acesso só na rede de teste, e configuração de URL da cópia em `dev/local-config.js`. Para WebView em HTTP, a política Android de cleartext e o callback deep-link precisam ser verificados no projeto Android existente antes de qualquer build.
5. Não é permitido premiar match ainda: falta árbitro autoritativo/atestado de combate. Continuam desligados XP de partida, promoção de patente e prêmios de vitória.
6. O APK encontrado no Drive (`BLOXFIRE-OB18-V9-TEST-PARALLEL.apk`, modificado em 2026-12-01) contém um `assets/www/index.html` com hash distinto do arquivo de desenvolvimento, URL Supabase hospedada e sem `__BLOX_SUPABASE_LOCAL__`/handlers V2 locais. Ele não serve como APK de teste local. No Drive não apareceu projeto Gradle, `AndroidManifest.xml`-fonte ou `gradlew`; é necessário obter os fontes do wrapper Android. APK foi inspecionado somente em leitura e não modificado.


## Atualização — 2026-12-02: candidato original da raiz

A validação foi alterada para servir `index.html` da raiz desta branch, e não `dev/index.html`. O candidato da raiz continua derivado do HTML publicado verificado; a correção foi aplicada por substituições exatas no HTML já integrado, sem reconstruir o layout. Antes desta atualização, em comparação com a transformação canônica da origem publicada, foram encontradas duas diferenças funcionais: o `finish()` do Auth do root ainda podia abrir a tela ao ignorar falha do perfil/estado, enquanto a versão gerada para `dev/` falhava fechada; e o helper inline do root não expunha o método opcional de histórico. Essas divergências foram alinhadas.

Também foram removidos do candidato root a URL e a chave publicável do Supabase hospedado. O root agora lê URL e anon key de `local-config.js`, marca o cliente como local e carrega o guard antes dos scripts do jogo. O guard só permite APIs no Supabase configurado em loopback ou IPv4 privado e GET/HEAD para os assets estáticos listados. O workflow valida que endpoint hospedado não aparece na config e que o candidato não envia requisições ao Supabase/Firebase hospedado.

O fluxo automatizado serve `.` na raiz do repositório; o helper de cadastro/login email-senha sintético é injetado apenas pelo Playwright, não incluído no HTML original nem no APK. O teste cobre o root HTML, GoTrue, perfil/BLOX ID, saldo, compras, equipamento, código, Passe, giro grátis, recusa de giro pago e fechamento/reabertura da aba. O `dev/persistence-v2.js` segue como scaffold auxiliar desligado e não é o adaptador usado pelo jogo; as chamadas efetivas V2 estão no helper inline `bloxPersistenceV2Client` do HTML.

**Isso valida o HTML root no Chromium com Supabase Local; não valida APK nem Android WebView.** O APK paralelo de Drive permanece intocado. O repo e os arquivos acessíveis ainda não contêm wrapper Android Gradle/Manifest/Java/Kotlin/keystore. A versão root local usa URL HTTP e chave vazia por padrão; o build de teste de telefone precisa preencher `local-config.js` com o IP privado e anon key do stack local e ajustar política cleartext/deep link no projeto Android original. Não permita porta do Supabase na WAN nem coloque service_role no HTML/APK.


## CI: cobertura estática do root sem fonte expandida

A revisão guarda as cópias-fonte compactadas somente como artefatos da workspace, não as expande nem as inclui na branch. O workflow, por isso, executa um teste estático dedicado ao HTML candidato da raiz (`tests/test_root_candidate_safety.py`) em vez dos testes legados que dependem de `sources/*.html` descompactados. Os demais 38 testes de regressão foram executados localmente contra a workspace completa, mas a validação da integração web exige ainda o workflow e o runner Playwright.

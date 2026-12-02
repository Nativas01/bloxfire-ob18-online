# BLOX FIRE V9 — relatório de integração e bloqueios

Data: 2026-12-02 (America/Sao_Paulo)
Branch: `zapia/bloxfire-v9-persistence-v2-20261202`

## Resultado executivo

A integração **não pode ser declarada pronta para teste prático no celular** neste ambiente. O Supabase Local completo não pode ser iniciado: não há Supabase CLI, Docker, Podman nem socket de container. Não há serviços locais respondendo nas portas configuradas para API, banco ou Studio. Não houve conexão com Supabase hospedado.

Foi corrigido o fluxo do patch proposto para ser fail-closed: a tela de jogo e o evento `blox-auth-ready` só são liberados após `blox_register_me` e `blox_my_game_state` retornarem sucesso. O login OAuth ainda não foi executado contra GoTrue.

## RPCs legadas: recuperação e compatibilidade

A revisão consultou apenas artefatos locais da workspace e arquivos-fonte versionados; não consultou catálogo nem dados do Supabase hospedado.

- `blox_my_game_state()`: há definição local em arquivo SQL histórico. Ela exige `auth.uid()`, cria o registro de estado ausente e devolve JSON com identidade pública/perfil, saldos, patente, nível, XP, inventário, emotes, equipamento e metadados. O mesmo arquivo envolve a função em SQL que também contém alterações de dados da conta fundadora; por segurança, **esse arquivo não deve ser aplicado integralmente**. A função isolada ainda precisa ser comparada com o schema/configuração exatos do projeto local antes de uso.
- `blox_set_my_display_name(p_display_name text)`: há definição local. Aceita nome de 3 a 12 caracteres e atualiza `blox_profiles` do usuário autenticado. O cliente atual valida 3 a 18 caracteres e pode tratar um erro dessa RPC como não fatal durante a leitura do perfil: há incompatibilidade que precisa de decisão/ajuste antes do teste de nome. Não alterei nomes existentes nem modifiquei essa regra.
- `blox_save_my_equipment(p_equipped jsonb)`: há definição local e valida posse de itens/emotes antes de salvar. O artefato SQL ao redor inclui outras alterações de dados, então não foi aplicado. A candidata V2 faz validação adicional de catálogo/slot e é a chamada proposta pelo patch.
- `blox_register_me()`: aparece como chamada no cliente, mas **não foi encontrada uma definição SQL local** nem histórico de migração no repositório. O cliente espera um perfil contendo ao menos `account_uuid` e `blox_id`; não é seguro inventar algoritmo de alocação, constraints, proteção de unicidade ou política de criação sem a definição original.
- `blox_lookup_player(p_blox_id)`: chamada pelo UI e necessária para busca pública de perfil, mas a definição SQL não foi recuperada localmente.
- O HTML tem também RPCs de salas (`blox_create_room`, `blox_join_room`, `blox_room_state`, `blox_start_room`, `blox_leave_room`) e Realtime. Elas não são necessárias para autenticar/carregar o estado econômico, mas o jogo online/multiplayer depende delas. Não foram auditadas nem implementadas por esta integração V2.

A V2 depende da tabela existente `public.blox_game_state` e das colunas usadas no baseline sintético. A migração V2 **não** define nem substitui as RPCs legadas acima. Sem recuperar `blox_register_me` e confirmar o schema/RPCs legados completos, não há como comprovar compatibilidade ponta a ponta do login e perfil sem inventar comportamento.

## Alteração segura efetuada

No gerador `tools/build_original_patch.py`, `finish(session)` antes ignorava retornos `{ok:false}` de leitura de perfil/estado e podia abrir o jogo. Agora o patch:

1. deixa `__BLOX_ACCOUNT_READY` falso durante a validação;
2. exige sucesso explícito do perfil e do estado;
3. exibe mensagem de falha e mantém o gate fechado se qualquer leitura falhar;
4. só então abre o gate, marca a conta pronta e emite `blox-auth-ready`.

O patch foi regenerado a partir do HTML original com SHA-256 esperado; o arquivo-fonte original e backups não foram alterados. A alteração foi validada estaticamente, não em navegador/Android/GoTrue.

## Estado do Supabase Local e dependências

- `supabase/config.toml` declara PostgreSQL major version 17 e ports locais 56432/56433; contém cadastro desativado e não inclui a URI `bloxfireonline://auth/callback` na allow-list.
- Este container não possui `supabase`, `docker`, `podman`, `psql`, `postgrest` ou `gotrue`, nem socket Docker/Podman. Os endpoints locais de API/db/Studio configurados não responderam.
- O PostgreSQL descartável 18.6 usado na etapa de auditoria anterior executa SQL/RPCs, mas não substitui o Supabase Local PG17/GoTrue/PostgREST. Não o conto como teste de login real.
- Para OAuth Google serão necessários Provider Google habilitado no Auth local, OAuth Client ID/secret de teste no ambiente local, URI de callback do Supabase no Google Console, allow-list local para callback web e deep link Android registrado no app. Segredos não podem entrar no HTML/APK.
- Para executar no telefone será necessário host local alcançável na mesma rede (não `127.0.0.1` do celular), regra de firewall e configuração de cleartext/HTTPS adequada ao Android. Nenhum endpoint hospedado pode entrar no bundle.
- A workspace não contém projeto Android/Gradle/Manifest; assim, não há neste repositório material suficiente para validar deep link ou montar APK. APK segue explicitamente fora do escopo atual.
- `patches/persistence-v2-original.patch` é um patch de revisão sobre o HTML publicado e **mantém a configuração de serviço que já existe no original**; não é artefato seguro para empacotar como teste. `dev/index.html` aponta apenas para loopback e usa chave placeholder, mas o adaptador V2 dessa cópia permanece desativado e desconectado dos handlers. Portanto, ainda não há um bundle de jogo funcional, local-only e seguro para APK.

## Testes e evidências

- Após a alteração do gerador, rodei os **30 testes Python** da branch: todos passaram. Foram adicionadas as asserções que garantem que o gate e `blox-auth-ready` vêm somente depois da leitura bem-sucedida do perfil/estado.
- O gerador produziu novamente `patches/persistence-v2-original.patch`; verificou o hash do HTML-fonte e não reescreveu o original.
- A suíte PostgreSQL 18.6 executada anteriormente passou nas RPCs V2 com fixtures sintéticas, roles reais do PostgreSQL e rollback limitado ao namespace `v2:*`. Essa evidência não cobre GoTrue, PostgREST ou integração web.
- **Não executados nesta etapa:** Supabase Local completo/PG17; contas no GoTrue; login Google/PKCE/deep link; chamada HTTP PostgREST; perfil real carregado; renovação/reconexão de sessão; compra, equipamento, emotes, códigos ou reinício do app através do jogo; duas contas via API; APK; teste no celular.
- Nenhum teste desta etapa conectou ao Supabase hospedado. Nenhum dado de jogador foi usado.

## Arquivos alterados nesta atualização

- `tools/build_original_patch.py` — gate fail-closed para perfil/estado.
- `tests/test_dev_safety.py` — teste estático da ordem e do bloqueio do gate.
- `patches/persistence-v2-original.patch` — patch regenerado do HTML original (não aplicado ao publicado).
- `reports/branch-integration-blockers-2026-12-02.md` — este diagnóstico.

## Proteções e situação

- Nenhuma migração foi executada no Supabase hospedado; nenhuma configuração hosted alterada.
- Nenhum merge na `main`, publicação no GitHub Pages ou APK foi realizado.
- Sorteios pagos continuam desativados.
- A conta fundadora `00000001` não foi consultada nem alterada durante esta etapa. Arquivos SQL históricos que contêm instruções dirigidas a essa conta não foram aplicados.
- A `main` permanece inalterada; qualquer atualização técnica desta etapa fica exclusivamente na branch de revisão.

## Conclusão

Etapa **bloqueada/incompleta** para os critérios do usuário. O caminho fail-closed foi endurecido, mas não é possível comprovar a integração completa sem infraestrutura de containers/Supabase Local, definição original de `blox_register_me`, confirmação do schema/RPCs legados e execução real de GoTrue/PostgREST. Não gerar APK nem tratar login como validado. Próximo passo exige ambiente local compatível e recuperação autorizada da definição faltante sem consultar a conta fundadora nem produção.

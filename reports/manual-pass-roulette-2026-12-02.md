# BLOX FIRE V9 — relato de teste manual do Passe Sakura e diagnóstico da roleta

Data do registro: 2026-12-02 (America/Sao_Paulo)
Fonte do relato: usuário, teste manual no APK atual. Este relatório não acessa conta ou backend remoto.

## Resultado informado pelo usuário — Passe Sakura

O usuário relatou que no APK atual funcionaram:

- Compra do Passe Premium por 250 diamantes.
- Compra de dois lotes de 50 níveis, por 400 diamantes cada.
- “Coletar tudo” e coleta das recompensas.
- Recebimento da skin principal Sakura.
- Total de gasto relatado: 1.050 diamantes (250 + 400 + 400).

Isso registra **funcionamento observado pelo usuário no APK atual**. Não confirma, por si só, se a versão é online, se as transações chegaram a um backend, se a skin/níveis persistiram ao fechar e abrir o app ou se o saldo remoto foi debitado. O assistente não teve acesso ao aparelho, à instalação, ao log de rede nem a uma conta de teste remota/local; esses pontos permanecem sem verificação independente.

## Comparação com a implementação V2 da branch

O patch gerado em `tools/build_original_patch.py` propõe chamadas a `blox_purchase_v2` para Passe Premium e lotes de 50 níveis e a `blox_claim_pass_reward_v2` para reivindicar recompensas. Após cada operação, o wrapper pede `blox_my_game_state` para atualizar saldos/inventário e carrega `blox_my_pass_state_v2`. O coletor sequencial espera o resgate de cada faixa antes de avançar. O prêmio premium de nível 100 é concedido pela configuração server-side como IDs `[112,113,114]`; a confirmação do popup não adiciona a skin localmente. O XP local por partidas está bloqueado no patch online.

Essas são propriedades do patch/candidato, não evidência de que o APK testado contém essa versão. Na branch, as configurações server-side do Passe permanecem candidatas/inativas; nenhuma foi ativada em Supabase Local ou hospedado. O teste manual não veio acompanhado do SHA/build, logs de chamadas RPC ou resposta de estado que permita provar o caminho online. Assim, o resultado é positivo como teste funcional manual, mas **não classificado como teste de integração server-authoritative**.

O HTML original não foi modificado; o Passe não foi alterado nesta investigação.

## Persistência e risco de duplicidade/inconsistência

- Fechar/reabrir: **não testado nem verificável remotamente**. Necessita repetir no mesmo APK com rede controlada e conta de teste, registrar saldo/estado antes e depois no backend de teste e comparar após reinício completo do processo.
- No caminho legado, compra, XP, claim e marcadores do Passe vivem no estado local/browser (`localStorage`, incluindo `BP_KEY`/`mc_hud`). Isso pode persistir no mesmo aparelho, mas não prova persistência remota e pode divergir entre instalações/dispositivos.
- No patch V2, compras e claims são transações server-side com recibos idempotentes e locks. O estado de claims impede receber novamente uma recompensa já reivindicada, e saldo/itens são lidos do servidor. Essas proteções foram testadas em PostgreSQL isolado com fixtures, mas ainda não por HTTP/GoTrue no jogo.
- A configuração V2 candidata bloqueia segunda compra Premium se a conta já estiver premium e bloqueia mais compra de XP quando o Passe alcança 10.000 XP; compra de 50 níveis aplica no máximo até esse teto. Isso reduz repetição indevida no caminho server-side, mas não demonstra o comportamento do APK observado.
- Risco residual: se o APK atual mistura um caminho local com sincronização de perfil/estado remoto, um saldo/recompensa local pode ser substituído pelo snapshot remoto após login ou continuar localmente sem ser persistido. Só logs e comparação do banco local sintético podem determinar qual caminho o APK usou.

## Diagnóstico da roleta “Angelical”/“Anjo Royale”

No HTML V9 a roleta se chama `ANJO ROYALE` e usa a chave `SR_TAB='s'`. Pool local: 5 calças Angelical, cada uma com 11% (soma 55%), e prêmios de diamantes de 50/20/10 com 3%/15%/27% (soma total 100%). O pool é coerente com os pesos declarados na fonte.

No patch V2, o handler envia `p_roulette_key='s'` a `blox_spin_roulette_v2` e procura na resposta `reward_key` na lista local. As chaves do candidato (`s101`, `s107`, `s108`, `s115`, `s116`, `d50`, `d20`, `d10`) coincidem com as chaves do HTML. A evidência estática não mostra divergência de mapeamento para os prêmios Angelical.

O bloqueio demonstrável é de ativação/eligibilidade no servidor:

1. O seed candidato `v2:roulette:s` está com `is_active=false`, como todas as demais configurações. Com esse estado, a RPC retorna `roulette_not_configured`.
2. Mesmo se o seed inativo for aplicado sem uma etapa explícita de ativação, o giro grátis único (`free_once=true`) pode ser permitido, mas giros subsequentes são pagos e a função exige `paid_enabled=true`. A candidata omite essa chave e o handler/RPC retornará `paid_spins_disabled` para giros pagos.
3. O patch registra esses retornos como erro mostrado no jogo e não concede prêmio localmente. Portanto, enquanto essa configuração permanecer inativa e sem autorização/configuração revisada de giros pagos, a roleta Angelical não pode funcionar como roleta online de giros pagos. Giros pagos devem continuar desabilitados conforme a regra atual.

Não recebi nesta mensagem o texto/código exato do “erro conhecido”, nem acesso ao APK ou telemetria. Assim, a causa acima é confirmada no código/estado candidato do caminho online, mas não foi possível atribuir com certeza a mensagem visual específica do APK atual a esse caminho. No HTML legado, giros pagos ainda são sorteados e debitados no cliente; o grátis depende do retorno Firebase `MPF.sorteFree`. Falha nesse Firebase também pode gerar “SEM CONEXÃO · TENTE DE NOVO”, mas não foi reproduzida.

## Próximo passo concreto

1. Registrar versão/SHA do APK observado e capturar texto do erro, log e resultado de rede da roleta, sem incluir conta fundadora ou dados reais.
2. Disponibilizar Supabase Local completo/PG17, GoTrue e PostgREST em máquina com runtime de containers; manter host local e credenciais de teste exclusivas. A branch atual não contém o projeto Android necessário para identificar/buildar o APK.
3. Criar fixtures sintéticas, confirmar as RPCs legadas e executar a integração no Supabase Local.
4. Com autorização separada e revisão de segurança, configurar a roleta `s` somente no ambiente de teste. Para evitar cobrar prêmio real ou contradizer a restrição de giro pago, manter `paid_enabled` ausente e testar apenas o giro grátis configurado; se for indispensável testar compra de giros, primeiro obter aprovação explícita de produto, preço, odds e contexto estritamente sintético/local.
5. Comparar saldos, XP, claims e inventário no servidor de teste antes/depois, depois encerrar e reabrir a sessão. Preservar o Passe Sakura atual; não alterar seus handlers sem uma falha reproduzida e correção revisada.

## Escopo e proteções

- Nenhum código do jogo ou configuração foi editado para esta investigação; só este relatório foi acrescentado à documentação da branch.
- HTML original e backups intactos; `main` sem alteração.
- Nenhuma operação em produção nem conexão com o Supabase hospedado.
- Nenhum APK gerado/publicado; nenhum merge.
- Conta fundadora BLOX ID `00000001` não consultada nem alterada.
- Passe Sakura preservado; sorteios pagos continuam desativados.

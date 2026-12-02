# BLOX FIRE original — preparação local da integração V2

## Escopo e estado

O alvo jogável é **somente `index.html` na raiz**, baseado no HTML original publicado em `main` (`b35994ea87a2097f1118fbc10f4dcedbc008f7f0`, SHA-256 `3edba62c577cb27925924655e6c20f581469638367c03a3323869f68b62cf477`). A integração V2 foi preparada nesse arquivo existente. Não se usa `dev/index.html` nem um segundo jogo como substituto. Os backups compactados preservam os originais.

Toda alteração está nesta branch de revisão, sem merge em `main`, publicação, conexão a Supabase hospedado ou mudança de conta real. O seed e as migrations são somente para Supabase Local; não use `supabase link` ou `supabase db push`. Nenhum script executa `supabase db reset`.

A migração de perfil local fornece `blox_register_me`, `blox_lookup_player`, `blox_set_my_display_name` e `blox_my_game_state` para identidades sintéticas. Nome inicial 3–18 caracteres é uma regra temporária local; a tela legada de renomeação continua em 12. A configuração V2 no seed é de origem e continua sujeita à revisão dos valores. Giros pagos permanecem desativados, resultados/XP de partida não são aceitos do cliente e não há settlement confiável de partidas.

## Abrir o BLOX FIRE original no celular pela LAN

`tools/start_phone_test.py` prepara a conexão usando **o próprio `index.html` da raiz**:

1. Na máquina com o clone desta branch, instale/abra Docker e Supabase CLI. Instale o driver necessário: `python -m pip install -r supabase/tests/requirements-phone.txt`.
2. Execute `python tools/start_phone_test.py` a partir do clone. O script inicia Supabase Local, aplica migrations pendentes somente com `supabase migration up --local`, reaplica as linhas de configuração `v2:*` e gera `local-config.runtime.js` ignorado pelo Git, com endpoint e chave publicável obtidos daquele stack. Não grava `service_role`, não reseta o banco nem toca no estado das contas.
3. O script descobre um IPv4 privado, cria um relay TCP para o API local vinculado **apenas** a esse IP (porta 54322) e serve uma lista restrita de arquivos do projeto original em HTTP no mesmo IP (porta 3000). Não publica endereço externo. O arquivo apresentado é `http://IP-PRIVADO-DO-PC:3000/`, que responde com `index.html` da raiz. Mantenha telefone e computador na mesma Wi‑Fi; permita portas 3000 e 54322 apenas na rede privada se o firewall pedir. Pare o servidor com Ctrl+C; o runtime config temporário é removido.
4. Se o IP automático estiver errado, escolha o IPv4 privado do adaptador Wi‑Fi e execute com `BLOXFIRE_LAN_IP=192.168.x.x python tools/start_phone_test.py` (troque pelo IP real). O script recusa IP público.

O runtime config contém somente a chave publicável emitida pelo Supabase Local. A configuração versionada calcula endpoints loopback para desktop e usa o host IPv4 privado da página quando ela é aberta no telefone. O guard permite somente o API configurado, a origem privada do jogo para GET/HEAD e alguns CDNs estáticos necessários; Supabase/Firebase hospedado e outros destinos são bloqueados. O servidor web da preparação só entrega `index.html` e os três arquivos locais de configuração/guard, não a pasta de migrations, backups ou ferramentas.

O script de LAN foi preparado no repositório, mas não foi executado nesta sandbox: ela não tem Docker/Supabase CLI instalados e não está na sua Wi‑Fi. A rede do seu PC, firewall e acesso real pelo telefone precisam ser conferidos quando você rodar o script. Não alego que o teste no celular já ocorreu.

## Limitação de autenticação antes do teste pessoal da V2

A tela original oferece convidado e OAuth Google; ela não tem cadastro/login por e-mail e senha. O Supabase Local mantém Google OAuth desligado até existir um OAuth Client ID/Secret de **teste** e callback autorizados. A conta convidada permite abrir o lobby, mas compras, códigos, Passe, equipamento e roletas econômicas exigem conta permanente. Não vou adicionar painel de teste nem mudar a interface original para contornar isso. Além disso, OAuth PKCE pode exigir WebCrypto em contexto seguro: a URL LAN atual é HTTP, portanto o login Google no navegador do telefone ainda não está comprovado e pode exigir HTTPS confiável no aparelho e callback Google compatível.

Então a LAN pode servir a tela original, mas para você testar essas operações na conta permanente pelo fluxo original é necessário configurar OAuth local de teste, com callback compatível com o endereço LAN que o telefone usará. Não use credenciais OAuth do Supabase hospedado. Sem essa configuração, fica bloqueada a autenticação permanente pela UI original; não se deve confundir os testes automatizados com helper sintético com uma sessão feita pela interface do jogo.

## Cobertura automática existente — não é teste no celular

Run GitHub Actions `46909513759` passou no Chromium com Supabase Local efêmero e abriu a raiz `index.html`: cadastro/login sintético via helper injetado somente pelo Playwright, perfil/BLOX ID, compras, código, Passe, giro grátis, recusa de giro pago e recuperação após reabrir a página. As duas suítes SQL passaram; não houve tráfego para Supabase/Firebase hospedado. O helper de teste está em `supabase/tests/fixtures/local-test-auth.js` e não é carregado pelo jogo original.

Isso valida operações/rpc e reabertura do HTML raiz no Chromium. Não valida o fluxo OAuth real da tela original, interação manual completa, aparelho físico, Android WebView, APK, nem settlement de partida. A conta fundadora `00000001` não foi usada.

## Android

O repositório ainda não contém o projeto Android original (Gradle/Manifest/Activity/WebView/bridge/assinatura). Nada foi compilado ou assinado. Não gerar wrapper paralelo nem APK até localizar as fontes e identificar pacote/chave de assinatura do app instalado.

# Bloqueios da integração BLOX FIRE original — estado revisado em 2026-12-02

- O arquivo jogável-alvo é somente o `index.html` da raiz, modificado na branch de revisão em cima do HTML original publicado. A `main` e backups permanecem preservados.
- A validação automatizada final da raiz, no Chromium com Supabase Local efêmero, passou no run `46909513759` (commit `e7e23268f445e53440db284d8c0fd8fdb3baa40c`). Este run usa helper de Auth sintético injetado pelo Playwright; não é login pelo fluxo visual original nem teste no celular.
- A branch prepara o acesso LAN ao jogo original com `tools/start_phone_test.py`, runtime config local ignorada e proxy preso ao IPv4 privado. Esse script ainda precisa ser executado na máquina do usuário e validado na mesma Wi‑Fi/firewall.
- Para testar operações econômicas pela UI original falta configurar um OAuth Google de teste próprio: a tela original não oferece e-mail/senha, o provider local Google está desligado e contas convidadas não podem fazer compras/códigos/Passe/giros. Não adicionar UI alternativa sem autorização.
- O projeto Android original/Gradle/Manifest/Activity/assinatura não está no repositório. Nenhum APK foi gerado ou instalado.
- A migração autoritativa de resultados de combate continua bloqueada sem árbitro confiável; XP, patente e recompensas por vitória não podem aceitar resultados enviados pelo cliente.
- O script não chama `supabase link`, `supabase db push` nem `supabase db reset`; apenas inicia o stack local, aplica migrations pendentes localmente e sincroniza configurações `v2:*`.

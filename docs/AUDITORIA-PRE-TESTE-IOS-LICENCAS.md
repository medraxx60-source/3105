# Auditoria pré-teste — integração de licenças iOS

Data: 2026-12-09  
Branch analisada: `feat/firesix-branding`  
Projeto Supabase: `tiaogsfbvxyzfpkvchhs`

## Escopo verificado

- Fluxo de inicialização e bloqueio no `ThreeOneOSFive/App.swift`.
- Requisições iOS para a Edge Function `check-license`.
- Implementação da Edge Function versionada no GitHub e função SQL RPC no Supabase.
- Tabelas, RLS e permissões de `licenses` e `license_events`.
- Inclusão do arquivo Swift no target Xcode e workflow de IPA sem assinatura.
- Existência de traduções da tela de ativação em pt-BR.
- Estado recente do GitHub Actions.

## Resultado resumido

A arquitetura principal está conectada: o app chama `/functions/v1/check-license`; a Edge Function valida o formato da solicitação, calcula hashes e chama `public.check_license` usando a chave de serviço no servidor. A função SQL consulta a tabela `licenses`, vincula o dispositivo na primeira ativação e devolve o estado. A tela principal só é exibida quando `LicenseManager.isLicensed` fica verdadeiro.

A auditoria estática encontrou pontos que devem ser tratados ou observados antes de considerar a integração aprovada.

## Achados

### A1 — Importante: resposta ativa sem ID pode liberar acesso sem persistência

Em `App.swift`, quando o HTTP é 200 e o JSON informa `status == "active"`, o código só salva no Keychain se `license_id` estiver presente. Se o servidor retornar `active` sem `license_id`, o app ainda define `isLicensed = true`. A resposta atual da função SQL inclui o ID, mas o cliente deve falhar fechado se esse campo faltar ou não for UUID válido.

**Recomendação:** exigir `license_id` válido e salvar no Keychain antes de definir `isLicensed = true`.

### A2 — Médio: estado device_mismatch pode ser reportado como invalid

Na função SQL `public.check_license`, o caminho de validação procura a licença com `id = p_license_id AND device_id = p_device_hash`. Se o ID existir, mas estiver associado a outro dispositivo, a consulta não encontra a linha e retorna `invalid`; portanto, o teste posterior que retorna `device_mismatch` não alcança esse caso.

**Impacto:** o acesso continua negado, mas a mensagem específica de dispositivo vinculado a outro aparelho pode não aparecer.

**Recomendação:** localizar pelo ID primeiro e comparar o hash do dispositivo em seguida.

### A3 — Atenção: endpoint público sem JWT

A Edge Function `check-license` está ACTIVE com `verify_jwt = false`. Isso é compatível com o app que não possui sessão de usuário Supabase, mas significa que o endpoint aceita chamadas sem JWT. A chave `service_role` é lida apenas no servidor e não aparece no código iOS; manter isso assim.

**Recomendação antes de produção:** adicionar limitação de requisições/abuso e monitoramento. Não colocar a chave `service_role` no IPA, no painel web ou no GitHub.

### A4 — Atenção: persistência do Keychain depende da identidade de assinatura

O app usa Keychain para o ID da licença e o token do dispositivo. A persistência entre reinstalação/atualização depende de o IPA ser assinado de forma consistente, mantendo o mesmo identificador do app e o mesmo grupo/acesso de Keychain. Uma nova assinatura ou equipe de assinatura pode impedir a leitura dos itens antigos.

**Recomendação:** nos testes, usar o mesmo método/certificado de assinatura em todas as instalações e testar atualização por cima antes de apagar o app.

### A5 — CI ainda não comprovou o build da revisão atual

O workflow `Build unsigned IPA` está configurado para a branch `feat/firesix-branding`. A execução criada para o commit que adicionou a Edge Function estava em estado `queued` na última consulta; portanto, ainda não é evidência de build aprovado. Uma execução anterior dessa branch aparece como cancelada.

**Recomendação:** aguardar a execução atual terminar com sucesso e conferir o artefato `3105-unsigned-ipa`.

## Itens conferidos positivamente

- `App.swift` contém tela de ativação, chamada POST, armazenamento do ID da licença e validação ao abrir.
- A URL usada pelo app aponta para o projeto Supabase correto e para a função `check-license`.
- O target Xcode `3105` inclui `App.swift` no grupo de fontes.
- A função Edge `check-license` está ACTIVE no Supabase.
- A função SQL `public.check_license(p_key_hash text, p_license_id uuid, p_device_hash text)` existe e retorna JSON com estado, ID e vencimento quando ativa.
- As tabelas `licenses` e `license_events` têm RLS habilitado e não há políticas RLS abertas; os grants consultados para essas tabelas estão restritos a `service_role` e `postgres`.
- A tela de licença tem textos em português brasileiro.
- O workflow de IPA empacota o app com `CODE_SIGNING_ALLOWED=NO`, ou seja, gera artefato sem assinatura.

## Roteiro mínimo para o primeiro teste no iPhone

1. Esperar o workflow desta branch terminar em sucesso.
2. Baixar o artefato e assiná-lo pelo mesmo método usado para instalar o app no iPhone. O IPA produzido pelo workflow é sem assinatura.
3. Instalar e abrir sem licença no Keychain: deve permanecer na tela de ativação.
4. Ativar uma licença de teste disponível: deve liberar a Home e persistir o `license_id`.
5. Encerrar e reabrir: deve validar a licença existente sem pedir a chave novamente.
6. Bloquear a licença no painel, reabrir o app com internet: deve negar acesso.
7. Testar uma chave inexistente e outra vinculada a dispositivo diferente: ambas devem negar acesso; registrar a mensagem exibida.
8. Repetir a abertura sem internet: o app deve permanecer bloqueado (fail closed).
9. Registrar o resultado de cada teste sem compartilhar chaves, tokens ou dados secretos.

## Limites

Esta é uma auditoria estática do código e da configuração acessível, mais consultas de metadados/estrutura do Supabase. Não executei um build Xcode local, não instalei o IPA, não fiz ativação real com uma chave e não validei os fluxos em um iPhone. Portanto, conexão operacional ponta a ponta e aprovação dos sete cenários ainda dependem dos testes de dispositivo.

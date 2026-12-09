# FireSiX iOS — roteiro de validação de licenças

Branch de teste: `feat/firesix-branding`

Este roteiro cobre os sete cenários da integração iOS. A compilação do IPA, por si só, não comprova a comunicação com o Supabase nem a persistência no Keychain; os cenários abaixo precisam ser executados em um iPhone com a função `check-license` implantada no projeto Supabase.

## Pré-requisitos

- Confirmar que `check-license` está implantada no projeto Supabase configurado em `ThreeOneOSFive/App.swift`.
- Preparar chaves de teste: uma ativa, uma inexistente/inválida e uma bloqueada. Não registrar chaves reais nos logs nem neste documento.
- Instalar o IPA gerado a partir desta branch e anotar o número do workflow/commit utilizado.
- Para testar persistência, manter o mesmo dispositivo e não apagar os dados do app entre as etapas.

## Casos de teste

| ID | Cenário | Procedimento | Resultado esperado |
|---|---|---|---|
| LIC-01 | Build | Executar **Build unsigned IPA** nesta branch. | Xcode conclui o target `3105` sem erros e o artefato IPA é publicado. |
| LIC-02 | Conexão | Abrir o app com conexão ativa e observar a validação inicial. | O app envia POST para `check-license`; resposta HTTP/JSON é tratada sem travar a interface. |
| LIC-03 | Licença válida | Ativar uma chave de teste válida. Fechar e abrir o app. | A função retorna `active`; o app guarda o `license_id` e libera o conteúdo. |
| LIC-04 | Licença inexistente | Informar uma chave inexistente/inválida. | O app permanece na tela de ativação e apresenta mensagem de licença inválida; não libera o conteúdo. |
| LIC-05 | Licença bloqueada | Tentar ativar ou validar uma licença bloqueada no Supabase. | O app permanece bloqueado, informa o estado e remove do Keychain o ID que não pode mais ser usado. |
| LIC-06 | Persistência | Após ativação válida, encerrar o app e consultar novamente a licença sem reinstalar/apagar dados. | O ID é recuperado do Keychain e enviado para validação; não é solicitado inserir a chave novamente se a licença continuar ativa. |
| LIC-07 | Reinicialização | Reiniciar o iPhone, abrir o app com internet e depois repetir sem internet. | Com internet, o estado é revalidado no servidor. Sem internet, o app falha fechado e não libera acesso sem validação atual. |

## Critérios de aprovação

- Nenhum cenário sem licença ativa pode abrir a área principal.
- Resposta de erro, timeout, JSON inválido ou falha de Keychain nunca deve conceder acesso.
- A licença é validada no servidor; o estado local não substitui a validação remota.
- O identificador persistido é o UUID `license_id`, não a chave digitada.
- Registrar para cada caso: aprovado/reprovado, versão do iOS, commit do app, horário e status HTTP (sem incluir chaves ou tokens).

## Limite desta etapa

Este arquivo é o roteiro de QA. Os testes LIC-02 a LIC-07 dependem da execução no dispositivo e de dados de teste controlados no Supabase; não são considerados aprovados apenas porque o código compila.

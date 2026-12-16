# FireSiX Patch Builder — app de teste controlado

## Objetivo

O projeto `PatchBuilderTestApp` é um app iOS separado, com Bundle ID fixo `com.firesix.patchtest`. Ele valida a importação de pacotes `.3105` e aplica arquivos somente no sandbox Documents do próprio app.

## Estrutura do ZIP para gerar um pacote

A geração atual aceita somente arquivos sob este prefixo:

```text
Application/
└── com.firesix.patchtest/
    └── Assets/
        ├── exemplo.txt
        └── imagens/
            └── teste.png
```

O caminho relativo armazenado no pacote será, por exemplo, `Assets/exemplo.txt`. Embora o analisador identifique estruturas `AppGroup/`, a geração para App Group ainda não está habilitada.

## Fluxo manual

1. Abra o Patch Builder pela prévia da branch.
2. Selecione um ZIP com a estrutura acima.
3. Confira os arquivos analisados e informe o nome do projeto.
4. Gere e baixe o pacote `.3105`.
5. Compile e execute `PatchBuilderTestApp` no Xcode Simulator.
6. No app, importe o pacote baixado.
7. Confira o projeto e a quantidade de regras.
8. Toque em **Aplicar no sandbox de teste**.
9. O app grava os arquivos em `Documents/FireSiXPatchTest/`, relê os arquivos e compara SHA-256.

## Validação automatizada

O workflow `.github/workflows/patch-builder-codec.yml` executa:

- pacote gerado pelo codec JavaScript e validado pelo codec Swift original;
- pacote gerado pelo codec Swift e reaberto pelo próprio codec;
- build do app iOS para Simulator;
- instalação e execução no iOS Simulator;
- importação do fixture, decode nativo, aplicação no sandbox e leitura do payload;
- verificação do marcador `SMOKE_TEST_OK`.

A execução #18 (run ID `49692465102`, commit `2350549`) concluiu com sucesso em todas as etapas, incluindo o teste ponta a ponta no Simulator. O artefato `FireSiX-PatchBuilder-codec-roundtrip` foi publicado pelo workflow.

## Limites atuais

- O app de teste rejeita pacotes protegidos por senha.
- O app e o gerador aceitam somente `com.firesix.patchtest`.
- A aplicação não procura containers de outros apps e não altera aplicativos instalados.
- UnityFS é reconhecido e tem o cabeçalho inspecionado; não há extração nem conversão.
- A validação automatizada usa fixtures controladas. Ainda é necessário executar uma bateria específica de ZIPs malformados, limites, diretórios especiais e casos de compatibilidade real antes de considerar o parser pronto para produção.

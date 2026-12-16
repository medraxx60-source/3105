# FireSiX Patch Builder — app de teste controlado

## Objetivo

O projeto `PatchBuilderTestApp` é um app iOS separado, com Bundle ID fixo `com.firesix.patchtest`. Ele serve para testar importação de pacotes `.3105` e aplicação de arquivos somente no sandbox Documents do próprio app.

## Estrutura do ZIP para gerar um pacote

O painel aceita geração somente quando todos os arquivos estão sob o prefixo abaixo:

```text
Application/
└── com.firesix.patchtest/
    └── Assets/
        ├── exemplo.txt
        └── imagens/
            └── teste.png
```

O caminho relativo armazenado no pacote será, por exemplo, `Assets/exemplo.txt`.

## Fluxo de teste

1. Abra o Patch Builder pela prévia da branch.
2. Selecione um ZIP com a estrutura acima.
3. Confira os arquivos analisados e informe o nome do projeto.
4. Gere e baixe o pacote `.3105`.
5. Compile e execute `PatchBuilderTestApp` no Xcode Simulator.
6. No app, importe o pacote baixado.
7. Confirme que o app mostra o projeto e a quantidade de regras.
8. Toque em **Aplicar no sandbox de teste**.
9. O app grava os arquivos em `Documents/FireSiXPatchTest/`, relê cada arquivo e compara SHA-256 antes de declarar sucesso.

## Limites

- O app rejeita pacotes protegidos por senha nesta primeira etapa.
- O app aceita somente projetos cujo Bundle ID seja exatamente `com.firesix.patchtest`.
- A aplicação não usa APIs privadas, não procura containers de outros apps e não altera aplicativos instalados.
- UnityFS ainda é reconhecido/inspecionado pelo painel, mas não é extraído nem convertido.
- O teste de codec web → Swift passou no workflow macOS. O build do app iOS Simulator é uma verificação adicional pendente.

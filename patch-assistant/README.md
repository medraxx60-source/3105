# FireSiX Patch Assistant

Aplicação web progressiva (PWA) independente, servida estaticamente pelo diretório `patch-assistant/`.

## Instalação padrão

Não há dependências npm nem etapa de compilação nesta versão.

1. Publique o diretório `patch-assistant/` em um host HTTPS estático (ou sirva-o localmente por HTTP).
2. Abra o endereço no navegador.
3. No computador/Android, use **Instalar aplicativo** quando o navegador oferecer a opção.
4. No iPhone/iPad, abra no Safari, toque em **Compartilhar → Adicionar à Tela de Início**.

Para desenvolvimento local, a partir da raiz do repositório:

```bash
python3 -m http.server 8080 --directory patch-assistant
```

Acesse `http://localhost:8080`. O service worker exige HTTPS em produção (localhost é aceito para desenvolvimento).

## Recursos da versão inicial

- PWA instalável e shell offline.
- Identificação local de ZIP, UnityFS e pacotes .3105.
- Validação estrutural básica do diretório central ZIP e cabeçalho UnityFS.
- Validação do envelope .3105 schema v3: PBKDF2 para pacotes protegidos, fingerprint SHA-256, autenticação AES-GCM, descriptografia do plist e hashes SHA-256 das substituições.
- Pacotes protegidos solicitam a senha localmente; a senha não é armazenada nem transmitida.
- Limites de tamanho, quantidade de entradas e taxa de expansão.
- Recusa caminhos inseguros, ZIP criptografado e ZIP64.
- Nenhum upload ou conexão de rede para processar os arquivos.

## Limitações intencionais

- Não extrai nem modifica AssetBundles UnityFS.
- Não contorna criptografia, senha, DRM ou controles de acesso.
- Não aplica conteúdo em jogos ou aplicativos de terceiros.
- A validação .3105 verifica integridade e autenticidade do pacote, mas não aplica as regras nem altera arquivos.
- Use somente arquivos próprios, de teste ou para os quais tenha autorização.

## Verificação manual

- Abra a aplicação em HTTPS.
- Importe um ZIP de teste válido, um cabeçalho UnityFS de fixture e um arquivo .3105 de fixture.
- Confirme que um arquivo acima de 100 MB e um ZIP com caminho `../` são recusados.
- Recarregue a aplicação sem rede e confirme que a interface PWA permanece disponível.

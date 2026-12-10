# claude-profiler

Gerenciador de múltiplos perfis independentes do **Claude Desktop** no
macOS e no **Windows (via WSL)**. No macOS cada perfil vira um aplicativo `.app`
próprio, com ícone, dados e configuração isolados — visível e clicável no Dock
como qualquer outro app. No Windows cada perfil vira um atalho no Menu Iniciar
(veja [Windows (WSL)](#windows-wsl)).

```
Claude.app
  ├── Claude Trabalho.app
  ├── Claude Pessoal.app
  ├── Claude ClienteA.app
  └── Claude ClienteB.app
```

Cada perfil possui:

- um nome próprio (em Title Case, ex: "Claude Trabalho")
- um ícone (o padrão do Claude ou um customizado)
- um `user-data-dir` isolado (perfil do Electron)
- um `CLAUDE_CONFIG_DIR` isolado (configuração da CLI/app)
- um alias de shell (ex: `claude-trabalho`)

Há **dois tipos** de perfil: **full** (padrão), que duplica o Claude inteiro e
fica independente dele, e **wrapper** (`--wrapper`), uma casca de poucos KB que
abre o Claude original com os dados do perfil. Veja
[Perfis full vs wrapper](#perfis-full-vs-wrapper).

---

## Índice

- [Instalação](#instalação)
- [Como funciona (arquitetura)](#como-funciona-arquitetura)
- [Criando perfis](#criando-perfis)
- [Perfis full vs wrapper](#perfis-full-vs-wrapper)
- [Windows (WSL)](#windows-wsl)
- [Comandos](#comandos)
- [Interface gráfica (GUI)](#interface-gráfica-gui)
- [Aliases de shell](#aliases-de-shell)
- [Atualizando o claude-profiler](#atualizando-o-claude-profiler)
- [Atualizando o Claude Desktop](#atualizando-o-claude-desktop)
- [Estrutura do projeto](#estrutura-do-projeto)
- [Dependências](#dependências)
- [Troubleshooting](#troubleshooting)
- [Segurança e assinatura de código](#segurança-e-assinatura-de-código)
- [Desinstalação](#desinstalação)
- [Histórico de versões](#histórico-de-versões)
- [Licença](#licença)

---

## Instalação

> **Usa Windows?** Siga o [passo a passo do Windows](#passo-a-passo-no-windows).

Pré-requisitos: macOS, o [Claude Desktop](https://claude.ai/download) já
instalado em `/Applications/Claude.app`, e bash (o `/bin/bash` nativo do
macOS, versão 3.2, é suficiente).

```bash
git clone https://github.com/danillo-ao/claude-profiler.git
cd claude-profiler
make install
# ou diretamente:
./install.sh
```

O instalador:

1. copia `claude-profiler`, `lib/`, `templates/` e `assets/` para
   `~/.claude-profiler`;
2. cria um `profiles.json` inicial em `~/.claude-profiler` (a partir do
   seed `profiles.example.json`) se ainda não existir;
3. cria um link simbólico para o executável em `/opt/homebrew/bin`,
   `/usr/local/bin` ou `~/.local/bin` (o primeiro que já estiver no seu
   `PATH`), adicionando esse diretório ao `PATH` em `~/.zshrc` se
   necessário.

Abra um novo terminal e confirme:

```bash
claude-profiler doctor
```

## Como funciona (arquitetura)

> Esta seção descreve o tipo **full**, que é o padrão. Perfis criados com
> `--wrapper` funcionam de forma diferente (não duplicam nada e dependem do
> Claude original) — veja [Perfis full vs wrapper](#perfis-full-vs-wrapper).

Um perfil full é uma cópia **física e independente** do bundle original. O
Claude.app original só é usado no momento da criação (ou de uma
sincronização posterior via `sync`) — depois disso, o perfil não depende
mais dele em tempo de execução.

```bash
cp -R "/Applications/Claude.app" "/Applications/Claude Trabalho.app"
```

Isso duplica ícone, `Info.plist`, frameworks, recursos **e o próprio
binário Electron**. Dentro da cópia, o binário real é então renomeado e
um pequeno *launcher* toma seu lugar:

1. **O binário Electron duplicado** (`Contents/MacOS/Claude`) é renomeado
   para um nome interno, por exemplo `Contents/MacOS/Claude-bin`,
   permanecendo como uma cópia local, física, dentro do próprio bundle.

2. **Um launcher em bash** (gerado a partir de `templates/launcher.sh`) é
   instalado no lugar do nome original (`Contents/MacOS/Claude`). Ele
   resolve o binário local em tempo de execução, a partir do próprio
   caminho do bundle — nunca de um caminho fixo para
   `/Applications/Claude.app`:

   ```bash
   SCRIPT_DIR="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
   exec "$SCRIPT_DIR/Claude-bin" \
     --user-data-dir="$HOME/Library/Application Support/Claude-Trabalho/user-data" \
     "$@"
   ```

   Como o binário é resolvido a partir do próprio bundle, o perfil
   continua funcionando mesmo que `/Applications/Claude.app` seja movido,
   renomeado, atualizado ou removido depois da criação — e mesmo que o
   próprio `.app` do perfil seja movido/renomeado manualmente no Finder.

O **`Info.plist`** duplicado **não é alterado** — `CFBundleName`,
`CFBundleDisplayName` e `CFBundleIdentifier` permanecem exatamente como
no Claude.app original. A única exceção é o arquivo de ícone (`.icns`),
que é sobrescrito no lugar já apontado por `CFBundleIconFile` quando você
usa `--icon`; nenhuma outra chave do Info.plist é tocada. Uma
consequência prática dessa escolha é que todos os perfis compartilham o
mesmo `CFBundleIdentifier` do Claude.app original — cada um continua
sendo, no entanto, um arquivo `.app` distinto em `/Applications`, com seu
próprio ícone, dados e configuração.

Como a duplicação invalida a assinatura de código original da Anthropic,
cada bundle é **reassinado ad-hoc** (`codesign --sign -`) com
entitlements compatíveis com Electron (`templates/entitlements.plist`), o
suficiente para rodar localmente. Isso não é uma assinatura de
distribuição — é só o necessário para o Gatekeeper permitir a execução
local do app duplicado.

Toda essa informação (id, **tipo** — `full` ou `wrapper` —, nome, caminho do
`.app`, diretório de configuração, ícone, versão, datas) fica registrada em
`profiles.json`, a "fonte da verdade" usada por `list`, `status`, `doctor`,
`repair`, `sync`, `rename`, `export` e `import`. Perfis criados antes do campo
`type` são lidos como `full`.

## Criando perfis

```bash
claude-profiler add Trabalho
claude-profiler add "Cliente A"
claude-profiler add Pessoal --icon ~/Icones/pessoal.png
claude-profiler add "Cliente B" --wrapper   # casca leve, sem duplicar o Claude
```

O nome informado é normalizado para Title Case e usado para derivar:

| Convenção | Exemplo (`add "cliente a"`) |
|---|---|
| id interno | `cliente-a` |
| nome de exibição | `Claude Cliente A` |
| aplicativo | `/Applications/Claude Cliente A.app` |
| configuração | `~/Library/Application Support/Claude-Cliente-A` |
| alias de shell | `claude-cliente-a` |

Depois de criado, o perfil aparece:

- no Finder, em `/Applications`;
- no Spotlight, com seu próprio nome;
- no Dock, ao abrir o app ou arrastá-lo para lá — cada um com ícone e
  identidade próprios (você não precisa usar `claude-profiler open` para
  isso, é um `.app` normal).

## Perfis full vs wrapper

Existem dois tipos de perfil. O tipo fica registrado em `profiles.json` (campo
`type`) e aparece nas colunas `TIPO` de `list` e `status`.

**full** (padrão) — duplica o `Claude.app` inteiro, incluindo o binário
Electron. É o modo descrito em [Como funciona](#como-funciona-arquitetura):
pesado (~GB por perfil), porém **totalmente independente** do Claude original
depois de criado.

**wrapper** (`--wrapper`) — cria uma **casca** de poucos KB: um `.app` mínimo
com `Info.plist` próprio e um launcher que abre uma **nova instância do Claude
original** via LaunchServices, passando o `--user-data-dir` do perfil:

```bash
open -n -a "/Applications/Claude.app" --args --user-data-dir="<config>/user-data"
```

```bash
claude-profiler add "Cliente B" --wrapper
```

| | full | wrapper |
|---|---|---|
| Espaço em disco | ~GB por perfil | poucos KB |
| Como executa | cópia local do binário no próprio `.app` | `open -n -a` no Claude original |
| Sobrevive a remover o Claude.app | sim | **não** |
| Clicável em Applications/Dock | sim | sim |
| Alias de shell e `--user-data-dir` | sim | sim |
| Ícone customizado (`--icon`) | sim | **não** — usa sempre o ícone do Claude |

Tudo o mais funciona igual: alias, `--user-data-dir`, `sync`, `repair`,
`doctor`, `rename`, `remove`, `open`, `export` e `import` tratam os dois tipos
corretamente — `sync`, `rename` e `import` recriam a casca como casca, nunca
como cópia completa, e `status` detecta uma casca em execução pelo
`--user-data-dir` do perfil (o processo é o do Claude original).

**Limitações do modo wrapper** (consequência de apontar para o binário
original):

- O perfil **depende** do `/Applications/Claude.app` continuar instalado. Se o
  Claude Desktop for removido, a casca deixa de abrir (o launcher exibe um
  alerta explicando).
- A casca tem nome e ícone próprios no Finder/Applications, mas, como o
  processo em execução é o binário original, **a identidade exibida no Dock
  durante a execução tende a ser a do Claude original** — diferente do modo
  full, em que cada perfil roda seu próprio binário.
- `--icon` **não se aplica** a perfis casca: a casca sempre usa o ícone do
  Claude original. Se você passar `--icon` junto de `--wrapper`, a flag é
  ignorada com um aviso. Se o ícone do Claude não existir como `.icns` solto
  (apenas dentro do `Assets.car`), a casca fica com o ícone genérico do macOS.
- Como o app é lançado pelo LaunchServices, variáveis de ambiente definidas no
  launcher não chegam ao app: o isolamento vem do `--user-data-dir`. O
  `CLAUDE_CONFIG_DIR` continua sendo definido pelo alias de shell, para a CLI.

Use **wrapper** quando quiser muitos perfis sem gastar dezenas de GB; use
**full** quando quiser isolamento total e independência do Claude original.

## Windows (WSL)

O mesmo `claude-profiler`, com os mesmos comandos, roda no **WSL** e gerencia o
Claude Desktop instalado no **Windows** (app da Microsoft Store ou instalador
`.exe`). A plataforma é detectada sozinha.

### Passo a passo no Windows

Todos os comandos do `claude-profiler` rodam **dentro do terminal do WSL**
(Ubuntu), não no PowerShell nem no Prompt de Comando.

**1. Instale o Claude Desktop no Windows**, pela
[página de download](https://claude.ai/download) ou pela Microsoft Store, e
abra-o uma vez para confirmar que funciona.

**2. Instale o WSL**, se ainda não tiver. Abra o PowerShell **como
administrador**, rode o comando abaixo e reinicie o computador quando pedido:

```powershell
wsl --install
```

Depois de reiniciar, abra o app **Ubuntu** no Menu Iniciar e crie seu usuário
do Linux quando ele pedir.

**3. Instale as dependências no WSL** (no terminal do Ubuntu):

```bash
sudo apt update && sudo apt install -y git zip unzip
```

**4. Instale o claude-profiler** (ainda no WSL, de preferência na sua pasta
pessoal do Linux, não em `/mnt/c`):

```bash
cd ~
git clone https://github.com/danillo-ao/claude-profiler.git
cd claude-profiler
./install.sh
```

**5. Abra um novo terminal do WSL e confirme** que está tudo certo:

```bash
claude-profiler doctor
```

A seção "Ambiente" deve mostrar `Claude Desktop encontrado`. O aviso sobre o
ImageMagick pode ser ignorado (ele só é usado para ícones `.svg`); para
instalá-lo, rode `claude-profiler deps` (pede a senha do `sudo`).

**6. Crie seus perfis:**

```bash
claude-profiler add Trabalho                 # cópia independente do Claude (~800 MB)
claude-profiler add Pessoal --wrapper        # atalho leve para o Claude instalado
claude-profiler add "Cliente A" --icon /mnt/c/Users/<seu-usuario>/Pictures/cliente.png
```

Arquivos do Windows ficam em `/mnt/c/...` dentro do WSL (ex.: `C:\Users\Ana\Pictures`
é `/mnt/c/Users/Ana/Pictures`).

**7. Abra um perfil** de qualquer um destes jeitos:

- digite o nome (ex.: "Claude Trabalho") na busca do **Menu Iniciar**;
- clique com o botão direito no resultado → **Fixar na barra de tarefas**, para
  abrir com um clique;
- no WSL: `claude-profiler open Trabalho`.

Cada perfil abre em uma janela própria, com login e conversas separados, e
pode ficar aberto ao mesmo tempo que o Claude original e os outros perfis.

**8. No dia a dia:**

- depois que o Claude Desktop se atualizar, rode `claude-profiler sync` para
  levar a nova versão aos perfis;
- se algum perfil parar de abrir, rode `claude-profiler doctor` e depois
  `claude-profiler repair`;
- para atualizar a própria ferramenta: `claude-profiler update`;
- para a CLI do Claude Code no WSL usar a configuração de um perfil, abra um
  novo terminal e use o alias dele (ex.: `claude-trabalho`).

Para desinstalar, veja [Desinstalação](#desinstalação) (os comandos são os
mesmos, rodando no WSL).

### Login SSO no Windows

No login por SSO, o navegador devolve o resultado ao app por um link
`claude://`. O Windows entrega esse link sempre ao Claude **principal**, então
o login de um perfil cai na instância errada. Para logar um perfil, use:

```bash
claude-profiler redirect Trabalho
```

Na primeira vez, o comando registra o **Claude Profiler** como um app capaz de
abrir links `claude://` e abre as Configurações do Windows. Lá, escolha-o como
padrão, **uma única vez** (o Windows não deixa programas fazerem essa escolha
sozinhos):

> Aplicativos → Aplicativos padrão → **Escolher padrões por tipo de link** →
> **CLAUDE** → **Claude Profiler**

Depois rode `claude-profiler redirect Trabalho` de novo. Ele abre o perfil (se
ainda não estiver aberto) e passa a mandar os links `claude://` para ele. Faça o
login SSO na janela do perfil e, quando terminar, pressione Enter no terminal:
os links voltam para o Claude principal (isso também acontece se você
interromper com Ctrl+C).

Fora do `redirect`, o Claude Profiler só repassa os links ao Claude principal, então
nada muda no uso normal. Para desfazer a escolha, selecione **Claude** de novo
no mesmo lugar das Configurações.

### Como os perfis ficam no Windows

| macOS | Windows |
|---|---|
| `/Applications/Claude Trabalho.app` | atalho `Claude Trabalho.lnk` no Menu Iniciar (`%APPDATA%\Microsoft\Windows\Start Menu\Programs`) |
| perfil **full**: cópia do `.app` | cópia da pasta do Claude em `%LOCALAPPDATA%\claude-profiler\apps\Claude Trabalho`, aberta pelo atalho |
| perfil **wrapper**: `open -n -a` | atalho que abre o Claude instalado (`claude-desktop.exe`) |
| config em `~/Library/Application Support/Claude-Trabalho` | `%USERPROFILE%\.claude-profiles\Claude-Trabalho` |
| launcher com `--user-data-dir` | o próprio atalho passa `--user-data-dir` |
| codesign / LaunchServices | não se aplicam |

Os perfis aparecem na busca do Menu Iniciar e podem ser fixados na barra de
tarefas. O alias de shell (`claude-trabalho`) é criado no WSL, apontando
`CLAUDE_CONFIG_DIR` para a pasta do perfil (em `/mnt/c/...`); se o seu shell
for bash, a importação vai para `~/.bashrc` em vez de `~/.zshrc`.

A configuração fica fora do `AppData` de propósito: o Claude da Microsoft Store
redireciona escritas no `AppData` para dentro do próprio pacote, o que
esconderia os dados do perfil de `remove` e `export`.

**Diferenças no Windows:**

- `--icon` aceita `.ico`, `.png`, `.jpg` e `.svg` (este último com ImageMagick);
  `.icns` não. A conversão para `.ico` usa o próprio Windows (sem dependências).
  Como no macOS, não se aplica a perfis `--wrapper`.
- O atalho não consegue definir variáveis de ambiente, então o
  `CLAUDE_CONFIG_DIR` não chega ao app desktop em nenhum dos tipos (no macOS
  isso já acontecia com o wrapper); o isolamento vem do `--user-data-dir`.
- Um perfil **full** roda uma cópia do Claude **fora do pacote da Store**: ela
  não se atualiza sozinha (use `sync`) e recursos que dependem do pacote podem
  não funcionar nela. Se algo faltar, use `--wrapper`.
- No app da Store a pasta do Claude tem a versão no nome. Depois de atualizar o
  Claude, o ícone dos atalhos wrapper some até você rodar `claude-profiler sync`
  (ou `repair`); o `doctor` avisa.
- O atalho de um perfil **full** abre o Claude por um pequeno launcher
  (`%LOCALAPPDATA%\claude-profiler\claude-profiler-launcher.exe`, compilado na
  sua máquina pelo PowerShell). Ele dá às janelas do perfil a identidade do
  atalho, então a barra de tarefas mostra o ícone do perfil e não o agrupa com
  outros Claudes. Sem isso o ícone voltava ao padrão a partir da segunda vez que
  o perfil abria. Perfis wrapper podem se agrupar com o Claude original.
- `remove`, `rename`, `sync` e `repair` recusam perfis full abertos, sem apagar
  nada (o Windows trava os arquivos em uso): feche o perfil, inclusive na bandeja
  do sistema, ou use `claude-profiler stop <nome>` / o botão **Encerrar** da
  GUI, e rode de novo.

Dependências no WSL: `powershell.exe` (interop do WSL ativo), `wslpath`,
`iconv`, `base64`, `zip`, `unzip`. Opcionais: `jq`, ImageMagick (só para `.svg`).
O Git Bash também é detectado (usa `cygpath` no lugar do `wslpath`), mas foi
testado apenas no WSL.

## Comandos

```text
claude-profiler list
claude-profiler add <nome> [--icon arquivo.png] [--force] [--wrapper]
claude-profiler remove <nome> [--keep-config] [--yes]
claude-profiler rename <antigo> <novo>
claude-profiler open <nome> [-- args...]
claude-profiler stop <nome>
claude-profiler icon <nome> <arquivo>
claude-profiler redirect <nome>
claude-profiler aliases
claude-profiler sync
claude-profiler doctor
claude-profiler repair [nome]
claude-profiler export <nome> [destino.zip]
claude-profiler import <arquivo.zip> [--force]
claude-profiler status
claude-profiler update [--branch <nome>]
claude-profiler deps
claude-profiler version
claude-profiler help
```

- **`list`** — lista id, nome, versão e caminho do `.app` de cada perfil.
- **`add`** — cria um novo perfil (bundle, config, ícone opcional, entrada
  em `profiles.json`, alias). `--icon` aceita `.icns`, `.png`, `.jpg` ou
  `.svg`; `--force` recria o bundle se já existir; `--wrapper` cria um perfil
  **casca** em vez de duplicar todo o Claude (veja
  [Perfis full vs wrapper](#perfis-full-vs-wrapper)). `--icon` não se aplica a
  perfis `--wrapper` (a casca usa sempre o ícone do Claude original).
- **`remove`** — remove o `.app`, o alias e a entrada em `profiles.json`.
  Pergunta antes de apagar também a configuração, a menos que
  `--keep-config` (preserva) ou `--yes` (assume "sim" para tudo) seja
  usado.
- **`rename`** — move a configuração, recria o bundle com o novo nome/ícone
  e atualiza o alias, preservando o histórico de conversas.
- **`open`** — abre o `.app` do perfil (`open -a`), opcionalmente
  repassando argumentos extras após `--`.
- **`stop`** — encerra todos os processos (janelas) de um perfil aberto. Útil
  antes de `remove`, `rename`, `sync` e `repair` no Windows, que recusam
  perfis abertos.
- **`icon`** — troca o ícone de um perfil **full** já criado (mesmos formatos
  de `add --icon`). Perfis wrapper usam sempre o ícone do Claude original.
- **`redirect`** (só Windows) — faz o retorno do login SSO (link `claude://`)
  abrir no perfil, em vez de no Claude principal. Veja
  [Login SSO no Windows](#login-sso-no-windows).
- **`aliases`** — mostra os aliases atualmente definidos em
  `~/.zshrc_claude_aliases`.
- **`sync`** — recria **todos** os bundles a partir do
  `/Applications/Claude.app` atual, preservando configuração, ícones e
  aliases. Use depois de atualizar o Claude Desktop.
- **`doctor`** — roda um diagnóstico completo (veja abaixo) e retorna
  código de saída `0` (tudo ok), `1` (avisos) ou `2` (falhas).
- **`repair`** — corrige automaticamente o que o `doctor` encontrar de
  errado, para um perfil específico ou para todos.
- **`export`** / **`import`** — empacota/restaura configuração, ícone e
  metadata de um perfil em um `.zip` portátil.
- **`status`** — tabela com nome, versão, se está em execução, espaço em
  disco ocupado, e estado do bundle/configuração.
- **`update`** — auto-atualiza a **própria ferramenta** (e a GUI, se
  instalada), baixando a última
  versão do repositório público no GitHub (via tarball HTTPS) e reexecutando
  o `install.sh`, preservando perfis e configurações. `--branch <nome>`
  (ou `-b`) escolhe a branch a baixar (padrão: `main`). Faz um backup da
  instalação atual antes de reinstalar e o restaura se a reinstalação falhar.
  Requer `curl` e `tar` (ambos nativos do macOS) e que o repositório seja
  público. Não confundir com `sync`, que atualiza os bundles de perfil a
  partir do Claude Desktop.
- **`deps`** — instala o ImageMagick (comandos `magick`/`convert`), a
  dependência opcional usada para ícones `.svg`: via `brew` no macOS,
  `sudo apt-get` no WSL e `winget` no Git Bash. Não faz nada se já estiver
  instalado.

## Interface gráfica (GUI)

O app **Claude Profiler** (pasta `gui/`) é uma janela para gerenciar os perfis
sem terminal, no macOS e no Windows: lista os perfis com seus ícones e permite
criar (com ícone e opção wrapper), trocar o ícone, abrir, encerrar, renomear, exportar, importar, reparar e remover, além
de `sync`, `doctor`, `repair` e `update`. No Windows há também o botão
**Redirect** (veja [Login SSO no Windows](#login-sso-no-windows)): clique em
"Concluí o login" na faixa que aparece no lugar de pressionar Enter.

A GUI não substitui a CLI: ela chama o `claude-profiler` instalado em
`~/.claude-profiler` (no Windows, dentro do WSL padrão, via `wsl.exe`). Então
**instale a CLI primeiro** ([Instalação](#instalação) ou o
[passo a passo do Windows](#passo-a-passo-no-windows)). A saída de cada comando
aparece no painel de baixo quando ele termina.

**Instalando:** baixe o instalador na página de
[Releases](https://github.com/danillo-ao/claude-profiler/releases):
`claude-profiler-gui-macos.dmg` ou `claude-profiler-gui-windows-x64-setup.exe`.
Depois de instalada, a GUI é atualizada junto com a CLI pelo
`claude-profiler update`. O app não é assinado; no
macOS, se ele for bloqueado como "danificado", rode
`xattr -dr com.apple.quarantine "/Applications/Claude Profiler.app"`. No
Windows, o SmartScreen pode pedir "Mais informações → Executar assim mesmo".

**Compilando você mesmo** (requer [Rust](https://rustup.rs) e Node.js, no
próprio macOS ou Windows):

```bash
cd gui
npm install
npx tauri build   # instaladores em gui/src-tauri/target/release/bundle/
```

**Publicando uma versão** (para o `update` levar a GUI aos usuários): crie e
envie uma tag `v<versão>` (ex.: `git tag v1.6.0 && git push origin v1.6.0`). O
workflow `gui` compila os dois instaladores com a versão da tag e os anexa à
Release dela.

## Aliases de shell

Cada perfil ganha um alias em `~/.zshrc_claude_aliases`:

```bash
alias claude-trabalho='CLAUDE_CONFIG_DIR="$HOME/Library/Application Support/Claude-Trabalho" claude'
```

Esse arquivo é importado automaticamente de `~/.zshrc` (entre marcadores
`# >>> claude-profiler aliases >>>` / `<<<`) na primeira execução que
precisar dele. Remover um perfil remove seu alias; renomear atualiza o
alias correspondente.

## Atualizando o claude-profiler

Para trazer a **própria ferramenta** para a versão mais recente:

```bash
claude-profiler update
```

Isso baixa o código mais novo do repositório público no GitHub (via tarball
HTTPS) e reexecuta o `install.sh`, preservando seus perfis, configurações e
aliases. Ao final, é reportada a transição de versão (ex.: `v1.0.0 → v1.1.0`).

Antes de reinstalar, é feito um backup da instalação atual; se a reinstalação
falhar, o backup é restaurado automaticamente.

Se a [GUI](#interface-gráfica-gui) estiver instalada, o `update` também a
atualiza: compara a versão instalada com a da última
[Release](https://github.com/danillo-ao/claude-profiler/releases) e, se forem
diferentes, baixa o instalador e o aplica (no Windows, de forma silenciosa; se a
GUI estiver aberta, ela fecha e reabre sozinha). Sem GUI instalada, nada muda.
Se a GUI não puder ser atualizada, o `update` só avisa: a CLI continua
atualizada.

Para atualizar a partir de uma branch específica (ex.: testar uma versão em
desenvolvimento):

```bash
claude-profiler update --branch develop
```

Requer `curl` e `tar` (nativos do macOS). Atualizar a ferramenta **não** mexe
nos seus perfis já criados nem no Claude Desktop — para isso, veja a seção
seguinte.

## Atualizando o Claude Desktop

Como cada perfil é uma cópia independente (com seu próprio binário
Electron local), atualizar `/Applications/Claude.app` **não quebra** os
perfis existentes — eles continuam rodando a versão com que foram
criados. Para trazer os perfis para a versão mais nova depois de
atualizar o Claude Desktop, rode:

```bash
claude-profiler sync
```

Isso recria todos os bundles de perfil a partir da nova versão do
Claude.app original, preservando configuração, ícones e aliases.

## Estrutura do projeto

```
claude-profiler/
├── README.md
├── LICENSE
├── Makefile
├── install.sh
├── uninstall.sh
├── claude-profiler          # executável principal (dispatcher)
├── profiles.example.json    # seed do banco de perfis (copiado p/ profiles.json na instalação)
├── lib/
│   ├── common.sh             # constantes, logging, normalização de nomes
│   ├── commands.sh           # roteador de comandos (cp_main)
│   ├── metadata.sh           # CRUD de profiles.json
│   ├── profile.sh            # add/remove/rename/open (orquestração)
│   ├── bundle.sh             # duplicação de bundles .app e criação de cascas
│   ├── launcher.sh           # geração dos launchers (full e casca)
│   ├── alias.sh              # aliases de shell
│   ├── icon.sh               # conversão/instalação de ícones
│   ├── sync.sh                # recriação de todos os perfis
│   ├── export.sh              # export para .zip
│   ├── import.sh              # import de .zip
│   ├── update.sh              # auto-atualização da ferramenta (comando update)
│   ├── deps.sh                # instala dependências opcionais (comando deps)
│   ├── doctor.sh               # diagnóstico
│   ├── repair.sh                # correção automática
│   ├── status.sh                # tabela de status
│   └── windows.sh               # backend Windows (WSL): atalhos .lnk no lugar de .app
├── templates/
│   ├── Info.plist            # Info.plist da casca (e fallback do repair)
│   ├── launcher.sh            # template do launcher (perfil full)
│   ├── launcher-wrapper.sh    # template do launcher-casca (--wrapper)
│   └── entitlements.plist     # entitlements usados no codesign ad-hoc
├── assets/
│   └── icon_background.png    # fundo usado como base ao compor ícones
├── gui/                       # app desktop (Tauri) que chama a CLI
│   ├── src/index.html         # interface
│   └── src-tauri/             # ponte Rust: roda o claude-profiler (wsl.exe no Windows)
└── tests/
    ├── deps_test.sh          # testes de lib/deps.sh
    ├── gui_bridge_test.sh    # testes da ponte GUI -> CLI
    ├── icon_test.sh          # testes de lib/icon.sh
    ├── json_valid_test.sh    # testes da validação de JSON
    ├── update_test.sh        # testes de lib/update.sh
    ├── windows_test.sh       # testes do backend Windows (só no WSL)
    ├── windows_running_test.sh # perfis abertos: remove recusa, stop encerra (só no WSL)
    └── wrapper_test.sh       # testes do modo wrapper (--wrapper)
```

## Dependências

No Windows, veja [Windows (WSL)](#windows-wsl).

**Obrigatórias no macOS** (todas nativas do macOS):
`plutil`, `PlistBuddy` (`/usr/libexec/PlistBuddy`), `defaults`,
`codesign`, `iconutil`, `osascript`, `open`, `pgrep`, `zip`, `unzip`, `sips`
(usado internamente por `lib/icon.sh` para gerar iconsets), além de
`curl` e `tar` (usados por `lib/update.sh` no comando `update`).

`open` é o que permite a uma casca (`--wrapper`) abrir uma nova instância do
Claude original; `pgrep` é usado pelo `status` para detectar perfis em
execução.

**Opcionais** (melhoram a experiência, mas nunca bloqueiam o
funcionamento):

- `jq` — validação extra de JSON no `doctor`.
- `fileicon` (`brew install fileicon`) — aplica ícones customizados sem
  precisar gerar `.icns` manualmente.
- ImageMagick (`convert`/`magick`) — necessário apenas para converter
  ícones `.svg`. Instale com `claude-profiler deps`.

Se uma dependência opcional estiver ausente, o `claude-profiler` degrada
graciosamente (ex: ícone customizado é ignorado com aviso, mantendo o
ícone padrão do Claude) em vez de falhar.

## Troubleshooting

**"Claude.app não encontrado"** — instale o Claude Desktop em
`/Applications/Claude.app` antes de criar perfis.

**O app duplicado não abre / macOS diz que está danificado** — rode
`claude-profiler repair` (recodina o codesign ad-hoc). Na primeira
execução de um app não assinado por um desenvolvedor identificado, o
macOS pode pedir confirmação em Ajustes do Sistema → Privacidade e
Segurança.

**O ícone customizado não aparece imediatamente** — o Finder e o Dock
mantêm cache de ícones. `claude-profiler` já tenta atualizar isso
automaticamente; se persistir, rode `killall Dock && killall Finder`.

**Um perfil parou de abrir depois que o `.app` foi movido/renomeado no
Finder** — em perfis **full**, o launcher resolve o binário local em tempo de
execução a partir do próprio bundle, então isso normalmente continua
funcionando. Se algo quebrar mesmo assim, rode `claude-profiler repair <nome>`.

**Um perfil `--wrapper` parou de abrir** — a casca depende do Claude original:
se `/Applications/Claude.app` foi removido ou movido, ela deixa de funcionar (o
launcher exibe um alerta explicando). Reinstale o Claude Desktop e rode
`claude-profiler repair <nome>`. Mover a própria casca no Finder não é
problema; mover o Claude original é.

**Um perfil `--wrapper` aparece como "Não" em EXECUTANDO mesmo aberto** — não
deveria mais acontecer: como o processo em execução é o do Claude original, o
`status` identifica cascas pelo `--user-data-dir` do perfil. Se ainda ocorrer,
rode `claude-profiler doctor` para checar o launcher da casca.

**`claude-profiler: command not found`** — abra um novo terminal (o
`install.sh` só atualiza o `PATH` de sessões futuras) ou rode
`source ~/.zshrc`.

**Diagnóstico geral** — `claude-profiler doctor` verifica presença do
Claude.app original, validade de `profiles.json`, ícones, permissões,
codesign, diretórios de configuração, aliases e a variável
`CLAUDE_CONFIG_DIR` de cada perfil, reportando `[ ok ]`, `[warn]` ou
`[fail]` para cada item. A checagem do launcher se adapta ao tipo: em perfis
**full** valida o binário local dentro do bundle; em perfis **wrapper** valida
que a casca abre o Claude original via `open -n -a`. O tipo de cada perfil
aparece ao lado do nome na saída.

## Segurança e assinatura de código

Os bundles de perfil são reassinados **ad-hoc** (`codesign --sign -`),
não com um certificado de desenvolvedor da Apple. Isso é suficiente para
rodar localmente na sua própria máquina, mas:

- não deve ser usado para distribuir os `.app` gerados para terceiros;
- pode exigir aprovação manual no Gatekeeper na primeira execução de cada
  perfil;
- caso o macOS reclame de assinatura inválida após alguma operação
  manual no bundle, rode `claude-profiler repair`, que reaplica o
  codesign ad-hoc.

## Desinstalação

```bash
make uninstall
# ou
./uninstall.sh
```

Por padrão isso remove apenas a ferramenta (`~/.claude-profiler` e o link
simbólico do executável) — os `.app` de perfil, suas configurações e os
aliases são preservados. Para remover tudo:

```bash
./uninstall.sh --purge
```

## Histórico de versões

### 1.6.2

- **Correção (Windows):** o ícone de um perfil full voltava ao padrão na barra
  de tarefas a partir da segunda vez que o perfil abria, e perfis diferentes se
  agrupavam. O atalho agora abre o perfil por um launcher que dá às janelas a
  identidade do próprio perfil. Perfis existentes passam a usá-lo com
  `claude-profiler repair`.
- GUI: o cabeçalho tem só **Importar…** e **+ Novo perfil** à vista; sincronizar,
  reparar, diagnóstico e atualizar ficam no menu **Ferramentas**.

### 1.6.1

- **Novo comando `stop`** e botão **Encerrar** na GUI — encerra todos os
  processos (janelas) de um perfil aberto.
- **Correção (Windows):** `remove`, `rename`, `sync` e `repair` agora recusam um
  perfil full aberto antes de apagar qualquer coisa. Antes, o `remove` apagava
  só parte da cópia (os arquivos em uso ficavam travados) e deixava o perfil
  quebrado.
- GUI: os botões de cada perfil foram reorganizados — **Abrir** e **Encerrar** à
  direita e as demais ações no menu **⋯**.

### 1.6.0

- **GUI para macOS e Windows** — o app **Claude Profiler** (pasta `gui/`)
  gerencia os perfis sem terminal, chamando a CLI instalada. Veja
  [Interface gráfica (GUI)](#interface-gráfica-gui).
- **Novo comando `icon`** — troca o ícone de um perfil full já criado.
- **`login` agora se chama `redirect`** — mesmo comportamento (Windows: retorno
  do login SSO no perfil certo).
- **`update` atualiza também a GUI**, se instalada, a partir da última Release.

### 1.5.0

- **Novo comando `redirect`** (Windows) — o retorno do login SSO (link
  `claude://`) passa a abrir no perfil, e não no Claude principal. Exige
  escolher o Claude Profiler como app padrão dos links CLAUDE uma vez. Veja
  [Login SSO no Windows](#login-sso-no-windows).

### 1.4.0

- **Novo comando `deps`** — instala o ImageMagick (`magick`/`convert`), usado
  para ícones `.svg`: `brew` no macOS, `sudo apt-get` no WSL, `winget` no Git
  Bash.
- O `doctor` passa a mostrar um único item para o ImageMagick (basta `magick`
  ou `convert`), com a dica de instalar via `claude-profiler deps`.

### 1.3.0

- **Suporte a Windows via WSL** — os mesmos comandos gerenciam o Claude Desktop
  do Windows (app da Microsoft Store ou instalador `.exe`). Cada perfil vira um
  atalho no Menu Iniciar com `--user-data-dir` próprio; perfis full copiam a
  pasta do Claude, perfis `--wrapper` abrem o Claude instalado. Veja
  [Windows (WSL)](#windows-wsl).
- `doctor` passa a validar o `profiles.json` com `jq` ou `python3` quando não há
  `plutil`.

### 1.2.0

- **Nova flag `add --wrapper`** — cria perfis **casca**: um `.app` de poucos KB
  que abre uma nova instância do Claude original via
  `open -n -a ... --args --user-data-dir=...`, sem duplicar o bundle inteiro.
  Continua clicável em Applications/Dock e com alias de shell. A casca usa
  sempre o ícone do Claude original (`--icon` não se aplica e é ignorado com
  aviso). Veja [Perfis full vs wrapper](#perfis-full-vs-wrapper).
- **Novo campo `type` em `profiles.json`** (`full` | `wrapper`), exibido nas
  colunas `TIPO` de `list` e `status`. Retrocompatível: perfis existentes sem o
  campo são tratados como `full`.
- `sync`, `repair`, `doctor`, `rename`, `remove`, `open`, `export` e `import`
  passaram a tratar os dois tipos corretamente: cascas são recriadas como
  cascas (inclusive ao importar), o `doctor` valida o Claude original em vez de
  uma cópia local, e o `status` detecta uma casca em execução pelo
  `--user-data-dir` do perfil — antes uma casca em execução aparecia sempre
  como parada, já que o processo é o do Claude original.

### 1.1.0

- **Novo comando `update`** — auto-atualiza a própria ferramenta baixando a
  última versão do repositório público no GitHub (tarball HTTPS) e
  reexecutando o `install.sh`, com backup e restauração automática em caso de
  falha, e opção `--branch <nome>` para escolher a branch.
- **Correção no `doctor`** — a validação do `profiles.json` usava
  `plutil -lint`, que não valida JSON e reprovava qualquer arquivo válido (um
  falso "JSON inválido", mesmo com o `profiles.json` íntegro). Agora usa
  `plutil -convert`, que de fato entende JSON.

### 1.0.0

- Versão inicial: criação e gestão de perfis independentes do Claude Desktop
  (`add`, `remove`, `rename`, `open`, `list`, `sync`, `doctor`, `repair`,
  `export`, `import`, `status`), com bundles `.app` isolados, ícones
  customizados e aliases de shell.

## Licença

MIT — veja [LICENSE](LICENSE). Este projeto não é afiliado à Anthropic;
"Claude" é marca registrada da Anthropic, PBC.

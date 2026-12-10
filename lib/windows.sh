#!/bin/bash
#
# lib/windows.sh — backend Windows: o claude-profiler rodando no WSL (ou no
# Git Bash) gerencia o Claude Desktop instalado no Windows.
#
# Carregado por último pelo executável quando CP_PLATFORM=windows: redefine
# apenas as funções específicas do macOS (bundle_*, icon_install,
# profile_open, detecção de processo e as checagens de doctor/repair).
# Metadata, aliases, sync, export/import e o roteador de comandos são os
# mesmos do macOS.
#
# Equivalências macOS -> Windows:
#   /Applications/Claude X.app      -> atalho "Claude X.lnk" no Menu Iniciar
#   perfil full (cópia do .app)      -> cópia da pasta do app em
#                                       %LOCALAPPDATA%\claude-profiler\apps\Claude X,
#                                       aberta pelo atalho
#   perfil wrapper (open -n -a)      -> atalho que abre o Claude instalado
#                                       (alias claude-desktop.exe no app da Store)
#   launcher bash (--user-data-dir)  -> argumentos do próprio atalho
#   codesign / LaunchServices        -> não se aplicam
#
# Os dados dos perfis ficam em %USERPROFILE%\.claude-profiles, fora do
# AppData: o Claude da Microsoft Store (MSIX) redireciona escritas no AppData
# para dentro do pacote, o que esconderia os dados de `remove` e `export`.
#
[ -n "${CP_WINDOWS_SH_LOADED:-}" ] && return 0
CP_WINDOWS_SH_LOADED=1

CP_APP_EXT=".lnk"
WIN_EXE="claude.exe"
WIN_POWERSHELL="$(command -v powershell.exe 2>/dev/null || printf '%s' /mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe)"

# --- Ponte bash <-> Windows -------------------------------------------------

win_path() {
  if cp_has_cmd wslpath; then wslpath -w "$1"; else cygpath -w "$1"; fi
}

unix_path() {
  if cp_has_cmd wslpath; then wslpath -u "$1"; else cygpath -u "$1"; fi
}

# Literal de string do PowerShell: aspas simples, com ' escapado como ''.
win_psq() {
  printf "'%s'" "$(printf '%s' "$1" | sed "s/'/''/g")"
}

# win_ps <script>
#
# Roda um script no PowerShell do Windows e devolve a saída sem \r. Usa
# -EncodedCommand para que caminhos com espaços/aspas atravessem do bash para
# o Windows sem nenhum problema de quoting. Retorna o código de saída do script.
win_ps() {
  local script enc out rc=0
  script="\$ProgressPreference='SilentlyContinue'; [Console]::OutputEncoding=[Text.Encoding]::UTF8; $1"
  enc="$(printf '%s' "$script" | iconv -f UTF-8 -t UTF-16LE | base64 | tr -d '\n')"
  out="$("$WIN_POWERSHELL" -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand "$enc")" || rc=$?
  printf '%s' "$out" | tr -d '\r'
  return "$rc"
}

# --- Descoberta do Windows e do Claude instalado ----------------------------

# Imprime CHAVE=caminho-do-Windows para as pastas do usuário e para o Claude
# instalado: app da Microsoft Store (MSIX) ou instalador .exe (Squirrel).
win_detect() {
  win_ps '
"WIN_USERPROFILE=" + $env:USERPROFILE
"WIN_LOCALAPPDATA=" + $env:LOCALAPPDATA
"WIN_PROGRAMS=" + [Environment]::GetFolderPath("Programs")
$p = Get-AppxPackage -Name Claude -ErrorAction SilentlyContinue | Select-Object -First 1
if ($p) {
  "WIN_CLAUDE_DIR=" + (Join-Path $p.InstallLocation "app")
  "WIN_CLAUDE_LAUNCH=" + (Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\claude-desktop.exe")
} else {
  $d = Join-Path $env:LOCALAPPDATA "AnthropicClaude"
  $app = Get-ChildItem $d -Directory -Filter "app-*" -ErrorAction SilentlyContinue |
    Sort-Object { [version]($_.Name -replace "^app-", "") } | Select-Object -Last 1
  if ($app) {
    "WIN_CLAUDE_DIR=" + $app.FullName
    "WIN_CLAUDE_LAUNCH=" + (Join-Path $d "claude.exe")
  }
}'
}

# Carrega os caminhos do Windows de um cache em $CP_HOME (consultar o
# PowerShell custa ~1s). O cache é refeito quando o Claude instalado muda de
# lugar — o que acontece a cada atualização do app da Store, cuja pasta tem a
# versão no nome.
win_env_load() {
  local cache="$CP_HOME/windows.env" key val line
  if [ -f "$cache" ]; then
    # shellcheck disable=SC1090
    . "$cache"
    [ -d "${WIN_LOCALAPPDATA:-}" ] && [ -f "${WIN_CLAUDE_DIR:-}/$WIN_EXE" ] && return 0
  fi

  [ -x "$WIN_POWERSHELL" ] || cp_die "powershell.exe não encontrado ($WIN_POWERSHELL). No WSL, verifique se a interoperabilidade com o Windows está ativada."

  local out
  out="$(win_detect)" || cp_die "Não foi possível consultar o Windows via PowerShell."

  WIN_USERPROFILE="" WIN_LOCALAPPDATA="" WIN_PROGRAMS="" WIN_CLAUDE_DIR="" WIN_CLAUDE_LAUNCH=""
  while IFS= read -r line; do
    key="${line%%=*}"
    val="${line#*=}"
    [ -n "$val" ] || continue
    case "$key" in
      WIN_USERPROFILE|WIN_LOCALAPPDATA|WIN_PROGRAMS|WIN_CLAUDE_DIR|WIN_CLAUDE_LAUNCH)
        printf -v "$key" '%s' "$(unix_path "$val")"
        ;;
    esac
  done <<EOF_WIN_DETECT
$out
EOF_WIN_DETECT

  [ -n "$WIN_USERPROFILE" ] || cp_die "Não foi possível descobrir a pasta do usuário do Windows."

  cp_ensure_dir "$CP_HOME"
  for key in WIN_USERPROFILE WIN_LOCALAPPDATA WIN_PROGRAMS WIN_CLAUDE_DIR WIN_CLAUDE_LAUNCH; do
    printf '%s=%q\n' "$key" "${!key}"
  done > "$cache"
}

win_env_load

# Mesmo padrão do macOS: tudo sobrescrevível por ambiente (testes em sandbox).
CP_APPLICATIONS_DIR="${CP_APPLICATIONS_DIR:-$WIN_PROGRAMS}"
CP_ORIGINAL_APP="${CP_ORIGINAL_APP:-$WIN_CLAUDE_DIR}"
CP_WIN_LAUNCH_EXE="${CP_WIN_LAUNCH_EXE:-$WIN_CLAUDE_LAUNCH}"
CP_APP_SUPPORT_DIR="${CP_APP_SUPPORT_DIR:-$WIN_USERPROFILE/.claude-profiles}"
CP_WIN_APPS_DIR="${CP_WIN_APPS_DIR:-$WIN_LOCALAPPDATA/claude-profiler/apps}"
WIN_LAUNCHER="$(dirname "$CP_WIN_APPS_DIR")/claude-profiler-launcher.exe"

# No WSL/Git Bash o shell padrão costuma ser o bash.
case "${SHELL##*/}" in
  bash) CP_ZSHRC="$HOME/.bashrc" ;;
esac

# --- Atalhos (.lnk) -----------------------------------------------------------

# win_shortcut_write <lnk> <alvo.exe> <user_data_dir> <ícone> <descrição>
win_shortcut_write() {
  local lnk="$1" target="$2" udd="$3" icon="$4" desc="$5" pre="${6:-}" aumid="${7:-}"
  local set_aumid=""
  cp_ensure_dir "$(dirname "$lnk")"
  cp_ensure_dir "$udd"
  [ -z "$aumid" ] || set_aumid="& $(win_psq "$(win_path "$WIN_LAUNCHER")") --set-shortcut-aumid $(win_psq "$(win_path "$lnk")") $(win_psq "$aumid"); if (\$LASTEXITCODE) { exit 1 }"
  win_ps "
\$s = (New-Object -ComObject WScript.Shell).CreateShortcut($(win_psq "$(win_path "$lnk")"))
\$s.TargetPath = $(win_psq "$(win_path "$target")")
\$s.Arguments = $(win_psq "$pre--user-data-dir=\"$(win_path "$udd")\"")
\$s.IconLocation = $(win_psq "$(win_path "$icon"),0")
\$s.Description = $(win_psq "$desc (claude-profiler)")
\$s.Save()
$set_aumid" >/dev/null || cp_die "Falha ao criar o atalho $lnk"
}

# Imprime alvo, argumentos e ícone do atalho, um por linha.
win_shortcut_read() {
  win_ps "\$s = (New-Object -ComObject WScript.Shell).CreateShortcut($(win_psq "$(win_path "$1")")); \$s.TargetPath; \$s.Arguments; \$s.IconLocation"
}

# Pasta com a cópia local do Claude de um perfil full.
win_payload_dir() {
  printf '%s/%s' "$CP_WIN_APPS_DIR" "$(basename "$1" "$CP_APP_EXT")"
}

# win_write_launcher <lnk> <config_dir> <full|wrapper> <nome>
#
# O "launcher" no Windows é o próprio atalho: full abre a cópia local do
# Claude; wrapper abre o Claude instalado. Ambos passam o --user-data-dir do
# perfil.
win_write_launcher() {
  local app_path="$1" config_dir="$2" type="$3" display_name="$4"
  local target icon payload aumid

  if [ "$type" = "wrapper" ]; then
    target="$CP_WIN_LAUNCH_EXE"
    # shortcut: no app da Store este caminho tem a versão no nome; depois de
    # atualizar o Claude o ícone some até rodar `sync` ou `repair`.
    icon="$CP_ORIGINAL_APP/$WIN_EXE"
  else
    payload="$(win_payload_dir "$app_path")"
    target="$payload/$WIN_EXE"
    icon="$target"
    [ -f "$payload/profile.ico" ] && icon="$payload/profile.ico"
    # Abre pelo launcher, que dá às janelas a identidade deste atalho: sem isso
    # o Windows usa o "Claude.lnk" que a cópia cria para si, com o ícone padrão
    # (ver templates/launcher-windows.cs).
    if win_launcher_ensure; then
      aumid="ClaudeProfiler.$(printf '%s' "$display_name" | tr -cd 'A-Za-z0-9')"
      win_shortcut_write "$app_path" "$WIN_LAUNCHER" "$config_dir/user-data" "$icon" "$display_name" \
        "$aumid \"$(win_path "$target")\" " "$aumid"
      return 0
    fi
    cp_log_warn "Não foi possível compilar o launcher; o ícone do perfil pode voltar ao padrão na barra de tarefas."
  fi

  win_shortcut_write "$app_path" "$target" "$config_dir/user-data" "$icon" "$display_name"
}

# Compila o launcher dos perfis full (templates/launcher-windows.cs) com o
# Add-Type do PowerShell, se faltar ou se o código for mais novo. Com um perfil
# aberto o .exe fica travado: segue o antigo, que continua funcionando.
win_launcher_ensure() {
  local src="$CP_TEMPLATES_DIR/launcher-windows.cs" dir new
  [ -f "$WIN_LAUNCHER" ] && [ ! "$src" -nt "$WIN_LAUNCHER" ] && return 0
  dir="$(dirname "$WIN_LAUNCHER")"
  new="${WIN_LAUNCHER%.exe}.new.exe" # sem terminar em .exe o Add-Type gera uma DLL
  cp_ensure_dir "$dir"
  cp "$src" "$dir/launcher.cs" # o Add-Type lê de um caminho do Windows
  rm -f "$new"
  win_ps "Add-Type -TypeDefinition (Get-Content -Raw $(win_psq "$(win_path "$dir/launcher.cs")")) -OutputAssembly $(win_psq "$(win_path "$new")") -OutputType WindowsApplication" >/dev/null 2>&1 \
    && mv -f "$new" "$WIN_LAUNCHER" 2>/dev/null
  rm -f "$dir/launcher.cs" "$new"
  [ -f "$WIN_LAUNCHER" ]
}

# --- Equivalentes de lib/bundle.sh -------------------------------------------

bundle_require_original() {
  if [ -z "$CP_ORIGINAL_APP" ] || [ ! -f "$CP_ORIGINAL_APP/$WIN_EXE" ]; then
    cp_die "Claude Desktop não encontrado no Windows (procurei o app da Microsoft Store e %LOCALAPPDATA%\\AnthropicClaude). Instale o Claude Desktop antes de criar perfis."
  fi
}

bundle_codesign() { return 0; }
bundle_register() { :; }
bundle_unregister() { :; }

bundle_disk_path() {
  local payload
  payload="$(win_payload_dir "$1")"
  if [ -d "$payload" ]; then printf '%s' "$payload"; else printf '%s' "$1"; fi
}

# Versão do claude.exe de uma pasta do app (o Claude original), ou do app que
# o atalho de um perfil abre.
bundle_version() {
  local path="$1" exe v
  if [ -f "$path/$WIN_EXE" ]; then
    exe="$path/$WIN_EXE"
  elif [ -f "$(win_payload_dir "$path")/$WIN_EXE" ]; then
    exe="$(win_payload_dir "$path")/$WIN_EXE"
  else
    exe="$CP_ORIGINAL_APP/$WIN_EXE"
  fi
  v="$(win_ps "(Get-Item -LiteralPath $(win_psq "$(win_path "$exe")")).VersionInfo.ProductVersion" 2>/dev/null || true)"
  printf '%s' "${v:-unknown}"
}

# bundle_create <lnk> <config_dir> <force:0|1> [nome]
#
# Perfil full: copia a pasta do Claude instalado para CP_WIN_APPS_DIR e cria o
# atalho para essa cópia. Depois disso o perfil não depende mais do Claude
# instalado.
bundle_create() {
  local app_path="$1"
  local config_dir="$2"
  local force="${3:-0}"
  local display_name="${4:-$(basename "$1" "$CP_APP_EXT")}"
  local payload
  payload="$(win_payload_dir "$app_path")"

  bundle_require_original

  if [ -e "$app_path" ] || [ -e "$payload" ]; then
    if [ "$force" = "1" ]; then
      bundle_remove "$app_path" >/dev/null
    else
      cp_die "Já existe um perfil em '$app_path'. Use 'claude-profiler remove' primeiro ou 'sync' para recriar."
    fi
  fi

  cp_log_info "Copiando o Claude Desktop -> $payload ..."
  cp_ensure_dir "$payload"
  # robocopy (lado Windows) é muito mais rápido que `cp -R` através do /mnt/c.
  if ! win_ps "robocopy $(win_psq "$(win_path "$CP_ORIGINAL_APP")") $(win_psq "$(win_path "$payload")") /E /NFL /NDL /NJH /NJS /NP /R:1 /W:1 | Out-Null; exit [int](\$LASTEXITCODE -ge 8)" >/dev/null \
    || [ ! -f "$payload/$WIN_EXE" ]; then
    rm -rf "$payload"
    cp_die "Falha ao copiar $CP_ORIGINAL_APP para $payload"
  fi

  win_write_launcher "$app_path" "$config_dir" "full" "$display_name"
  cp_log_success "Perfil criado: $app_path"
}

# bundle_create_wrapper <lnk> <config_dir> <force:0|1> [nome]
#
# Perfil wrapper: só um atalho (poucos KB) que abre o Claude instalado com o
# --user-data-dir do perfil.
bundle_create_wrapper() {
  local app_path="$1"
  local config_dir="$2"
  local force="${3:-0}"
  local display_name="${4:-$(basename "$1" "$CP_APP_EXT")}"

  bundle_require_original
  [ -e "$CP_WIN_LAUNCH_EXE" ] || cp_die "Executável do Claude não encontrado em $CP_WIN_LAUNCH_EXE"

  if [ -e "$app_path" ] || [ -e "$(win_payload_dir "$app_path")" ]; then
    if [ "$force" = "1" ]; then
      bundle_remove "$app_path" >/dev/null
    else
      cp_die "Já existe um perfil em '$app_path'. Use 'claude-profiler remove' primeiro ou 'sync' para recriar."
    fi
  fi

  cp_log_info "Criando atalho (wrapper) -> $(basename "$app_path") ..."
  win_write_launcher "$app_path" "$config_dir" "wrapper" "$display_name"
  cp_log_success "Casca criada: $app_path"
}

# win_payload_in_use <pasta>: algum claude.exe está rodando de dentro dela?
win_payload_in_use() {
  [ -n "$(win_ps "Get-CimInstance Win32_Process -Filter \"Name='$WIN_EXE'\" | Where-Object { \$_.ExecutablePath -like $(win_psq "$(win_path "$1")\\*") } | Select-Object -First 1 -ExpandProperty ProcessId" 2>/dev/null)" ]
}

# Remove o atalho e, em perfis full, a cópia local do Claude.
bundle_remove() {
  local app_path="$1" payload name
  name="$(basename "$app_path" "$CP_APP_EXT")"
  payload="$(win_payload_dir "$app_path")"
  # Nunca apagar CP_WIN_APPS_DIR inteiro por causa de um nome vazio.
  [ -n "$name" ] || return 0

  [ -e "$app_path" ] || [ -d "$payload" ] || return 0
  # O Windows trava os arquivos de um perfil aberto: o rm apagaria só parte
  # da cópia e deixaria o perfil quebrado. Checa antes de apagar qualquer coisa.
  if [ -d "$payload" ] && win_payload_in_use "$payload"; then
    cp_die "O perfil '$name' está aberto. Feche-o (inclusive na bandeja do sistema) e tente de novo."
  fi
  rm -f "$app_path"
  rm -rf "$payload"
  cp_log_success "Perfil removido do disco: $app_path"
}

# --- Ícones -------------------------------------------------------------------

# Converte uma imagem (png/jpg/bmp/gif) em .ico 256x256 usando o
# System.Drawing do Windows (dispensa ImageMagick). O PNG vai embutido no
# .ico, formato aceito pelo Windows desde o Vista.
win_image_to_ico() {
  local src="$1" dest="$2"
  win_ps "
Add-Type -AssemblyName System.Drawing
\$img = [System.Drawing.Image]::FromFile($(win_psq "$(win_path "$src")"))
\$bmp = New-Object System.Drawing.Bitmap 256, 256
\$g = [System.Drawing.Graphics]::FromImage(\$bmp)
\$g.InterpolationMode = 'HighQualityBicubic'
\$g.DrawImage(\$img, 0, 0, 256, 256)
\$g.Dispose(); \$img.Dispose()
\$ms = New-Object System.IO.MemoryStream
\$bmp.Save(\$ms, [System.Drawing.Imaging.ImageFormat]::Png)
\$png = \$ms.ToArray()
\$w = New-Object System.IO.BinaryWriter([System.IO.File]::Create($(win_psq "$(win_path "$dest")")))
\$w.Write([uint16]0); \$w.Write([uint16]1); \$w.Write([uint16]1)
\$w.Write([byte]0); \$w.Write([byte]0); \$w.Write([byte]0); \$w.Write([byte]0)
\$w.Write([uint16]1); \$w.Write([uint16]32); \$w.Write([uint32]\$png.Length); \$w.Write([uint32]22)
\$w.Write(\$png); \$w.Close()" >/dev/null 2>&1 && [ -s "$dest" ]
}

# icon_install <lnk> <arquivo>
#
# Aplica um ícone customizado a um perfil full (o .ico fica dentro da cópia
# local do Claude). Como no macOS, nunca falha a operação: se o ícone não
# puder ser aplicado, mantém o padrão e avisa.
icon_install() {
  local app_path="$1"
  local source="$2"
  local payload ico ext png

  if [ ! -f "$source" ]; then
    cp_log_warn "Arquivo de ícone não encontrado: $source (mantendo ícone padrão)"
    return 0
  fi
  source="$(cp_resolve_path "$source")"

  payload="$(win_payload_dir "$app_path")"
  if [ ! -d "$payload" ]; then
    cp_log_warn "Ícone customizado só se aplica a perfis full; mantendo o ícone do Claude."
    return 0
  fi
  ico="$payload/profile.ico"
  ext="$(printf '%s' "$source" | awk -F. '{print tolower($NF)}')"

  case "$ext" in
    ico)
      cp "$source" "$ico"
      ;;
    png|jpg|jpeg|bmp|gif)
      win_image_to_ico "$source" "$ico" || {
        cp_log_warn "Falha ao converter $source para .ico (mantendo ícone padrão)"
        return 0
      }
      ;;
    svg)
      png="$(mktemp -t claude-profiler-icon.XXXXXX).png"
      if ! icon_svg_to_png "$source" "$png" || ! win_image_to_ico "$png" "$ico"; then
        rm -f "$png"
        cp_log_warn "SVG requer ImageMagick (convert/magick), não encontrado ou falhou. Mantendo ícone padrão."
        return 0
      fi
      rm -f "$png"
      ;;
    *)
      cp_log_warn "Formato de ícone não suportado no Windows: .$ext (use .ico, .png, .jpg ou .svg)"
      return 0
      ;;
  esac

  win_ps "\$s = (New-Object -ComObject WScript.Shell).CreateShortcut($(win_psq "$(win_path "$app_path")")); \$s.IconLocation = $(win_psq "$(win_path "$ico"),0"); \$s.Save(); ie4uinit.exe -show" >/dev/null 2>&1 \
    || cp_log_warn "Não foi possível aplicar o ícone ao atalho $app_path"
  cp_log_success "Ícone aplicado em $(basename "$app_path")"
}

# --- Processos ------------------------------------------------------------------

# Um perfil (full ou wrapper) está em execução se algum claude.exe tiver o
# --user-data-dir dele na linha de comando. A lista de processos é lida uma
# vez por execução (o `status` pergunta por todos os perfis).
cp_is_profile_running() {
  local udd="${3:-}"
  [ -n "$udd" ] || return 1
  if [ -z "${CP_WIN_PROCS+x}" ]; then
    CP_WIN_PROCS="$(win_ps "Get-CimInstance Win32_Process -Filter \"Name='$WIN_EXE'\" | ForEach-Object { \$_.CommandLine }" 2>/dev/null || true)"
  fi
  printf '%s\n' "$CP_WIN_PROCS" | grep -F -- "--user-data-dir=" | grep -qiF -- "$(win_path "$udd")"
}

cp_is_running() { return 1; }

# --- Comandos com comportamento próprio no Windows ---------------------------

# profile_open <nome> [-- args extras]
profile_open() {
  local raw_name="${1:-}"
  [ -n "$raw_name" ] || cp_die "Uso: claude-profiler open <nome> [-- args...]"
  shift || true
  [ "${1:-}" = "--" ] && shift
  local id app_path extra="" arg
  id="$(profile_resolve_id "$raw_name")" || cp_die "Perfil '$raw_name' não encontrado"
  app_path="$(meta_get "$id" app)"
  [ -e "$app_path" ] || cp_die "Atalho não encontrado em $app_path (rode 'claude-profiler repair')"

  # Argumentos extras vão entre aspas na linha de comando do Windows.
  for arg in "$@"; do
    extra="$extra \"$(printf '%s' "$arg" | sed 's/"/\\"/g')\""
  done

  cp_log_info "Abrindo $app_path ..."
  win_ps "\$s = (New-Object -ComObject WScript.Shell).CreateShortcut($(win_psq "$(win_path "$app_path")")); Start-Process -FilePath \$s.TargetPath -ArgumentList (\$s.Arguments + $(win_psq "$extra"))" >/dev/null \
    || cp_die "Falha ao abrir $app_path"
}

doctor_check_environment() {
  if [ -n "$CP_ORIGINAL_APP" ] && [ -f "$CP_ORIGINAL_APP/$WIN_EXE" ]; then
    doctor_ok "Claude Desktop encontrado ($CP_ORIGINAL_APP)"
  else
    doctor_fail "Claude Desktop não encontrado no Windows"
  fi
  if [ -n "$CP_WIN_LAUNCH_EXE" ] && [ -e "$CP_WIN_LAUNCH_EXE" ]; then
    doctor_ok "executável usado pelos perfis wrapper: $CP_WIN_LAUNCH_EXE"
  else
    doctor_fail "executável do Claude ausente: ${CP_WIN_LAUNCH_EXE:-(não detectado)}"
  fi

  if [ -x "$WIN_POWERSHELL" ]; then
    doctor_ok "dependência obrigatória disponível: powershell.exe"
  else
    doctor_fail "dependência obrigatória ausente: powershell.exe"
  fi

  local cmd
  for cmd in iconv base64 zip unzip; do
    if cp_has_cmd "$cmd"; then
      doctor_ok "dependência obrigatória disponível: $cmd"
    else
      doctor_fail "dependência obrigatória ausente: $cmd"
    fi
  done
  if cp_has_cmd wslpath || cp_has_cmd cygpath; then
    doctor_ok "conversão de caminhos disponível (wslpath/cygpath)"
  else
    doctor_fail "dependência obrigatória ausente: wslpath (WSL) ou cygpath (Git Bash)"
  fi

  if cp_has_cmd jq; then
    doctor_ok "dependência opcional disponível: jq"
  else
    doctor_warn "dependência opcional ausente: jq (funcionalidade reduzida, não bloqueante)"
  fi
  if deps_has_imagemagick; then
    doctor_ok "dependência opcional disponível: ImageMagick (magick/convert)"
  else
    doctor_warn "dependência opcional ausente: ImageMagick, usado só para ícones .svg (instale com: claude-profiler deps)"
  fi
}

# doctor_check_bundle <lnk> <type> <config>
doctor_check_bundle() {
  local app="$1" type="$2" config="$3"
  local info target args icon expected

  info="$(win_shortcut_read "$app" 2>/dev/null)" || { doctor_fail "não foi possível ler o atalho $app"; return 0; }
  target="$(printf '%s\n' "$info" | sed -n 1p)"
  args="$(printf '%s\n' "$info" | sed -n 2p)"
  icon="$(printf '%s\n' "$info" | sed -n 3p)"

  if [ "$type" = "wrapper" ]; then
    expected="$CP_WIN_LAUNCH_EXE"
    if [ -f "$CP_ORIGINAL_APP/$WIN_EXE" ]; then
      doctor_ok "Claude original presente: $CP_ORIGINAL_APP"
    else
      doctor_fail "Claude original ausente — perfis wrapper não abrem sem ele"
    fi
  else
    expected="$(win_payload_dir "$app")/$WIN_EXE"
    # Perfis full abrem pelo launcher, que recebe o claude.exe da cópia.
    if [ "$(printf '%s' "$target" | tr '[:upper:]' '[:lower:]')" = "$(win_path "$WIN_LAUNCHER" | tr '[:upper:]' '[:lower:]')" ] \
      && [ -f "$WIN_LAUNCHER" ]; then
      case "$args" in *"\"$(win_path "$expected")\""*) target="$(win_path "$expected")" ;; esac
    else
      doctor_warn "atalho abre o Claude sem o launcher: o ícone pode voltar ao padrão na barra de tarefas (rode 'claude-profiler repair')"
    fi
  fi

  if [ -e "$expected" ] \
    && [ "$(printf '%s' "$target" | tr '[:upper:]' '[:lower:]')" = "$(win_path "$expected" | tr '[:upper:]' '[:lower:]')" ]; then
    doctor_ok "atalho abre $target"
  else
    doctor_fail "atalho não abre $(win_path "$expected" 2>/dev/null || printf '%s' "$expected") (rode 'claude-profiler repair')"
  fi

  case "$args" in
    *"--user-data-dir=\"$(win_path "$config/user-data")\""*)
      doctor_ok "atalho usa o --user-data-dir do perfil" ;;
    *)
      doctor_fail "atalho sem o --user-data-dir do perfil (rode 'claude-profiler repair')" ;;
  esac

  icon="${icon%,*}"
  if [ -n "$icon" ] && [ -f "$(unix_path "$icon")" ]; then
    doctor_ok "ícone do atalho presente"
  else
    doctor_warn "ícone do atalho não existe mais: $icon (rode 'claude-profiler repair')"
  fi
}

# Reparo de um perfil full: recria a cópia local se ela sumiu; senão só
# regrava o atalho (barato).
repair_one_full() {
  local id="$1" name="$2" app="$3" config="$4"
  if [ ! -f "$(win_payload_dir "$app")/$WIN_EXE" ]; then
    cp_log_warn "Cópia local do Claude ausente, recriando a partir de $CP_ORIGINAL_APP"
    bundle_create "$app" "$config" "1" "$name"
  else
    win_write_launcher "$app" "$config" "full" "$name"
  fi
}

repair_one_wrapper() {
  local id="$1" name="$2" app="$3" config="$4"
  if [ ! -f "$CP_ORIGINAL_APP/$WIN_EXE" ]; then
    cp_log_error "Claude original ausente: o perfil '$id' não abrirá até o Claude Desktop ser reinstalado."
    return 0
  fi
  win_write_launcher "$app" "$config" "wrapper" "$name"
}

# --- Login SSO: links claude:// -------------------------------------------------
#
# O retorno do login SSO chega como um link claude://. O Claude da Microsoft
# Store registra esse protocolo para o próprio pacote, e o Windows entrega o
# link sempre à instância principal (sem --user-data-dir). O registro em
# HKCU\Software\Classes\claude que o app também grava é ignorado.
#
# Para desviar o link, o claude-profiler se registra como um app que abre
# links claude:// (ProgId abaixo). O usuário o escolhe como padrão UMA vez nas
# Configurações (o Windows protege essa escolha com hash; programas não podem
# fazê-la). Fora do login, o comando repassa o link ao Claude principal, como
# antes; durante `redirect`, aponta para o perfil.
WIN_PROTO_PROGID="ClaudeProfiler.claude"

# win_protocol_set <comando>: registra o app e define o comando do link.
win_protocol_set() {
  win_ps "
function K(\$p) { if (-not (Test-Path \$p)) { New-Item \$p -Force | Out-Null } }
\$c = 'HKCU:\Software\Classes\\$WIN_PROTO_PROGID'
K \"\$c\shell\open\command\"
Set-ItemProperty \$c '(default)' 'URL:claude (Claude Profiler)'
Set-ItemProperty \$c 'URL Protocol' ''
# Sem nome próprio, o Windows lista este app como \"Claude\" (nome do exe do
# comando), igual ao Claude da Store, e não dá para escolher o certo.
K \"\$c\Application\"
Set-ItemProperty \"\$c\Application\" 'ApplicationName' 'Claude Profiler'
Set-ItemProperty \"\$c\shell\open\" 'FriendlyAppName' 'Claude Profiler'
Set-ItemProperty \"\$c\shell\open\command\" '(default)' $(win_psq "$1")
\$a = 'HKCU:\Software\ClaudeProfiler\Capabilities'
K \"\$a\URLAssociations\"
Set-ItemProperty \$a 'ApplicationName' 'Claude Profiler'
Set-ItemProperty \$a 'ApplicationDescription' 'Abre links claude:// no perfil certo do Claude'
Set-ItemProperty \"\$a\URLAssociations\" 'claude' '$WIN_PROTO_PROGID'
K 'HKCU:\Software\RegisteredApplications'
Set-ItemProperty 'HKCU:\Software\RegisteredApplications' 'Claude Profiler' 'Software\ClaudeProfiler\Capabilities'" >/dev/null
}

# ProgId escolhido pelo usuário para links claude://. O Windows 11 recente
# grava em UserChoiceLatest\ProgId; versões anteriores, em UserChoice.
win_protocol_choice() {
  win_ps "
\$k = 'HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\claude'
\$p = (Get-ItemProperty \"\$k\UserChoiceLatest\ProgId\" -ErrorAction SilentlyContinue).ProgId
if (-not \$p) { \$p = (Get-ItemProperty \"\$k\UserChoice\" -ErrorAction SilentlyContinue).ProgId }
\$p"
}

# Comando que repassa o link ao Claude principal (comportamento normal).
win_protocol_default_cmd() {
  printf '"%s" -- "%%1"' "$(win_path "$CP_WIN_LAUNCH_EXE")"
}

win_protocol_restore() {
  win_protocol_set "$(win_protocol_default_cmd)" 2>/dev/null || true
}

# profile_stop <nome> — encerra os claude.exe do perfil: os que usam o
# --user-data-dir dele (full e wrapper) e os que rodam da cópia local (full).
profile_stop() {
  local raw_name="${1:-}"
  [ -n "$raw_name" ] || cp_die "Uso: claude-profiler stop <nome>"
  local id app_path udd n
  id="$(profile_resolve_id "$raw_name")" || cp_die "Perfil '$raw_name' não encontrado"
  app_path="$(meta_get "$id" app)"
  udd="$(meta_get "$id" config)/user-data"
  n="$(win_ps "\$p = Get-CimInstance Win32_Process -Filter \"Name='$WIN_EXE'\" | Where-Object {
  \$_.CommandLine -like $(win_psq "*--user-data-dir=*$(win_path "$udd")*") -or
  \$_.ExecutablePath -like $(win_psq "$(win_path "$(win_payload_dir "$app_path")")\\*") }
\$p | ForEach-Object { Stop-Process -Id \$_.ProcessId -Force -ErrorAction SilentlyContinue }
(\$p | Measure-Object).Count")" || cp_die "Não foi possível consultar os processos do Windows."
  if [ "${n:-0}" -gt 0 ]; then
    cp_log_success "Perfil '$id' encerrado ($n processos)."
  else
    cp_log_info "Perfil '$id' não está aberto."
  fi
}

# profile_redirect <nome>
profile_redirect() {
  local raw_name="${1:-}"
  [ -n "$raw_name" ] || cp_die "Uso: claude-profiler redirect <nome>"
  local id app_path config info target args
  id="$(profile_resolve_id "$raw_name")" || cp_die "Perfil '$raw_name' não encontrado"
  app_path="$(meta_get "$id" app)"
  config="$(meta_get "$id" config)"
  [ -e "$app_path" ] || cp_die "Atalho não encontrado em $app_path (rode 'claude-profiler repair')"

  info="$(win_shortcut_read "$app_path")"
  target="$(printf '%s\n' "$info" | sed -n 1p)"
  args="$(printf '%s\n' "$info" | sed -n 2p)"

  win_protocol_set "$(win_protocol_default_cmd)"
  local choice
  choice="$(win_protocol_choice)"
  if [ "$choice" != "$WIN_PROTO_PROGID" ]; then
    cp_log_warn "Falta um passo, feito uma única vez: escolher o 'Claude Profiler' para abrir links CLAUDE (hoje: ${choice:-nenhum})."
    printf '  Nas Configurações do Windows (abrindo agora): Aplicativos > Aplicativos padrão >\n'
    printf '  "Escolher padrões por tipo de link" > CLAUDE > Claude Profiler.\n'
    printf '  Depois, rode de novo: claude-profiler redirect %s\n' "$id"
    win_ps "Start-Process 'ms-settings:defaultapps'" >/dev/null 2>&1 || true
    return 1
  fi

  # Aconteça o que acontecer (Enter, Ctrl+C, erro), os links voltam ao
  # Claude principal.
  trap 'win_protocol_restore' EXIT
  trap 'win_protocol_restore; exit 130' INT TERM
  win_protocol_set "\"$target\" $args -- \"%1\""

  cp_is_profile_running "$app_path" "" "$config/user-data" || profile_open "$id"

  printf '\nOs links claude:// agora abrem no perfil "%s".\n' "$(meta_get "$id" name)"
  printf 'Faça o login (SSO) na janela desse perfil. Quando o login terminar,\n'
  printf 'pressione Enter aqui para devolver os links ao Claude principal. '
  read -r _ || true

  win_protocol_restore
  trap - EXIT INT TERM
  cp_log_success "Links claude:// devolvidos ao Claude principal."
}

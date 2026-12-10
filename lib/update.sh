#!/bin/bash
#
# lib/update.sh — auto-atualização da ferramenta (comando `update`).
#
[ -n "${CP_UPDATE_SH_LOADED:-}" ] && return 0
CP_UPDATE_SH_LOADED=1

# Monta a URL do tarball da branch pedida (ou usa CP_UPDATE_URL, se definida).
update_url() {
  local branch="$1"
  printf '%s' "${CP_UPDATE_URL:-https://github.com/$CP_REPO_SLUG/archive/refs/heads/$branch.tar.gz}"
}

# Baixa o tarball da branch informada e extrai a árvore do repositório
# DIRETAMENTE em <dest> (removendo a pasta de topo que o GitHub adiciona ao
# archive, via --strip-components=1). Retorna != 0 em qualquer falha, sem
# deixar o processo em estado inconsistente para o chamador.
update_fetch() {
  local dest="$1"
  local branch="$2"
  local url tarball
  url="$(update_url "$branch")"
  tarball="$dest/.update-src.tar.gz"

  if ! curl -fsSL "$url" -o "$tarball"; then
    cp_log_error "Não foi possível baixar a atualização de: $url"
    cp_log_error "Verifique a conexão e se o repositório é público."
    return 1
  fi

  if ! tar -xzf "$tarball" -C "$dest" --strip-components=1; then
    cp_log_error "Falha ao extrair o pacote de atualização."
    return 1
  fi

  rm -f "$tarball"
  return 0
}

# Lê o valor de CP_VERSION de um arquivo lib/common.sh (ex.: o recém-instalado).
# Ecoa "desconhecida" se o arquivo não existir ou não tiver a chave.
update_read_version() {
  local file="$1" v=""
  [ -f "$file" ] || { printf 'desconhecida'; return 0; }
  v="$(grep -m1 '^CP_VERSION=' "$file" 2>/dev/null || true)"
  v="${v#CP_VERSION=}"
  v="${v#\"}"
  v="${v%\"}"
  if [ -n "$v" ]; then printf '%s' "$v"; else printf 'desconhecida'; fi
}

# Comando `update`: baixa a última versão da ferramenta do GitHub e reinstala.
# Wrapper fino que garante a limpeza do diretório temporário em qualquer saída
# (usa `|| status=$?` para não deixar o `set -e` abortar antes da limpeza).
update_run() {
  cp_require_cmd curl "curl é nativo do macOS — verifique seu PATH."
  cp_require_cmd tar  "tar é nativo do macOS — verifique seu PATH."

  local tmp status=0
  tmp="$(mktemp -d)" || cp_die "Não foi possível criar diretório temporário."
  update_perform "$tmp" "$@" || status=$?
  rm -rf "$tmp"
  return "$status"
}

# Faz o trabalho de fato, dentro de <tmp>. Nunca remove <tmp> (é o wrapper
# update_run quem limpa). Sempre reinstala a última versão da branch escolhida.
update_perform() {
  local tmp="$1"; shift
  local branch="$CP_UPDATE_BRANCH"

  # --- Argumentos: [--branch <nome>] / [-b <nome>] ---------------------------
  while [ $# -gt 0 ]; do
    case "$1" in
      --branch|-b)
        [ $# -ge 2 ] || { cp_log_error "Faltou o nome da branch após $1."; return 1; }
        branch="$2"; shift 2 ;;
      --branch=*)
        branch="${1#*=}"; shift ;;
      *)
        cp_log_error "Argumento desconhecido para update: $1"
        cp_log_error "Uso: claude-profiler update [--branch <nome>]"
        return 1 ;;
    esac
  done
  [ -n "$branch" ] || { cp_log_error "Nome de branch vazio."; return 1; }

  local old_version="$CP_VERSION"
  cp_log_info "Atualizando claude-profiler (branch: $branch) ..."

  local backup="$tmp/backup" src="$tmp/src"
  mkdir -p "$src"

  # --- Backup de segurança da instalação atual -------------------------------
  # install.sh faz `rm -rf lib/ templates/ assets/` antes de recopiar; se algo
  # falhar no meio, restauramos este backup por cima de CP_HOME.
  if [ -d "$CP_HOME" ]; then
    cp -R "$CP_HOME" "$backup" \
      || { cp_log_error "Falha ao fazer backup de $CP_HOME; abortando."; return 1; }
  fi

  # --- Download + extração ---------------------------------------------------
  # Ainda não tocamos em CP_HOME aqui: em caso de falha, nada foi alterado.
  update_fetch "$src" "$branch" || return 1

  # --- Reinstala rodando o install.sh da versão baixada ----------------------
  if ! ( cd "$src" && bash install.sh ); then
    cp_log_error "Falha ao reinstalar; restaurando a versão anterior ..."
    if [ -d "$backup" ]; then
      rm -rf "$CP_HOME"
      if cp -R "$backup" "$CP_HOME"; then
        cp_log_info "Versão anterior restaurada."
      else
        cp_log_error "ATENÇÃO: não foi possível restaurar o backup em $backup."
      fi
    fi
    return 1
  fi

  # --- Relatório de versão ---------------------------------------------------
  local new_version
  new_version="$(update_read_version "$CP_HOME/lib/common.sh")"
  if [ "$new_version" = "$old_version" ]; then
    cp_log_success "claude-profiler reinstalado na v$old_version (branch $branch)."
  else
    cp_log_success "claude-profiler atualizado: v$old_version → v$new_version."
  fi

  # A CLI já está atualizada: um problema com a GUI só gera aviso.
  update_gui "$tmp" || cp_log_warn "Não foi possível atualizar a GUI; a CLI foi atualizada normalmente."
  return 0
}

# Release de onde vêm os instaladores da GUI (publicados pelo workflow gui.yml).
update_gui_release_url() {
  printf '%s' "${CP_GUI_RELEASE_URL:-https://github.com/$CP_REPO_SLUG/releases/latest}"
}

# Versão instalada da GUI (vazio se não der para ler).
update_gui_installed_version() {
  case "$CP_PLATFORM" in
    macos) defaults read "$1/Contents/Info" CFBundleShortVersionString 2>/dev/null ;;
    windows) win_ps "(Get-Item $(win_psq "$(win_path "$1")")).VersionInfo.ProductVersion" 2>/dev/null ;;
  esac
}

# update_gui <tmp>
#
# Se a GUI (Claude Profiler) estiver instalada, troca-a pela versão da última
# Release do GitHub, quando for diferente da instalada. Sem GUI instalada,
# não faz nada.
update_gui() {
  local tmp="$1" app asset
  case "$CP_PLATFORM" in
    macos)
      app="${CP_GUI_APP:-/Applications/Claude Profiler.app}"
      asset="claude-profiler-gui-macos.dmg" ;;
    windows)
      app="${CP_GUI_APP:-${WIN_LOCALAPPDATA:-}/Claude Profiler/claude-profiler-gui.exe}"
      asset="claude-profiler-gui-windows-x64-setup.exe"
      tmp="${WIN_LOCALAPPDATA:-}/Temp" ;; # o instalador precisa rodar de uma pasta do Windows
    *) return 0 ;;
  esac
  [ -e "$app" ] || return 0

  # /releases/latest redireciona para /releases/tag/v<versão>.
  local url latest installed
  url="$(update_gui_release_url)"
  latest="$(curl -fsI "$url" | tr -d '\r' | sed -n 's|^[Ll]ocation: .*/releases/tag/v\{0,1\}||p')"
  if [ -z "$latest" ]; then
    cp_log_warn "Nenhuma release da GUI encontrada em $url; GUI mantida como está."
    return 0
  fi
  installed="$(update_gui_installed_version "$app" | tr -d '\r')"
  if [ "$installed" = "$latest" ]; then
    cp_log_success "GUI já está na v$latest."
    return 0
  fi

  local file="$tmp/$asset"
  cp_log_info "Atualizando a GUI: v${installed:-?} → v$latest ..."
  curl -fsSL "$url/download/$asset" -o "$file" || { cp_log_error "Falha ao baixar $url/download/$asset"; return 1; }

  local rc=0
  case "$CP_PLATFORM" in
    windows)
      # /S: instalação silenciosa por cima da atual. Ela fecha a GUI aberta (inclusive
      # a que pediu o update), então a reabrimos depois.
      win_ps "\$open = Get-Process claude-profiler-gui -ErrorAction SilentlyContinue
Start-Process -Wait -FilePath $(win_psq "$(win_path "$file")") -ArgumentList '/S'
if (\$open) { Start-Process $(win_psq "$(win_path "$app")") }" >/dev/null || rc=$?
      ;;
    macos)
      local mnt="$tmp/gui-dmg"
      mkdir -p "$mnt"
      if hdiutil attach -nobrowse -quiet -mountpoint "$mnt" "$file"; then
        # Copia ao lado antes de trocar: se a cópia falhar, a GUI atual fica intacta.
        rm -rf "$app.new"
        { ditto "$mnt/Claude Profiler.app" "$app.new" && rm -rf "$app" && mv "$app.new" "$app"; } || rc=$?
        hdiutil detach -quiet "$mnt" || true
      else
        rc=1
      fi
      ;;
  esac
  rm -f "$file"
  [ "$rc" -eq 0 ] || return "$rc"
  cp_log_success "GUI atualizada para a v$latest."
}

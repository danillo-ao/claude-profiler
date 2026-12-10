#!/bin/bash
#
# lib/common.sh — constantes globais, logging e utilitários compartilhados.
#
# Compatível com bash 3.2 (bash nativo do macOS): sem arrays associativos,
# sem ${var,,}, sem `mapfile`, sem `readarray`.
#
[ -n "${CP_COMMON_SH_LOADED:-}" ] && return 0
CP_COMMON_SH_LOADED=1

CP_VERSION="1.6.2"

# --- Diretórios e caminhos padrão -------------------------------------------
CP_HOME="${CP_HOME:-$HOME/.claude-profiler}"
CP_LIB_DIR="${CP_SCRIPT_DIR:-$CP_HOME}/lib"
CP_TEMPLATES_DIR="${CP_SCRIPT_DIR:-$CP_HOME}/templates"
CP_ASSETS_DIR="${CP_SCRIPT_DIR:-$CP_HOME}/assets"
CP_DB_FILE="$CP_HOME/profiles.json"

# --- Plataforma ------------------------------------------------------------
# macos: implementação original (bundles .app).
# windows: WSL ou Git Bash gerenciando o Claude Desktop do Windows; os caminhos
# e as funções específicas do macOS são redefinidos por lib/windows.sh, que o
# executável carrega por último.
if [ -z "${CP_PLATFORM:-}" ]; then
  case "$(uname -s)" in
    Darwin) CP_PLATFORM="macos" ;;
    MINGW*|MSYS*|CYGWIN*) CP_PLATFORM="windows" ;;
    Linux)
      if grep -qi microsoft /proc/version 2>/dev/null; then
        CP_PLATFORM="windows"
      else
        CP_PLATFORM="linux"
      fi
      ;;
    *) CP_PLATFORM="unknown" ;;
  esac
fi

# Extensão do "app" de cada perfil (.app no macOS, atalho .lnk no Windows).
CP_APP_EXT=".app"

# CP_APPLICATIONS_DIR é sobrescrevível por ambiente (mesmo padrão de CP_HOME)
# para permitir testes end-to-end em sandbox, sem escrever no /Applications real.
if [ "$CP_PLATFORM" != "windows" ]; then
  CP_APPLICATIONS_DIR="${CP_APPLICATIONS_DIR:-/Applications}"
  CP_ORIGINAL_APP="$CP_APPLICATIONS_DIR/Claude.app"
  CP_APP_SUPPORT_DIR="$HOME/Library/Application Support"
fi

# --- Auto-atualização (comando `update`) ------------------------------------
# Repositório público de onde `update` baixa o tarball da última versão da
# ferramenta, e a branch padrão. A URL final é montada em lib/update.sh; a
# variável de ambiente CP_UPDATE_URL, se definida, tem precedência (hook de
# teste / mirror).
CP_REPO_SLUG="danillo-ao/claude-profiler"
CP_UPDATE_BRANCH="main"
CP_ALIASES_FILE="$HOME/.zshrc_claude_aliases"
CP_ZSHRC="$HOME/.zshrc"
CP_ALIAS_PREFIX="claude-"

# --- Cores (desativadas se não for um terminal) -----------------------------
if [ -t 1 ]; then
  CP_COLOR_RED=$'\033[0;31m'
  CP_COLOR_GREEN=$'\033[0;32m'
  CP_COLOR_YELLOW=$'\033[0;33m'
  CP_COLOR_BLUE=$'\033[0;34m'
  CP_COLOR_BOLD=$'\033[1m'
  CP_COLOR_RESET=$'\033[0m'
else
  CP_COLOR_RED=""
  CP_COLOR_GREEN=""
  CP_COLOR_YELLOW=""
  CP_COLOR_BLUE=""
  CP_COLOR_BOLD=""
  CP_COLOR_RESET=""
fi

# --- Logging -----------------------------------------------------------------
cp_log_info()    { printf '%s[info]%s %s\n'  "$CP_COLOR_BLUE"  "$CP_COLOR_RESET" "$*"; }
cp_log_success() { printf '%s[ ok ]%s %s\n'  "$CP_COLOR_GREEN" "$CP_COLOR_RESET" "$*"; }
cp_log_warn()    { printf '%s[warn]%s %s\n'  "$CP_COLOR_YELLOW" "$CP_COLOR_RESET" "$*" >&2; }
cp_log_error()   { printf '%s[fail]%s %s\n'  "$CP_COLOR_RED"   "$CP_COLOR_RESET" "$*" >&2; }
cp_die()         { cp_log_error "$*"; exit 1; }

# --- Detecção de comandos ------------------------------------------------------
cp_has_cmd() { command -v "$1" >/dev/null 2>&1; }

# Falha com mensagem clara se um comando obrigatório não existir.
cp_require_cmd() {
  local cmd="$1"
  local hint="${2:-}"
  if ! cp_has_cmd "$cmd"; then
    cp_log_error "Comando obrigatório não encontrado: $cmd"
    [ -n "$hint" ] && cp_log_error "$hint"
    exit 1
  fi
}

# Confirmação interativa. Uso: cp_confirm "Pergunta?" && faz_algo
cp_confirm() {
  local prompt="$1"
  local answer
  printf '%s [s/N] ' "$prompt"
  read -r answer
  case "$answer" in
    s|S|sim|SIM|y|Y|yes|YES) return 0 ;;
    *) return 1 ;;
  esac
}

# --- Normalização de nomes ---------------------------------------------------
# Converte "cliente a", "cliente_a" ou "Cliente-A" em "Cliente A" (Title Case).
cp_title_case() {
  local input="$1"
  local normalized
  # Observação: o conjunto de SET1 começa com "_" (não com "-") de propósito
  # — se começasse com "-", algumas implementações de `tr` (ex: GNU coreutils
  # no Linux) interpretam o argumento como uma opção de linha de comando em
  # vez de um conjunto de caracteres, e falham com "invalid option".
  normalized=$(printf '%s' "$input" | tr '_-' '  ')
  local result=""
  local word first rest
  for word in $normalized; do
    first=$(printf '%s' "$word" | cut -c1 | tr '[:lower:]' '[:upper:]')
    rest=$(printf '%s' "$word" | cut -c2- | tr '[:upper:]' '[:lower:]')
    if [ -z "$result" ]; then
      result="${first}${rest}"
    else
      result="${result} ${first}${rest}"
    fi
  done
  printf '%s' "$result"
}

# Converte um texto em slug minúsculo separado por hífens: "Cliente A" -> "cliente-a"
cp_slugify() {
  local input="$1"
  printf '%s' "$input" \
    | tr '[:upper:]' '[:lower:]' \
    | tr -s ' _' '-' \
    | sed 's/[^a-z0-9-]//g' \
    | sed 's/^-*//; s/-*$//'
}

# A partir do nome bruto informado pelo usuário, calcula todas as
# convenções de nomenclatura usadas pelo restante do projeto.
#
# Define as variáveis globais:
#   CP_CALC_ID            (slug, ex: "cliente-a")
#   CP_CALC_DISPLAY_NAME  (ex: "Claude Cliente A")
#   CP_CALC_APP_NAME      (ex: "Claude Cliente A.app")
#   CP_CALC_APP_PATH      (ex: /Applications/Claude Cliente A.app)
#   CP_CALC_CONFIG_NAME   (ex: "Claude-Cliente-A")
#   CP_CALC_CONFIG_PATH   (ex: ~/Library/Application Support/Claude-Cliente-A)
#   CP_CALC_ALIAS_NAME    (ex: "claude-cliente-a")
#
# Observação: este projeto não calcula nem atribui um CFBundleIdentifier
# próprio por perfil — o Info.plist duplicado é preservado como veio do
# Claude.app original (ver lib/bundle.sh).
cp_calc_names() {
  local raw="$1"
  local title
  title="$(cp_title_case "$raw")"

  CP_CALC_ID="$(cp_slugify "$title")"
  [ -n "$CP_CALC_ID" ] || cp_die "Nome de perfil inválido: '$raw'"

  CP_CALC_DISPLAY_NAME="Claude $title"
  CP_CALC_APP_NAME="${CP_CALC_DISPLAY_NAME}${CP_APP_EXT}"
  CP_CALC_APP_PATH="$CP_APPLICATIONS_DIR/$CP_CALC_APP_NAME"

  CP_CALC_CONFIG_NAME="Claude-$(printf '%s' "$title" | tr ' ' '-')"
  CP_CALC_CONFIG_PATH="$CP_APP_SUPPORT_DIR/$CP_CALC_CONFIG_NAME"

  CP_CALC_ALIAS_NAME="${CP_ALIAS_PREFIX}${CP_CALC_ID}"
}

# Igual a cp_calc_names, mas parte de um id e nome de exibição JÁ
# calculados anteriormente (ex: lidos de volta de profiles.json ou de um
# metadata.json exportado), em vez de um nome bruto digitado pelo usuário.
# Evita re-title-casing / re-prefixar "Claude " sobre um nome que já o tem
# — usado por lib/import.sh.
cp_calc_names_from_id() {
  local id="$1"
  local display_name="$2"

  CP_CALC_ID="$id"
  [ -n "$CP_CALC_ID" ] || cp_die "Id de perfil inválido"

  CP_CALC_DISPLAY_NAME="$display_name"
  CP_CALC_APP_NAME="${CP_CALC_DISPLAY_NAME}${CP_APP_EXT}"
  CP_CALC_APP_PATH="$CP_APPLICATIONS_DIR/$CP_CALC_APP_NAME"

  CP_CALC_CONFIG_NAME="Claude-$(cp_title_case "$id" | tr ' ' '-')"
  CP_CALC_CONFIG_PATH="$CP_APP_SUPPORT_DIR/$CP_CALC_CONFIG_NAME"

  CP_CALC_ALIAS_NAME="${CP_ALIAS_PREFIX}${CP_CALC_ID}"
}

# --- Diversos ------------------------------------------------------------------
cp_now_iso() { date -u +"%Y-%m-%dT%H:%M:%SZ"; }

# Escapa uma string para uso como valor dentro de um literal JSON. Cobre
# barra invertida, aspas e os caracteres de controle mais prováveis de
# aparecer por acidente (quebra de linha, tab, retorno de carro) — um
# caractere de controle não escapado tornaria o profiles.json gerado
# inválido para leitores estritos de JSON (ex: `plutil -lint`). Usa awk
# (e não `sed 's/\r/.../'`) porque o sed do macOS (BSD sed) não interpreta
# \t/\r/\n como caracteres de controle do lado esquerdo de uma substituição
# — só o awk faz isso de forma portátil aqui.
cp_json_escape() {
  awk -v ORS='' '
    {
      s = $0
      gsub(/\\/, "\\\\", s)
      gsub(/"/, "\\\"", s)
      gsub(/\t/, "\\t", s)
      gsub(/\r/, "\\r", s)
      if (NR > 1) printf "\\n"
      printf "%s", s
    }
  ' <<EOF_JSON_ESCAPE
$1
EOF_JSON_ESCAPE
}

# Valida se um arquivo contém JSON parseável. Retorna 0 se válido, 1 caso
# contrário. Usa `plutil -convert` (nativo do macOS), que — ao contrário de
# `plutil -lint` — de fato entende JSON (`-lint` só valida property lists no
# formato ASCII e reprova QUALQUER objeto JSON). Se `plutil` não existir, não
# há validador nativo disponível: retorna 0 (não reprova o que não foi possível
# verificar) — o chamador decide se ainda quer reportar validade.
cp_json_valid() {
  local file="$1"
  [ -f "$file" ] || return 1
  if cp_has_cmd plutil; then
    plutil -convert json -o /dev/null -- "$file" >/dev/null 2>&1
    return $?
  fi
  # Fora do macOS (WSL/Git Bash) não há plutil.
  if cp_has_cmd jq; then
    jq empty "$file" >/dev/null 2>&1
    return $?
  fi
  if cp_has_cmd python3; then
    python3 -m json.tool "$file" >/dev/null 2>&1
    return $?
  fi
  return 0
}

# Resolve um caminho de arquivo (relativo ou absoluto) para absoluto,
# sem exigir que o arquivo já exista completamente resolvido (só o
# diretório pai precisa existir). Usado principalmente para o valor de
# `--icon`: como ele é guardado em profiles.json e reutilizado depois por
# 'sync'/'repair' (possivelmente a partir de um diretório de trabalho
# diferente do de quando o perfil foi criado), um caminho relativo não
# resolvido faria o ícone "sumir" silenciosamente em uso futuro.
cp_resolve_path() {
  local input="$1"
  case "$input" in
    /*) printf '%s' "$input" ;;
    *)
      local dir base
      dir="$(cd "$(dirname "$input")" 2>/dev/null && pwd)"
      base="$(basename "$input")"
      if [ -n "$dir" ]; then
        printf '%s/%s' "$dir" "$base"
      else
        printf '%s' "$input"
      fi
      ;;
  esac
}

# Tamanho legível de um diretório/arquivo (ex: "482M").
cp_human_size() {
  local path="$1"
  if [ -e "$path" ]; then
    du -sh "$path" 2>/dev/null | awk '{print $1}'
  else
    printf '%s' "-"
  fi
}

# Verifica se um processo do bundle indicado está em execução.
cp_is_running() {
  local app_path="$1"
  pgrep -f "${app_path}/Contents/MacOS/" >/dev/null 2>&1
}

# cp_is_profile_running <app_path> <type> <user_data_dir>
#
# Verifica se um PERFIL está em execução, respeitando o tipo:
#   - full:    o processo roda a partir do próprio bundle, então basta o
#              caminho do .app (cp_is_running).
#   - wrapper: o processo é o binário ORIGINAL do Claude (o bundle da casca é
#              só um atalho e sai logo após lançar), então procurar pelo
#              caminho do .app NUNCA encontraria nada. A identificação é feita
#              pelo --user-data-dir exclusivo do perfil, que é justamente o
#              que a casca passa ao app.
cp_is_profile_running() {
  local app_path="$1"
  local type="${2:-full}"
  local user_data_dir="${3:-}"

  if [ "$type" = "wrapper" ]; then
    [ -n "$user_data_dir" ] || return 1
    pgrep -f -- "--user-data-dir=${user_data_dir}" >/dev/null 2>&1
  else
    cp_is_running "$app_path"
  fi
}

# Garante que um diretório exista.
cp_ensure_dir() { mkdir -p "$1"; }

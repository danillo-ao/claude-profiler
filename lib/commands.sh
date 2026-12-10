#!/bin/bash
#
# lib/commands.sh — roteador de comandos da CLI (ponto de entrada `cp_main`).
#
[ -n "${CP_COMMANDS_SH_LOADED:-}" ] && return 0
CP_COMMANDS_SH_LOADED=1

cp_usage() {
  cat <<EOF
claude-profiler v$CP_VERSION
Gerenciador de múltiplos perfis independentes do Claude Desktop (macOS e Windows/WSL).

Uso:
  claude-profiler list
  claude-profiler add <nome> [--icon arquivo.png] [--force] [--wrapper]
  claude-profiler remove <nome> [--keep-config] [--yes]
  claude-profiler rename <antigo> <novo>
  claude-profiler open <nome> [-- args...]
  claude-profiler stop <nome>
  claude-profiler icon <nome> <arquivo>
  claude-profiler redirect <nome>         (Windows: login SSO no perfil)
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

Exemplos:
  claude-profiler add Trabalho
  claude-profiler add "Cliente A" --icon ./icones/clientea.png
  claude-profiler open Trabalho
  claude-profiler rename Trabalho "Trabalho Novo"
  claude-profiler export trabalho ~/Desktop/trabalho.claude-profiler.zip

Cada perfil gera um app independente em $CP_APPLICATIONS_DIR e um alias
de shell em $CP_ALIASES_FILE (ex: claude-trabalho).
EOF
}

cp_main() {
  local cmd="${1:-help}"
  [ $# -gt 0 ] && shift

  case "$cmd" in
    list)
      profile_list
      ;;
    add)
      profile_add "$@"
      ;;
    remove|rm)
      profile_remove "$@"
      ;;
    rename|mv)
      profile_rename "$@"
      ;;
    open)
      profile_open "$@"
      ;;
    stop)
      profile_stop "$@"
      ;;
    icon)
      profile_icon "$@"
      ;;
    redirect)
      profile_redirect "$@"
      ;;
    aliases)
      alias_list
      ;;
    sync)
      sync_run
      ;;
    doctor)
      doctor_run
      ;;
    repair)
      repair_run "$@"
      ;;
    export)
      export_run "$@"
      ;;
    import)
      import_run "$@"
      ;;
    status)
      status_run
      status_summary
      ;;
    update)
      update_run "$@"
      ;;
    deps)
      deps_run
      ;;
    version|--version|-v)
      printf 'claude-profiler v%s\n' "$CP_VERSION"
      ;;
    help|--help|-h|"")
      cp_usage
      ;;
    *)
      cp_log_error "Comando desconhecido: $cmd"
      cp_usage
      exit 1
      ;;
  esac
}

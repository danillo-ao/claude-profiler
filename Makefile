# Makefile — claude-profiler
#
# Alvos:
#   make install    - instala o claude-profiler para o usuário atual
#   make uninstall  - remove a instalação
#   make doctor     - roda o diagnóstico (requer instalação prévia)
#   make lint       - roda shellcheck em todos os scripts
#   make format     - roda shfmt (se disponível) em todos os scripts

SHELL := /bin/bash
SCRIPTS := claude-profiler install.sh uninstall.sh \
           $(wildcard lib/*.sh) $(wildcard templates/*.sh)

.PHONY: install uninstall doctor lint format

install:
	@bash install.sh

uninstall:
	@bash uninstall.sh

doctor:
	@if command -v claude-profiler >/dev/null 2>&1; then \
		claude-profiler doctor; \
	else \
		./claude-profiler doctor; \
	fi

lint:
	@if command -v shellcheck >/dev/null 2>&1; then \
		shellcheck -s bash $(SCRIPTS); \
	else \
		echo "shellcheck não encontrado. Instale com: brew install shellcheck"; \
		exit 1; \
	fi

format:
	@if command -v shfmt >/dev/null 2>&1; then \
		shfmt -i 2 -ci -w $(SCRIPTS); \
	else \
		echo "shfmt não encontrado. Instale com: brew install shfmt"; \
		exit 1; \
	fi

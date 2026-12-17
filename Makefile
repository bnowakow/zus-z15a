.PHONY: help codex-commit claude-commit generate install codex-claude-skills

.DEFAULT_GOAL := help

help:
	@echo "ZUS Z-15 helper targets"
	@echo ""
	@echo "  codex-commit   Commit staged changes with Codex, and optionally push"
	@echo "  claude-commit  Commit staged changes with Claude, and optionally push"
	@echo "  generate       Fill Z-15 PDFs for certificates not yet filled (CHILD=key, ARGS=--refill)"
	@echo "  install codex-claude-skills  Link the skill into Codex and Claude Code"

codex-commit:
	utilities/codex-commit.sh

# Same flow as codex-commit, with Claude Code writing the message and resolving pull conflicts.
claude-commit:
	utilities/claude-commit.sh

DATA ?= private-data.json
# The only child in DATA. With more children, pass CHILD=key.
CHILD ?= $(shell python3 -I -c 'import json,sys; c=json.load(open(sys.argv[1]))["children"]; print(*c if len(c)==1 else [])' "$(DATA)")

# Runs the fill-zus-z15 skill script on the periods already in DATA.
generate:
	@test -n "$(CHILD)" || { echo "Choose a child: make generate CHILD=key" >&2; exit 1; }
	swift skills/fill-zus-z15/scripts/fill.swift --data "$(DATA)" --child "$(CHILD)" $(ARGS)

install: codex-claude-skills

# Symlinks, so later edits in this repository apply at once.
codex-claude-skills:
	@source="$(CURDIR)/skills/fill-zus-z15"; \
	for dir in "$(HOME)/.claude/skills" "$(HOME)/.codex/skills"; do \
		link="$$dir/fill-zus-z15"; \
		if [ -L "$$link" ] && [ "$$(readlink "$$link")" = "$$source" ]; then \
			echo "Already installed: $$link"; \
		elif [ -e "$$link" ] || [ -L "$$link" ]; then \
			echo "Not replacing existing $$link" >&2; exit 1; \
		else \
			mkdir -p "$$dir" && ln -s "$$source" "$$link" && echo "Installed: $$link" || exit 1; \
		fi; \
	done

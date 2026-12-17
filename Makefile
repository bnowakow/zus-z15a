.PHONY: help codex-commit claude-commit

.DEFAULT_GOAL := help

help:
	@echo "ZUS Z-15 helper targets"
	@echo ""
	@echo "  codex-commit   Commit staged changes with Codex, and optionally push"
	@echo "  claude-commit  Commit staged changes with Claude, and optionally push"

codex-commit:
	utilities/codex-commit.sh

# Same flow as codex-commit, with Claude Code writing the message and resolving pull conflicts.
claude-commit:
	utilities/claude-commit.sh

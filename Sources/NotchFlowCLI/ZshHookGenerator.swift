import Foundation
import NotchFlowCore

enum ZshHookGenerator {
    private static func readThreshold(_ name: String, into variable: String) -> String {
        """
        value=$(/usr/bin/plutil -extract \(name)DurationThresholdSeconds raw -o - "$file" 2>/dev/null) && [[ "$value" == <-> ]] && \(variable)="$value"
        """
    }

    static func script(
        thresholdSeconds: Int = 3,
        agentThresholdSeconds: Int = 1,
        followTerminalThreshold: Bool = true,
        followAgentThreshold: Bool = true,
        enabledTerminals: Set<TerminalAppKind> = Set(TerminalAppKind.allCases),
        ignoredCommands: [String] = NotchFlowSettings.defaultIgnoredCommands
    ) -> String {
        let termProgramPatterns = enabledTerminals
            .flatMap(\.termProgramValues)
            .sorted()
            .joined(separator: "|")
        let termGuard: String
        if termProgramPatterns.isEmpty {
            termGuard = "return 0"
        } else {
            var fallbacks: [String] = []
            if enabledTerminals.contains(.iterm2) { fallbacks.append(#"[[ -n "${ITERM_SESSION_ID:-}" ]]"#) }
            if enabledTerminals.contains(.kitty) { fallbacks.append(#"[[ -n "${KITTY_WINDOW_ID:-}" ]]"#) }
            let known = TerminalAppKind.allCases.flatMap(\.termProgramValues).joined(separator: "|")
            termGuard = """
            case "${TERM_PROGRAM:-}" in
              \(termProgramPatterns)) ;;
              \(known)) return 0 ;;
              *) \((fallbacks + ["return 0"]).joined(separator: " || ")) ;;
            esac
            """
        }

        var ignorePatterns = ["notchflow*"]
        for raw in ignoredCommands {
            let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            let escaped = cleaned
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            ignorePatterns.append("\"\(escaped)\"|\"\(escaped) \"*")
        }
        let ignoreCasePattern = ignorePatterns.joined(separator: "|")

        return """
        # NotchFlow Multi-Terminal (Zsh) integration — raw terminal command sync
        # Scope early returns to this hook so a disabled terminal still finishes loading .zshrc.
        () {
          autoload -Uz add-zsh-hook
          add-zsh-hook -d preexec __nf_preexec 2>/dev/null || true
          add-zsh-hook -d precmd __nf_precmd 2>/dev/null || true
          \(termGuard)

          typeset -g __nf_cmd=""
          typeset -g __nf_id=""
          typeset -g __nf_brand=""
          typeset -g __nf_start=0
          typeset -g __nf_timer_pid=""
          typeset -g __nf_threshold=\(max(0, thresholdSeconds))
          typeset -g __nf_agent_threshold=\(max(0, agentThresholdSeconds))

          # Settings are saved atomically. Check only metadata on preexec, and parse on change.
          typeset -g __nf_config_stamp=""
          zmodload -F zsh/stat b:zstat 2>/dev/null
          __nf_refresh_thresholds() {
            local file="$HOME/Library/Application Support/NotchFlow/settings.json"
            local -A info
            [[ -f "$file" ]] && zstat -H info "$file" 2>/dev/null || return 0
            local stamp="${info[inode]}:${info[mtime]}:${info[size]}"
            [[ "$stamp" != "$__nf_config_stamp" ]] || return 0
            __nf_config_stamp="$stamp"
            local value
            \(followTerminalThreshold ? Self.readThreshold("terminal", into: "__nf_threshold") : "")
            \(followAgentThreshold ? Self.readThreshold("agent", into: "__nf_agent_threshold") : "")
            return 0
          }

          __nf_detect_brand() {
            local cmd="$1"
            local word=""
            for w in ${=cmd}; do
              [[ "$w" == *=* && "$w" != -* ]] && continue
              word="${w:t:l}"
              break
            done
            case "$word" in
              claude|claude-code)      echo "claude:native" ;;
              grok|grok-build)         echo "grok:native" ;;
              pi|pi-agent)
                if [[ -f "$HOME/.pi/agent/extensions/notchflow.ts" ]]; then
                  echo "pi:native"
                else
                  echo "pi:shell"
                fi
                ;;
              codex|codex-cli)
                if [[ -f "$HOME/.codex/hooks.json" ]] && grep -q "hook-bridge codex" "$HOME/.codex/hooks.json" 2>/dev/null; then
                  echo "codex:native"
                else
                  echo "codex:shell"
                fi
                ;;
              antigravity|agy)
                if [[ -f "$HOME/.gemini/config/hooks.json" ]] && grep -q "hook-bridge antigravity" "$HOME/.gemini/config/hooks.json" 2>/dev/null; then
                  echo "antigravity:native"
                else
                  echo "antigravity:shell"
                fi
                ;;
              dsh|deepseek-harness)   echo "deepseek:native" ;;
              deepseek|deepseek-cli)   echo "deepseek:shell" ;;
              node|npm|pnpm|yarn|npx|tsx|ts-node|bun|vite|next|nuxt|vitest|jest)
                                       echo "node:shell" ;;
              go|gofmt|golangci-lint|dlv)
                                       echo "go:shell" ;;
              cargo|rustc|rustup|rustfmt)
                                       echo "rust:shell" ;;
              *)                       echo "terminal:shell" ;;
            esac
          }

          __nf_preexec() {
            local cmd="$1"
            case "$cmd" in
              \(ignoreCasePattern))
                __nf_cmd=""
                return
                ;;
            esac

            local detected="$(__nf_detect_brand "$cmd")"
            local brand="${detected%%:*}"
            local adapter="${detected##*:}"

            # Grok Build and Claude Code report live tool events via native hooks
            if [[ "$adapter" == "native" ]]; then
              __nf_cmd=""
              return
            fi

            __nf_refresh_thresholds
            __nf_cmd="$cmd"
            __nf_brand="$brand"
            # Reuse one stable workflow ID aligned with TTY discovery (term-tty-ttysXXX) so commands run in an
            # already-discovered terminal tab merge seamlessly into the same tab.
            local tty_short="${TTY:t}"
            if [[ -n "$tty_short" ]]; then
              __nf_id="term-tty-${tty_short}"
            else
              local pane_key="${ITERM_SESSION_ID:-shell-$$}"
              pane_key="${pane_key//[^a-zA-Z0-9_-]/_}"
              __nf_id="term-${pane_key}"
            fi
            __nf_start=$EPOCHSECONDS

            local dir=""
            if [[ "$PWD" != "$HOME" ]]; then
              dir="${PWD:t}"
            fi
            local short_cmd="${cmd[1,32]}"
            local delay="$__nf_threshold"
            if [[ "$brand" == "codex" || "$brand" == "pi" || "$brand" == "antigravity" || "$brand" == "deepseek" ]]; then
              delay="$__nf_agent_threshold"
            fi

            (
              sleep "$delay"
              if [[ -n "$dir" ]]; then
                command notchflow start \\
                  --id "$__nf_id" \\
                  --title "$short_cmd" \\
                  --subtitle "$dir" \\
                  --brand "$brand" \\
                  --mode activity \\
                  --action "$short_cmd" \\
                  --detail "$cmd" >/dev/null 2>&1
              else
                command notchflow start \\
                  --id "$__nf_id" \\
                  --title "$short_cmd" \\
                  --brand "$brand" \\
                  --mode activity \\
                  --action "$short_cmd" \\
                  --detail "$cmd" >/dev/null 2>&1
              fi
            ) &!
            __nf_timer_pid=$!
          }

          __nf_precmd() {
            local exit_code=$?
            if [[ -n "$__nf_timer_pid" ]]; then
              kill "$__nf_timer_pid" 2>/dev/null
              __nf_timer_pid=""
            fi
            if [[ -n "$__nf_cmd" ]]; then
              local elapsed=$(( EPOCHSECONDS - __nf_start ))
              local min_wait="$__nf_threshold"
              if [[ "$__nf_brand" == "codex" || "$__nf_brand" == "pi" || "$__nf_brand" == "antigravity" || "$__nf_brand" == "deepseek" ]]; then
                min_wait="$__nf_agent_threshold"
              fi
              if (( elapsed >= min_wait )); then
                if (( exit_code == 0 )); then
                  (command notchflow finish --id "$__nf_id" >/dev/null 2>&1 &)
                else
                  (command notchflow fail --id "$__nf_id" --message "exit ${exit_code}" >/dev/null 2>&1 &)
                fi
              fi
              __nf_cmd=""
              __nf_brand=""
            fi
          }

          zmodload zsh/datetime 2>/dev/null
          add-zsh-hook preexec __nf_preexec
          add-zsh-hook precmd __nf_precmd
        }
        """
    }
}

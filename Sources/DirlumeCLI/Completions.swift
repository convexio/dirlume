// Copyright (c) 2026 Convexio GmbH
// SPDX-License-Identifier: MIT

/// Generates shell completion scripts for `dirlume`.
enum ShellCompletions {
    static func script(for shell: String) throws -> String {
        switch shell {
        case "bash":
            return bash
        case "zsh":
            return zsh
        case "fish":
            return fish
        default:
            throw UsageError(errorDescription: "Unsupported shell '\(shell)'; expected bash, zsh, or fish")
        }
    }

    private static let bash = #"""
        # Bash completions for dirlume
        _dirlume_completions() {
            local cur prev cmd
            COMPREPLY=()
            cur="${COMP_WORDS[COMP_CWORD]}"
            prev="${COMP_WORDS[COMP_CWORD-1]}"

            local commands="scan list issues inspect rules classify brew-cleanup-preview duplicates report benchmark tm-status version completions help"

            if [[ "${COMP_CWORD}" -eq 1 ]]; then
                COMPREPLY=( $(compgen -W "${commands} --help" -- "${cur}") )
                return 0
            fi

            cmd="${COMP_WORDS[1]}"

            case "${prev}" in
                --database|--output|--brew)
                    COMPREPLY=( $(compgen -f -- "${cur}") )
                    return 0
                    ;;
                --cache)
                    COMPREPLY=( $(compgen -d -- "${cur}") )
                    return 0
                    ;;
                --generation|--parent|--limit|-t|--threads|--count|--bind-cache)
                    return 0
                    ;;
            esac

            case "${cmd}" in
                scan)
                    if [[ "${cur}" == -* ]]; then
                        COMPREPLY=( $(compgen -W "--database -x --one-file-system -t --threads --progress" -- "${cur}") )
                    else
                        COMPREPLY=( $(compgen -d -- "${cur}") )
                    fi
                    ;;
                list)
                    COMPREPLY=( $(compgen -W "--database --generation --parent --largest --limit" -- "${cur}") )
                    ;;
                issues)
                    COMPREPLY=( $(compgen -W "--database --generation --limit" -- "${cur}") )
                    ;;
                inspect)
                    if [[ "${cur}" == -* ]]; then
                        COMPREPLY=( $(compgen -W "--no-discovery --bind-cache" -- "${cur}") )
                    else
                        COMPREPLY=( $(compgen -f -- "${cur}") )
                    fi
                    ;;
                classify)
                    COMPREPLY=( $(compgen -W "--database --generation --no-discovery --bind-cache --jsonl --profile" -- "${cur}") )
                    ;;
                brew-cleanup-preview)
                    COMPREPLY=( $(compgen -W "--brew --cache" -- "${cur}") )
                    ;;
                duplicates)
                    COMPREPLY=( $(compgen -W "--database --generation" -- "${cur}") )
                    ;;
                report)
                    COMPREPLY=( $(compgen -W "--database --output --generation --no-discovery --bind-cache --markdown --full-paths" -- "${cur}") )
                    ;;
                benchmark)
                    COMPREPLY=( $(compgen -W "--database --count" -- "${cur}") )
                    ;;
                completions)
                    if [[ "${COMP_CWORD}" -eq 2 ]]; then
                        COMPREPLY=( $(compgen -W "bash zsh fish" -- "${cur}") )
                    fi
                    ;;
                rules|tm-status|version|help|--help)
                    ;;
            esac
        }

        complete -F _dirlume_completions dirlume
        """#

    private static let zsh = #"""
        #compdef dirlume

        _dirlume() {
            local -a commands
            commands=(
                'scan:Scan one or more roots into a database'
                'list:List indexed entries from a scan generation'
                'issues:List locations marked during collection'
                'inspect:Inspect named live locations without an index'
                'rules:Print bundled classification rules'
                'classify:Classify indexed directories against fresh metadata'
                'brew-cleanup-preview:Preview Homebrew cleanup with --dry-run'
                'duplicates:Run exact-content duplicate analysis'
                'report:Export a generation report as JSON or Markdown'
                'benchmark:Run synthetic production-schema benchmark'
                'tm-status:Print Time Machine destination and backup status'
                'version:Print component versions'
                'completions:Generate shell completion scripts'
                'help:Show command-line usage'
            )

            if (( CURRENT == 2 )); then
                _describe -t commands 'dirlume command' commands
                return
            fi

            local cmd="$words[2]"
            shift words
            (( CURRENT-- ))

            case "$cmd" in
                scan)
                    _arguments \
                        '--database[Index database path]:path:_files' \
                        '(-x --one-file-system)'{-x,--one-file-system}'[Stay on each root filesystem (default no-op)]' \
                        '(-t --threads)'{-t,--threads}'[Worker limit (0..32)]:count:' \
                        '--progress[Show scan progress on stderr]' \
                        '*:root directory:_files -/'
                    ;;
                list)
                    _arguments \
                        '--database[Index database path]:path:_files' \
                        '--generation[Scan generation ID]:generation:' \
                        '--parent[Parent directory ID]:parent id:' \
                        '--largest[List largest files]' \
                        '--limit[Maximum entries (1..500)]:limit:'
                    ;;
                issues)
                    _arguments \
                        '--database[Index database path]:path:_files' \
                        '--generation[Scan generation ID]:generation:' \
                        '--limit[Maximum issues (1..1000)]:limit:'
                    ;;
                inspect)
                    _arguments \
                        '--no-discovery[Disable conventional cache discovery]' \
                        '*--bind-cache[Bind global cache rule to absolute path]:rule=path:' \
                        '*:path:_files'
                    ;;
                classify)
                    _arguments \
                        '--database[Index database path]:path:_files' \
                        '--generation[Scan generation ID]:generation:' \
                        '--no-discovery[Disable conventional cache discovery]' \
                        '*--bind-cache[Bind global cache rule to absolute path]:rule=path:' \
                        '--jsonl[Stream recognized locations as JSON lines]' \
                        '--profile[Write stage timings as JSON to stderr]'
                    ;;
                brew-cleanup-preview)
                    _arguments \
                        '--brew[Absolute path to Homebrew executable]:brew executable:_files' \
                        '--cache[Absolute path to Homebrew cache root]:cache directory:_files -/'
                    ;;
                duplicates)
                    _arguments \
                        '--database[Index database path]:path:_files' \
                        '--generation[Scan generation ID]:generation:'
                    ;;
                report)
                    _arguments \
                        '--database[Index database path]:path:_files' \
                        '--output[Output report path]:output path:_files' \
                        '--generation[Scan generation ID]:generation:' \
                        '--no-discovery[Disable conventional cache discovery]' \
                        '*--bind-cache[Bind global cache rule to absolute path]:rule=path:' \
                        '--markdown[Write report as Markdown]' \
                        '--full-paths[Include unredacted full paths]'
                    ;;
                benchmark)
                    _arguments \
                        '--database[New benchmark database path]:path:_files' \
                        '--count[Synthetic entry count (1..5000000)]:count:'
                    ;;
                completions)
                    _arguments '1:shell:(bash zsh fish)'
                    ;;
                rules|tm-status|version|help)
                    ;;
            esac
        }

        if [ "$funcstack[1]" = "_dirlume" ]; then
            _dirlume "$@"
        else
            compdef _dirlume dirlume
        fi
        """#

    private static let fish = #"""
        # Fish shell completions for dirlume
        complete -c dirlume -f

        # Top-level subcommands
        complete -c dirlume -n "__fish_use_subcommand" -a scan -d "Scan one or more roots into a database"
        complete -c dirlume -n "__fish_use_subcommand" -a list -d "List indexed entries from a scan generation"
        complete -c dirlume -n "__fish_use_subcommand" -a issues -d "List locations marked during collection"
        complete -c dirlume -n "__fish_use_subcommand" -a inspect -d "Inspect named live locations without an index"
        complete -c dirlume -n "__fish_use_subcommand" -a rules -d "Print bundled classification rules"
        complete -c dirlume -n "__fish_use_subcommand" -a classify -d "Classify indexed directories against fresh metadata"
        complete -c dirlume -n "__fish_use_subcommand" -a brew-cleanup-preview -d "Preview Homebrew cleanup with --dry-run"
        complete -c dirlume -n "__fish_use_subcommand" -a duplicates -d "Run exact-content duplicate analysis"
        complete -c dirlume -n "__fish_use_subcommand" -a report -d "Export a generation report as JSON or Markdown"
        complete -c dirlume -n "__fish_use_subcommand" -a benchmark -d "Run synthetic production-schema benchmark"
        complete -c dirlume -n "__fish_use_subcommand" -a tm-status -d "Print Time Machine destination and backup status"
        complete -c dirlume -n "__fish_use_subcommand" -a version -d "Print component versions"
        complete -c dirlume -n "__fish_use_subcommand" -a completions -d "Generate shell completion scripts"
        complete -c dirlume -n "__fish_use_subcommand" -a help -d "Show command-line usage"
        complete -c dirlume -n "__fish_use_subcommand" -l help -d "Show command-line usage"

        # scan
        complete -c dirlume -n "__fish_seen_subcommand_from scan" -l database -r -F -d "Index database path"
        complete -c dirlume -n "__fish_seen_subcommand_from scan" -s x -l one-file-system -d "Stay on each root filesystem (default no-op)"
        complete -c dirlume -n "__fish_seen_subcommand_from scan" -s t -l threads -r -d "Worker limit (0..32)"
        complete -c dirlume -n "__fish_seen_subcommand_from scan" -l progress -d "Show scan progress on stderr"
        complete -c dirlume -n "__fish_seen_subcommand_from scan" -a "(__fish_complete_directories)"

        # list
        complete -c dirlume -n "__fish_seen_subcommand_from list" -l database -r -F -d "Index database path"
        complete -c dirlume -n "__fish_seen_subcommand_from list" -l generation -r -d "Scan generation ID"
        complete -c dirlume -n "__fish_seen_subcommand_from list" -l parent -r -d "Parent directory ID"
        complete -c dirlume -n "__fish_seen_subcommand_from list" -l largest -d "List largest files"
        complete -c dirlume -n "__fish_seen_subcommand_from list" -l limit -r -d "Maximum entries (1..500)"

        # issues
        complete -c dirlume -n "__fish_seen_subcommand_from issues" -l database -r -F -d "Index database path"
        complete -c dirlume -n "__fish_seen_subcommand_from issues" -l generation -r -d "Scan generation ID"
        complete -c dirlume -n "__fish_seen_subcommand_from issues" -l limit -r -d "Maximum issues (1..1000)"

        # inspect
        complete -c dirlume -n "__fish_seen_subcommand_from inspect" -l no-discovery -d "Disable conventional cache discovery"
        complete -c dirlume -n "__fish_seen_subcommand_from inspect" -l bind-cache -r -d "Bind global cache rule (RULE=/absolute/path)"
        complete -c dirlume -n "__fish_seen_subcommand_from inspect" -F

        # classify
        complete -c dirlume -n "__fish_seen_subcommand_from classify" -l database -r -F -d "Index database path"
        complete -c dirlume -n "__fish_seen_subcommand_from classify" -l generation -r -d "Scan generation ID"
        complete -c dirlume -n "__fish_seen_subcommand_from classify" -l no-discovery -d "Disable conventional cache discovery"
        complete -c dirlume -n "__fish_seen_subcommand_from classify" -l bind-cache -r -d "Bind global cache rule (RULE=/absolute/path)"
        complete -c dirlume -n "__fish_seen_subcommand_from classify" -l jsonl -d "Stream recognized locations as JSON lines"
        complete -c dirlume -n "__fish_seen_subcommand_from classify" -l profile -d "Write stage timings as JSON to stderr"

        # brew-cleanup-preview
        complete -c dirlume -n "__fish_seen_subcommand_from brew-cleanup-preview" -l brew -r -F -d "Absolute path to Homebrew executable"
        complete -c dirlume -n "__fish_seen_subcommand_from brew-cleanup-preview" -l cache -r -a "(__fish_complete_directories)" -d "Absolute path to Homebrew cache root"

        # duplicates
        complete -c dirlume -n "__fish_seen_subcommand_from duplicates" -l database -r -F -d "Index database path"
        complete -c dirlume -n "__fish_seen_subcommand_from duplicates" -l generation -r -d "Scan generation ID"

        # report
        complete -c dirlume -n "__fish_seen_subcommand_from report" -l database -r -F -d "Index database path"
        complete -c dirlume -n "__fish_seen_subcommand_from report" -l output -r -F -d "Output report path"
        complete -c dirlume -n "__fish_seen_subcommand_from report" -l generation -r -d "Scan generation ID"
        complete -c dirlume -n "__fish_seen_subcommand_from report" -l no-discovery -d "Disable conventional cache discovery"
        complete -c dirlume -n "__fish_seen_subcommand_from report" -l bind-cache -r -d "Bind global cache rule (RULE=/absolute/path)"
        complete -c dirlume -n "__fish_seen_subcommand_from report" -l markdown -d "Write report as Markdown"
        complete -c dirlume -n "__fish_seen_subcommand_from report" -l full-paths -d "Include unredacted full paths"

        # benchmark
        complete -c dirlume -n "__fish_seen_subcommand_from benchmark" -l database -r -F -d "New benchmark database path"
        complete -c dirlume -n "__fish_seen_subcommand_from benchmark" -l count -r -d "Synthetic entry count (1..5000000)"

        # completions
        complete -c dirlume -n "__fish_seen_subcommand_from completions; and not __fish_seen_subcommand_from bash zsh fish" -a "bash zsh fish" -d "Target shell"
        """#
}

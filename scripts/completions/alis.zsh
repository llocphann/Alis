#compdef alis
# Zsh completion for alis CLI
# Install: eval "$(alis completions zsh)"
# Or: alis completions zsh > ~/.zsh/completions/_alis

# Source IPC registry for target data
_alis_load_registry() {
    local script_dir alis_bin
    alis_bin="$(command -v alis 2>/dev/null || echo /usr/bin/alis)"
    # Follow symlinks to find the real scripts/ directory
    if [[ -L "$alis_bin" ]]; then
        script_dir="$(cd -- "$(dirname -- "$(readlink -f "$alis_bin")")" 2>/dev/null && pwd)"
    else
        script_dir="$(cd -- "$(dirname -- "$alis_bin")" 2>/dev/null && pwd)"
    fi
    local candidate
    for candidate in \
        "${script_dir}/lib/ipc-registry.sh" \
        "/usr/share/quickshell/alis/scripts/lib/ipc-registry.sh" \
        "/usr/local/share/quickshell/alis/scripts/lib/ipc-registry.sh"; do
        if [[ -f "$candidate" ]]; then
            source "$candidate"
            return 0
        fi
    done
    return 1
}

_alis() {
    local -a cli_commands=(
        'install:Install Alis'
        'start:Start the shell'
        'stop:Stop the shell'
        'run:Run the shell'
        'restart:Restart the shell'
        'kill:Kill the shell process'
        'logs:View formatted runtime logs'
        'terminal:Open terminal'
        'browser:Open browser'
        'files:Open file manager'
        'editor:Open editor'
        'nexus:Open or control Alis Nexus'
        'planner:Open or control Alis Planner'
        'spaced-repetition:Open or control Alis Spaced Repetition'
        'exercises-tracker:Open or control Alis Exercises Tracker'
        'local-music:Open or control Alis Local Music'
        'close-window:Close focused window'
        'colorpicker:Pick screen color'
        'compress:Compress video for upload'
        'touchpad:Toggle/inspect touchpad'
        'ipc:Low-level IPC call'
        'dev:Development UI navigation & audit'
        'debug:Debug & performance profiler'
        'perf:Performance profiler'
        'settings:Open settings'
        'open:Open settings'
        'settings-window:Open settings window'
        'welcome:Open welcome wizard'
        'repair:Repair shell state'
        'path:Show config path'
        'test:Run silent Alis test suites'
        'test-local:Run local distribution tests'
        'setup:Run setup directly'
        'service:Manage systemd service'
        'doctor:Health checks'
        'migrate:Run migrations'
        'status:Shell status'
        'update:Update shell'
        'rollback:Rollback update'
        'my-changes:Show local changes'
        'uninstall:Uninstall shell'
        'config:View/edit config'
        'info:System info'
        'backup:Create backup'
        'extras:Optional extras'
        'version:Show version'
        'theme:Theme management'
        'help:Show help'
        'completions:Generate shell completions'
    )

    local -a ipc_targets=()
    local -a ipc_aliases=()

    if _alis_load_registry 2>/dev/null; then
        local t
        for t in "${IPC_ALL_TARGETS[@]}"; do
            local desc="${IPC_TARGET_DESC[$t]:-}"
            desc="${desc%%.*}"
            ipc_targets+=("${t}:${desc:-IPC target}")
        done
        local alias_name
        for alias_name in "${!IPC_KEBAB_ALIASES[@]}"; do
            local real="${IPC_KEBAB_ALIASES[$alias_name]}"
            local desc="${IPC_TARGET_DESC[$real]:-}"
            desc="${desc%%.*}"
            ipc_aliases+=("${alias_name}:${desc:-alias for ${real}}")
        done
    fi

    case "$CURRENT" in
        2)
            _describe 'command' cli_commands
            if [[ ${#ipc_targets[@]} -gt 0 ]]; then
                _describe 'IPC target' ipc_targets
                _describe 'IPC alias' ipc_aliases
            fi
            ;;
        3)
            local subcmd="${words[2]}"
            case "$subcmd" in
                service)
                    local -a service_cmds=(
                        'install:Install systemd service'
                        'uninstall:Remove systemd service'
                        'enable:Enable service'
                        'disable:Disable service'
                        'start:Start service'
                        'stop:Stop service'
                        'restart:Restart service'
                        'status:Service status'
                        'logs:Service logs'
                    )
                    _describe 'service command' service_cmds
                    ;;
                test)
                    local -a test_cmds=(
                        'quick:Fast silent syntax, docs & dist checks'
                        'local:Local distribution suite'
                        'validate:Full maintainer validation suite'
                        'rust:Native Rust cargo tests'
                        'qml:Full QML syntax & module check'
                        'docs:Documentation & governance checks'
                        'integration:Alis-Intergration silent suite'
                        'companion:Alis-Companion silent validator'
                        'list:List suites and test counts'
                    )
                    _describe 'test suite' test_cmds
                    ;;
                logs)
                    local -a log_flags=(
                        '-n:Number of entries'
                        '--lines:Number of entries'
                        '-f:Follow live logs'
                        '--follow:Follow live logs'
                        '-e:Warnings and errors only'
                        '--errors:Warnings and errors only'
                        '-l:Minimum severity level'
                        '--level:Minimum severity level'
                        '-m:Filter by component tag'
                        '--component:Filter by component tag'
                        '--category:Filter by category'
                        '-g:Regex search'
                        '--grep:Regex search'
                        '-s:Journal --since filter'
                        '--since:Journal --since filter'
                        '--since-restart:Filter logs since current service start'
                        '--source:Log source (auto,service,qs,tray,update,niri,all)'
                        '--full:Include all Qt categories and debug logs'
                        '--diagnose:Group actionable errors and warnings'
                        '--check:Group actionable errors and warnings'
                        '--fail-on-error:Exit non-zero on actionable errors'
                        '--hide-noise:Hide known upstream benign bridge warnings'
                        '--summary:Severity and component breakdown'
                        '--json:Output JSON array'
                        '--ndjson:Output newline-delimited JSON'
                        '--raw:Raw unformatted log lines'
                        '--no-collapse:Disable duplicate collapsing'
                        '--color:Force ANSI styling'
                        '--no-color:Disable ANSI styling'
                    )
                    _describe 'logs option' log_flags
                    ;;
                status)
                    local -a status_flags=('--short:Compact summary' '--json:Machine-readable JSON' '-h:Show help')
                    _describe 'status option' status_flags
                    ;;
                doctor)
                    local -a doctor_flags=('--perf:GPU/DRM telemetry snapshot' '--json:Machine-readable JSON' '--fix-abi:Rebuild Quickshell ABI' '-y:Assume yes')
                    _describe 'doctor option' doctor_flags
                    ;;
                dev)
                    local -a dev_cmds=(
                        'audit:Audit changed QML destinations'
                        'list:List dev destinations'
                        'open:Open dev destination'
                        'close:Close dev surface'
                        'current:Show current dev destination'
                    )
                    _describe 'dev command' dev_cmds
                    ;;
                touchpad)
                    local -a tp_cmds=('toggle' 'on' 'off' 'status')
                    _describe 'touchpad action' tp_cmds
                    ;;
                theme)
                    local -a theme_cmds=(
                        'list-targets:List theme targets'
                        'inspect:Inspect theme target'
                        'doctor:Check theme health'
                        'scaffold:Create theme template'
                        'apply:Apply theme'
                    )
                    _describe 'theme command' theme_cmds
                    ;;
                completions)
                    local -a shells=('bash' 'zsh' 'fish')
                    _describe 'shell' shells
                    ;;
                ipc)
                    if [[ ${#ipc_targets[@]} -gt 0 ]]; then
                        _describe 'IPC target' ipc_targets
                        _describe 'IPC alias' ipc_aliases
                    fi
                    ;;
                *)
                    # Check if it's an IPC target
                    local normalized="$subcmd"
                    if [[ -n "${IPC_KEBAB_ALIASES[$subcmd]+_}" ]]; then
                        normalized="${IPC_KEBAB_ALIASES[$subcmd]}"
                    fi
                    if [[ -n "${IPC_TARGET_FUNCTIONS[$normalized]+_}" ]]; then
                        local -a funcs=()
                        local fn
                        for fn in ${IPC_TARGET_FUNCTIONS[$normalized]}; do
                            local fn_desc="${IPC_FUNCTION_DESC[${normalized}:${fn}]:-}"
                            funcs+=("${fn}:${fn_desc:-}")
                        done
                        _describe 'function' funcs
                    fi
                    ;;
                *)
            if [[ "${words[2]}" == "logs" ]]; then
                local -a log_flags=(
                    '-n:Number of entries' '--lines:Number of entries'
                    '-f:Follow live logs' '--follow:Follow live logs'
                    '-e:Warnings and errors only' '--errors:Warnings and errors only'
                    '-l:Minimum severity level' '--level:Minimum severity level'
                    '-m:Filter by component tag' '--component:Filter by component tag'
                    '--category:Filter by category'
                    '-g:Regex search' '--grep:Regex search'
                    '-s:Journal --since filter' '--since:Journal --since filter'
                    '--since-restart:Since current restart'
                    '--source:Log source' '--full:Full categories'
                    '--diagnose:Diagnose actionable issues' '--check:Diagnose actionable issues'
                    '--fail-on-error:Fail on actionable errors' '--hide-noise:Hide known noise'
                    '--summary:Severity summary'
                    '--json:JSON output' '--ndjson:NDJSON output' '--raw:Raw lines'
                    '--no-collapse:Disable collapsing' '--color:Force colors' '--no-color:No colors'
                )
                _describe 'logs option' log_flags
            fi
            ;;
    esac
            ;;
        4)
            if [[ "${words[2]}" == "ipc" ]]; then
                local target="${words[3]}"
                if [[ -n "${IPC_KEBAB_ALIASES[$target]+_}" ]]; then
                    target="${IPC_KEBAB_ALIASES[$target]}"
                fi
                if [[ -n "${IPC_TARGET_FUNCTIONS[$target]+_}" ]]; then
                    local -a funcs=()
                    local fn
                    for fn in ${IPC_TARGET_FUNCTIONS[$target]}; do
                        local fn_desc="${IPC_FUNCTION_DESC[${target}:${fn}]:-}"
                        funcs+=("${fn}:${fn_desc:-}")
                    done
                    _describe 'function' funcs
                fi
            fi
            ;;
        *)
            if [[ "${words[2]}" == "logs" ]]; then
                local -a log_flags=(
                    '-n:Number of entries' '--lines:Number of entries'
                    '-f:Follow live logs' '--follow:Follow live logs'
                    '-e:Warnings and errors only' '--errors:Warnings and errors only'
                    '-l:Minimum severity level' '--level:Minimum severity level'
                    '-m:Filter by component tag' '--component:Filter by component tag'
                    '--category:Filter by category'
                    '-g:Regex search' '--grep:Regex search'
                    '-s:Journal --since filter' '--since:Journal --since filter'
                    '--since-restart:Since current restart'
                    '--source:Log source' '--full:Full categories'
                    '--diagnose:Diagnose actionable issues' '--check:Diagnose actionable issues'
                    '--fail-on-error:Fail on actionable errors' '--hide-noise:Hide known noise'
                    '--summary:Severity summary'
                    '--json:JSON output' '--ndjson:NDJSON output' '--raw:Raw lines'
                    '--no-collapse:Disable collapsing' '--color:Force colors' '--no-color:No colors'
                )
                _describe 'logs option' log_flags
            fi
            ;;
    esac
}

_alis "$@"

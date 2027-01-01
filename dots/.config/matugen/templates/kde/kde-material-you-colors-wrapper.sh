#!/usr/bin/env bash

XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"

_color_file="$XDG_STATE_HOME/alis-framework/alis/generated/color.txt"
[[ -f "$_color_file" ]] || _color_file="$XDG_STATE_HOME/quickshell/user/generated/color.txt"
color=$(tr -d '\n' < "$_color_file")

current_mode=$(gsettings get org.gnome.desktop.interface color-scheme 2>/dev/null | tr -d "'")
if [[ "$current_mode" == "prefer-dark" ]]; then
    mode_flag="-d"
else
    mode_flag="-l"
fi

# Parse --scheme-variant flag
scheme_variant_str=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --scheme-variant)
            scheme_variant_str="$2"
            shift 2
            ;;
        *)
            shift
            ;;
    esac
done

# Map string variant to integer
case "$scheme_variant_str" in
    scheme-content) sv_num=0 ;;
    scheme-expressive|scheme-gradient) sv_num=1 ;;
    scheme-fidelity) sv_num=2 ;;
    scheme-monochrome) sv_num=3 ;;
    scheme-neutral) sv_num=4 ;;
    scheme-tonal-spot) sv_num=5 ;;
    scheme-vibrant) sv_num=6 ;;
    scheme-rainbow) sv_num=7 ;;
    scheme-fruit-salad) sv_num=8 ;;
    "") sv_num=5 ;;
    *)
        echo "Unknown scheme variant: $scheme_variant_str" >&2
        exit 1
        ;;
esac

_venv="${ALIS_VENV:-${ILLOGICAL_IMPULSE_VIRTUAL_ENV:-}}"
[[ -n "$_venv" ]] && _venv="${_venv/#\~/$HOME}"
_venv="${_venv//\$HOME/$HOME}"
if [[ -z "$_venv" || ! -f "$_venv/bin/activate" ]]; then
    if [[ -f "$XDG_STATE_HOME/alis-framework/alis/.venv/bin/activate" ]]; then
        _venv="$XDG_STATE_HOME/alis-framework/alis/.venv"
    elif [[ -f "$XDG_STATE_HOME/quickshell/.venv/bin/activate" ]]; then
        _venv="$XDG_STATE_HOME/quickshell/.venv"
    fi
fi
if [[ -n "$_venv" && -f "$_venv/bin/activate" ]]; then
    source "$_venv/bin/activate"
fi
# Kill any previous daemon instance to prevent process accumulation.
# kde-material-you-colors runs a persistent main loop by default;
# without --stop, each wallpaper switch leaves an orphan (~43MB RAM each).
kde-material-you-colors --stop 2>/dev/null
kde-material-you-colors "$mode_flag" --color "$color" -sv "$sv_num"
deactivate

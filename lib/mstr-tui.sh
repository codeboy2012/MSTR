#!/bin/bash
#
# mstr-tui.sh -- the MSTR terminal app.
#
# Full-screen, keyboard-driven view of every service MSTR can switch off: what
# it is, its bundle id, the process behind it, whether this Mac has it running,
# and what the current plan covers. Space toggles a service. Enter applies the
# selection (as root, through install.sh's normal warning and patch path) or, as
# a normal user, prints the one command that would.
#
# Usage: bash mstr-tui.sh [--scope=all|screentime|family|signout|everything|custom] [--out=FILE]
#   --scope  the plan to start from. Default: whatever this Mac has saved.
#   --out    where to write the chosen labels (one per line) when Enter is pressed
#            as root. install.sh passes a temp file and carries on with it.
#
# Keys: up/down or k/j move, space toggles, a all, n none, enter apply, q quit.
# Exit: 0 = selection written, 3 = selection printed (not root), 1 = quit.

set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIB="$HERE/disable-screentime.sh"

scope=""
out=""
for arg in "$@"; do
    case "$arg" in
        --scope=*) scope=${arg#--scope=} ;;
        --out=*)   out=${arg#--out=} ;;
        *)
            echo "mstr-tui: unknown option '$arg'" >&2
            exit 1
            ;;
    esac
done

if [[ ! -t 0 || ! -t 1 ]]; then
    echo "mstr-tui: needs a terminal (try 'bash install.sh --ui')" >&2
    exit 1
fi
if [[ ! -f "$LIB" ]]; then
    echo "mstr-tui: $LIB is missing" >&2
    exit 1
fi

# One row per patch file, with this Mac's state, all from the patch script.
KIND=(); LABEL=(); TITLE=(); BUNDLE=(); EXEC=(); SCOPES=(); SIMPLE=(); DETAIL=()
PRESENT=(); DISABLED=(); INPLAN=(); SEL=()
while IFS=$'\t' read -r k l t b e s sp dt p d i; do
    [[ -n "${l:-}" ]] || continue
    KIND+=("$k"); LABEL+=("$l"); TITLE+=("$t"); BUNDLE+=("$b"); EXEC+=("$e")
    SCOPES+=("$s"); SIMPLE+=("$sp"); DETAIL+=("$dt")
    PRESENT+=("$p"); DISABLED+=("$d"); INPLAN+=("$i"); SEL+=("$i")
done < <(bash "$LIB" --status ${scope:+--scope="$scope"} 2>/dev/null)

N=${#LABEL[@]}
if [[ "$N" -eq 0 ]]; then
    echo "mstr-tui: the patch script returned no services" >&2
    exit 1
fi

restore() {
    tput cnorm 2>/dev/null
    tput rmcup 2>/dev/null
}
trap 'restore' EXIT
trap 'restore; exit 1' INT TERM
tput smcup 2>/dev/null
tput civis 2>/dev/null

sel=0
top=0
msg=""

trunc() {   # text width
    if [[ ${#1} -gt $2 ]]; then printf '%s…' "${1:0:$(( $2 - 1 ))}"; else printf '%s' "$1"; fi
}

os_name() {
    printf 'macOS %s (%s)' "$(sw_vers -productVersion 2>/dev/null || echo '?')" "$(uname -m)"
}

sip_state() {
    if csrutil status 2>/dev/null | grep -q 'status: disabled'; then printf 'off'; else printf 'on'; fi
}

arv_state() {
    local s
    s=$(csrutil authenticated-root status 2>/dev/null || true)
    if [[ -z "$s" ]]; then printf 'n/a'
    elif printf '%s' "$s" | grep -q 'status: disabled'; then printf 'off'
    else printf 'on'; fi
}

fv_state() {
    if fdesetup status 2>/dev/null | grep -q 'FileVault is Off'; then printf 'off'; else printf 'on'; fi
}

count_on() {   # how many of the selection are currently switched off
    local i n=0
    for ((i = 0; i < N; i++)); do
        [[ "${SEL[$i]}" == "1" && "${DISABLED[$i]}" == "1" ]] && n=$((n + 1))
    done
    printf '%s' "$n"
}

count_sel() {
    local i n=0
    for ((i = 0; i < N; i++)); do [[ "${SEL[$i]}" == "1" ]] && n=$((n + 1)); done
    printf '%s' "$n"
}

draw() {
    local h w rows i row line title label state pad plan_n on_n
    h=${LINES:-$(tput lines 2>/dev/null || echo 24)}
    w=${COLUMNS:-$(tput cols 2>/dev/null || echo 80)}
    (( w < 62 )) && w=62
    rows=$((h - 11))
    (( rows < 5 )) && rows=5
    (( rows > N )) && rows=$N
    if (( sel < top )); then top=$sel; fi
    if (( sel >= top + rows )); then top=$((sel - rows + 1)); fi

    plan_n=$(count_sel)
    on_n=$(count_on)

    printf '\033[H\033[2J'
    printf '\033[1m MSTR\033[0m  ·  %s  ·  %s\n' "$(os_name)" "$(sysctl -n hw.model 2>/dev/null || echo unknown)"
    printf ' SIP %s  ·  Authenticated Root %s  ·  FileVault %s\n' "$(sip_state)" "$(arv_state)" "$(fv_state)"
    printf '\033[2m%s\033[0m\n' "$(printf '─%.0s' $(seq 1 "$w"))"
    printf ' Plan: \033[1m%s\033[0m of %s services  ·  %s already off  ·  scope: %s\n' \
        "$plan_n" "$N" "$on_n" "${scope:-saved}"
    printf '\n'

    for ((i = top; i < top + rows; i++)); do
        title=$(trunc "${TITLE[$i]}" 30)
        label=$(trunc "${LABEL[$i]}" 40)
        if [[ "${DISABLED[$i]}" == "1" ]]; then state='off'
        elif [[ "${PRESENT[$i]}" == "1" ]]; then state='on'
        else state='n/a'; fi
        if [[ "${SEL[$i]}" == "1" ]]; then line="[x] $title"; else line="[ ] $title"; fi
        pad=$((w - ${#line} - ${#label} - ${#state} - 4))
        (( pad < 1 )) && pad=1
        if [[ "$i" -eq "$sel" ]]; then
            printf '\033[7m%s%-*s%s  %s\033[0m\n' "$line" "$pad" '' "$label" "$state"
        else
            printf '%s%-*s\033[2m%s\033[0m  %s\n' "$line" "$pad" '' "$label" "$state"
        fi
    done
    (( rows < N )) && printf '\033[2m  … %s of %s shown\033[0m\n' "$rows" "$N"

    printf '\n\033[1m%s\033[0m  \033[2m%s\033[0m\n' "${TITLE[$sel]}" "${KIND[$sel]}"
    printf '  bundle id  \033[2m%s\033[0m\n' "$(trunc "${BUNDLE[$sel]}" $((w - 14)))"
    printf '  process    \033[2m%s\033[0m\n' "$(trunc "${EXEC[$sel]}" $((w - 14)))"
    printf '  used by    \033[2m%s\033[0m\n' "${SCOPES[$sel]}"
    if (( h >= 30 )); then
        printf '  %s\n' "$(printf '%s' "${SIMPLE[$sel]}" | fold -s -w $((w - 4)) | head -n 2 | sed '2,$s/^/             /')"
        printf '\033[2m  %s\033[0m\n' "$(printf '%s' "${DETAIL[$sel]}" | fold -s -w $((w - 6)) | head -n 3 | sed '2,$s/^/    /')"
    else
        printf '  %s\n' "$(trunc "${SIMPLE[$sel]}" $((w - 4)))"
    fi

    printf '\n\033[2m%s\033[0m\n' "$(printf '─%.0s' $(seq 1 "$w"))"
    if [[ -n "$msg" ]]; then
        printf '\033[33m %s\033[0m\n' "$msg"
    elif [[ "$(id -u)" -eq 0 ]]; then
        printf '\033[2m ↑/↓ move · space toggle · a all · n none · enter apply · q quit\033[0m\n'
    else
        printf '\033[2m ↑/↓ move · space toggle · a all · n none · enter show command · q quit\033[0m\n'
    fi
    msg=""
}

apply_or_print() {
    local i list=""
    for ((i = 0; i < N; i++)); do
        [[ "${SEL[$i]}" == "1" ]] && list="$list${list:+,}${LABEL[$i]}"
    done
    if [[ -z "$list" ]]; then
        msg="Nothing selected -- space toggles a service."
        return
    fi
    if [[ "$(id -u)" -eq 0 && -n "$out" ]]; then
        printf '%s\n' "$list" | tr ',' '\n' > "$out" || { msg="Could not write $out"; return; }
        restore
        trap - EXIT INT TERM
        exit 0
    fi
    restore
    trap - EXIT INT TERM
    printf '\nApply this plan:\n\n  sudo bash install.sh --scope=custom --jobs=%s\n\n' "$list"
    printf 'Or re-open this screen with:  sudo bash install.sh --ui\n\n'
    exit 3
}

while true; do
    draw
    IFS= read -rsn1 key || break
    case "${key:-}" in
        $'\e')
            # bash 3.2 (macOS /bin/bash) rejects fractional read timeouts with
            # "invalid timeout specification" and returns at once, so a 0.05
            # wait here turned every arrow key into a quit. Whole seconds only:
            # an arrow's remaining bytes are already buffered so this returns
            # immediately, and only a bare ESC waits out the second.
            rest=""
            IFS= read -rsn2 -t 1 rest || true
            case "$rest" in
                '[A'|'OA') key=UP ;;
                '[B'|'OB') key=DOWN ;;
                '')        key=QUIT ;;   # bare ESC
                *)         key=IGNORED ;; # some other sequence (left/right, F-keys, paste)
            esac
            ;;
        '') key=ENTER ;;
    esac
    case "$key" in
        UP|k)     (( sel > 0 )) && sel=$((sel - 1)) ;;
        DOWN|j)   (( sel < N - 1 )) && sel=$((sel + 1)) ;;
        ' ')      SEL[sel]=$(( 1 - SEL[sel] )) ;;
        a|A)      for ((i = 0; i < N; i++)); do SEL[i]=1; done ;;
        n|N)      for ((i = 0; i < N; i++)); do SEL[i]=0; done ;;
        ENTER)    apply_or_print ;;
        q|Q|QUIT) restore; trap - EXIT INT TERM; exit 1 ;;
    esac
done
restore
trap - EXIT INT TERM
exit 1

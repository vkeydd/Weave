#!/bin/sh
set -eu

# weave one-line installer (POSIX sh)
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/<OWNER>/<REPO>/main/install.sh | sh
#   curl -fsSL ... | PREFIX=/usr/local sh

WEAVE_REPO="${WEAVE_REPO:-<OWNER>/<REPO>}"
WEAVE_REF="${WEAVE_REF:-main}"
WEAVE_URL="${WEAVE_URL:-https://raw.githubusercontent.com/${WEAVE_REPO}/${WEAVE_REF}/weave.elv}"

PREFIX="${PREFIX:-${HOME}/.local}"
BINDIR="${BINDIR:-${PREFIX}/bin}"
CFGDIR="${CFGDIR:-${XDG_CONFIG_HOME:-${HOME}/.config}/weave}"
TARGET="${BINDIR}/weave"

say() {
    printf ':: %s\n' "$*"
}

die() {
    printf '!! %s\n' "$*" >&2
    exit 1
}

check_deps() {
    for cmd in elvish curl tar sha256sum find; do
        command -v "$cmd" >/dev/null 2>&1 || die "missing required dependency: $cmd"
    done
    if ! command -v unzip >/dev/null 2>&1; then
        say "note: 'unzip' not found (.zip release archives will require it)"
    fi
}

main() {
    check_deps

    tmp_file=$(mktemp)
    trap 'rm -f "$tmp_file"' EXIT INT TERM

    say "downloading weave.elv from ${WEAVE_URL}"
    curl -fsSL -H 'User-Agent: weave-installer' "$WEAVE_URL" -o "$tmp_file" \
        || die "failed to download weave.elv (check WEAVE_REPO/WEAVE_URL)"

    [ -s "$tmp_file" ] || die "downloaded file is empty"

    mkdir -p "$BINDIR" "$CFGDIR"
    cp "$tmp_file" "$TARGET"
    chmod 755 "$TARGET"

    if [ ! -f "${CFGDIR}/weave.toml" ]; then
        : > "${CFGDIR}/weave.toml"
        say "created empty manifest: ${CFGDIR}/weave.toml"
    fi

    say "installed weave to ${TARGET}"

    case ":${PATH}:" in
        *":${BINDIR}:"*) ;;
        *) say "warning: ${BINDIR} is not in your PATH" ;;
    esac
}

main "$@"
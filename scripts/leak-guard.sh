#!/usr/bin/env bash
# leak-guard — keeps private infrastructure details out of this public fork.
#
# Scans what is about to be committed or pushed for two kinds of leak:
#   1. Literal values from a private denylist kept OUTSIDE the repo
#      (default ~/.config/cassette-private/denylist, one value per line, # comments).
#      Hostnames, IPs, usernames, tokens, library paths: whatever must never be public.
#   2. Generic patterns: private/CGNAT IPv4, home-directory paths, LAN-only host suffixes,
#      credentials in URLs or assignments, Subsonic auth query parameters, private keys.
#
# Hits are reported as location + rule only; the matched text is never echoed, so the
# guard's own output is safe to paste or to land in an agent transcript.
#
# A generic-pattern false positive can be waved through by putting `leak-guard: allow`
# on the same line. Denylist hits cannot be waved through.
#
# Usage:
#   scripts/leak-guard.sh install          install pre-commit, commit-msg, pre-push hooks
#   scripts/leak-guard.sh staged           scan the staged diff        (pre-commit)
#   scripts/leak-guard.sh msg <file>       scan a commit message       (commit-msg)
#   scripts/leak-guard.sh push <remote>    scan outgoing commits, refs on stdin (pre-push)
#   scripts/leak-guard.sh range <revs...>  scan commits, rev-list syntax (e.g. <a>..<b>, --all)
#   scripts/leak-guard.sh tree [<rev>]     scan every tracked text file at <rev> (default HEAD)
set -euo pipefail
export LC_ALL=C   # byte-wise: a stray non-UTF-8 byte must not make cut/grep skip lines (fail open)

DENYLIST="${LEAK_GUARD_DENYLIST:-$HOME/.config/cassette-private/denylist}"
ALLOW_MARKER='leak-guard: allow'

# name<TAB>extended regex (matched case-insensitively)
GENERIC_RULES=$(cat <<'EOF'
private-ipv4	\b(10\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}|192\.168\.[0-9]{1,3}\.[0-9]{1,3}|172\.(1[6-9]|2[0-9]|3[01])\.[0-9]{1,3}\.[0-9]{1,3}|100\.(6[4-9]|[7-9][0-9]|1[01][0-9]|12[0-7])\.[0-9]{1,3}\.[0-9]{1,3})\b
home-path	(/Users/[A-Za-z0-9._-]+/|/home/[a-z0-9._-]+/|/(root)/)
lan-hostname	[A-Za-z0-9-]+\.(lan|internal|home\.arpa|localdomain|ts\.net|local)\b
url-credentials	[a-z][a-z0-9+.-]*://[^/[:space:]:@"']+:[^/[:space:]@"']+@
credential-literal	(password|passwd|secret|token|api[_-]?key|apikey)["']?[[:space:]]*[:=][[:space:]]*["'][^"'[:space:]]{8,}["']
subsonic-auth	[?&](t=[0-9a-f]{32}|p=enc:[0-9a-f]+|s=[A-Za-z0-9]{6,}&)
private-key	-----BEGIN [A-Z ]*PRIVATE KEY-----
EOF
)

die() { echo "leak-guard: $*" >&2; exit 1; }

denylist_entries() {
    [ -f "$DENYLIST" ] || return 0
    grep -vE '^[[:space:]]*(#|$)' "$DENYLIST" | sed -e 's/[[:space:]]*$//' || true
}

# stdin: records "location<TAB>text". Prints hits; returns 1 if any.
scan_records() {
    local dir hits=0
    dir=$(mktemp -d)
    trap 'rm -rf "$dir"' RETURN
    cat >"$dir/records"
    [ -s "$dir/records" ] || return 0
    cut -f2- "$dir/records" >"$dir/texts"                     # line N here is record N
    awk -v m="$ALLOW_MARKER" '{ print (index($0, m) ? "" : $0) }' "$dir/texts" >"$dir/generic"

    # $1 = label, stdin = matching line numbers -> print the record locations
    emit() {
        awk -F'\t' -v label="$1" 'NR == FNR { want[$1]; next } FNR in want { print "  " $1 "  [" label "]" }' \
            - "$dir/records" >&2
    }

    local n=0 entry nums
    while IFS= read -r entry; do
        n=$((n + 1))
        nums=$(grep -niF -e "$entry" "$dir/texts" | cut -d: -f1 || true)
        [ -n "$nums" ] || continue
        printf '%s\n' "$nums" | emit "denylist entry #$n"
        hits=1
    done < <(denylist_entries)

    local name regex
    while IFS=$'\t' read -r name regex; do
        nums=$(grep -niE -e "$regex" "$dir/generic" | cut -d: -f1 || true)
        [ -n "$nums" ] || continue
        printf '%s\n' "$nums" | emit "$name"
        hits=1
    done <<<"$GENERIC_RULES"

    return $((hits))
}

# stdin: unified diff with -U0. Emits "file:line<TAB>text" for added lines and added paths.
diff_records() {
    local prefix="${1:-}"
    awk -v p="$prefix" '
        /^\+\+\+ / { f = substr($0, 5); sub(/^b\//, "", f); if (f != "/dev/null") print p f ":path\t" f; next }
        /^@@ /     { split($3, a, ","); ln = substr(a[1], 2) + 0; next }
        /^\+/      { print p f ":" ln "\t" substr($0, 2); ln++; next }
    '
}

commit_records() {
    local sha
    while IFS= read -r sha; do
        [ -n "$sha" ] || continue
        git log -1 --format=%B "$sha" | awk -v s="${sha:0:10}" '{ print s ":message:" NR "\t" $0 }'
        git log -1 --format='%an <%ae>%n%cn <%ce>' "$sha" | awk -v s="${sha:0:10}" '{ print s ":identity\t" $0 }'
        git show --format= -U0 --no-color --no-ext-diff "$sha" | diff_records "${sha:0:10} "
    done
}

report() {
    local what=$1
    cat >&2 <<EOF
leak-guard: BLOCKED $what — the locations above match private-infrastructure rules.
  Remove the value (use a placeholder: example.com, 192.0.2.x, user/password, /path/to/music).
  A generic-pattern false positive may carry '$ALLOW_MARKER' on the same line.
  Do not bypass with --no-verify: this fork is public.
EOF
    exit 1
}

warn_no_denylist() {
    [ -s "$DENYLIST" ] && [ -n "$(denylist_entries)" ] && return 0
    echo "leak-guard: WARNING no denylist at $DENYLIST — only generic patterns checked." >&2
    return 1
}

mode="${1:-}"
case "$mode" in
    install)
        hooks_dir="$(cd "$(git rev-parse --git-common-dir)" && pwd)/hooks"
        mkdir -p "$hooks_dir"
        # A copy of the guard beside the hooks: the fallback for any checkout whose tree lacks
        # scripts/leak-guard.sh (an upstream branch, an old feature branch, an upstream-only clone).
        cp "$0" "$hooks_dir/leak-guard.sh"
        chmod +x "$hooks_dir/leak-guard.sh"
        echo "installed $hooks_dir/leak-guard.sh (fallback copy)"
        for hook in pre-commit commit-msg pre-push; do
            case $hook in
                pre-commit) args='staged' ;;
                commit-msg) args='msg "$1"' ;;
                pre-push)   args='push "$1"' ;;
            esac
            target="$hooks_dir/$hook"
            if [ -e "$target" ] && ! grep -q 'leak-guard' "$target"; then
                die "$target exists and is not leak-guard's; merge it by hand."
            fi
            cat >"$target" <<EOF
#!/bin/sh
# Installed by scripts/leak-guard.sh install. Uses the checkout's own guard, else the copy
# installed beside this hook; fails closed if neither exists.
guard="\$(git rev-parse --show-toplevel)/scripts/leak-guard.sh"
[ -f "\$guard" ] || guard="$hooks_dir/leak-guard.sh"
[ -f "\$guard" ] || { echo "leak-guard: guard script not found; refusing." >&2; exit 1; }
exec bash "\$guard" $args
EOF
            chmod +x "$target"
            echo "installed $target"
        done
        warn_no_denylist || echo "  create it: mkdir -p ${DENYLIST%/*} && \$EDITOR $DENYLIST && chmod 600 $DENYLIST"
        ;;
    staged)
        warn_no_denylist || true
        git diff --cached -U0 --no-color --no-ext-diff | diff_records "" | scan_records || report "commit"
        ;;
    msg)
        [ -n "${2:-}" ] || die "msg needs the message file"
        warn_no_denylist || true
        grep -v '^#' "$2" | awk '{ print "message:" NR "\t" $0 }' | scan_records || report "commit message"
        ;;
    push)
        remote="${2:-}"
        # A push is the moment of exposure: without the denylist, refuse.
        warn_no_denylist || die "refusing to push without the denylist (set LEAK_GUARD_DENYLIST to override the path)."
        zero=0000000000000000000000000000000000000000
        shas=""
        while read -r _lref lsha _rref rsha; do
            [ "$lsha" = "$zero" ] && continue
            if [ "$rsha" = "$zero" ] || ! git cat-file -e "$rsha" 2>/dev/null; then
                shas+=$(git rev-list "$lsha" --not --remotes="$remote")$'\n'
            else
                shas+=$(git rev-list "$rsha..$lsha")$'\n'
            fi
        done
        printf '%s' "$shas" | sort -u | commit_records | scan_records || report "push to $remote"
        ;;
    tree)
        rev="${2:-HEAD}"
        warn_no_denylist || true
        # Every text line of every tracked file at <rev> (binary files skipped), plus the paths.
        { git ls-tree -r --name-only "$rev" | awk '{ print $0 ":path\t" $0 }'
          # git grep prints "<rev>:<path>:<line>:<text>"; paths with ':' are not expected here.
          git grep -n -I --full-name -e '' "$rev" -- . 2>/dev/null | awk -v r="$rev:" '
              { s = substr($0, length(r) + 1); p = index(s, ":"); f = substr(s, 1, p - 1); s = substr(s, p + 1)
                q = index(s, ":"); print f ":" substr(s, 1, q - 1) "\t" substr(s, q + 1) }'
        } | scan_records || report "tree $rev"
        echo "leak-guard: tree $rev clean." >&2
        ;;
    range)
        [ -n "${2:-}" ] || die "range needs rev-list arguments, e.g. <a>..<b> or --all"
        shift
        warn_no_denylist || true
        git rev-list "$@" | commit_records | scan_records || report "range $*"
        echo "leak-guard: range $* clean." >&2
        ;;
    *)
        sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
        exit 2
        ;;
esac

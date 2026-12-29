# Adds or removes Backstage's lines in the terminal startup files. Used by install.sh and uninstall.sh.

block_start='# >>> Backstage >>>'
block_end='# <<< Backstage <<<'

add_block() { # file
    [ -e "$1" ] || touch "$1"
    grep -qxF "$block_start" "$1" && return 0
    # Start on a new line even if the file doesn't end with one.
    [ -z "$(tail -c1 "$1")" ] || echo >> "$1"
    cat >> "$1" <<EOF
$block_start
# Apps opened by AI assistants open in the background. Your own are unchanged.
# To undo, delete these lines or run scripts/uninstall.sh in the Backstage project.
export PATH="\$HOME/.backstage/bin:\$PATH"
$block_end
EOF
}

remove_block() { # file
    [ -e "$1" ] || return 0
    # Only cut when there is exactly one complete block, so nothing else can be lost.
    if [ "$(grep -cxF "$block_start" "$1")" != 1 ] || [ "$(grep -cxF "$block_end" "$1")" != 1 ]; then
        grep -qF "$block_start" "$1" && echo "Please remove the Backstage lines from $1 by hand."
        return 0
    fi
    local kept
    kept=$(mktemp)
    sed "/^$block_start\$/,/^$block_end\$/d" "$1" > "$kept"
    # Write into the same file, so links and permissions stay as they were.
    cat "$kept" > "$1"
    rm "$kept"
}

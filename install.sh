#!/bin/sh

script="$0"
workdir="$PWD"
# Get absolute directory from script
cd "$(dirname "$script")"
srcdir="$PWD"
cd "$workdir"

# If we started in `$srcdir`, use a default workdir of `$srcdir/build`.
# This make sure (reasonably so) that we don't accidentally run without a build directory
# and allow simply running `./install.sh` by default.
if [ "$PWD" = "$srcdir" ]; then
    workdir="$srcdir/build"
    mkdir -p "$workdir"
    cd "$workdir"
fi

. "$srcdir/lib/functions.sh"

initialize "$@"

if [ "$needs_subdir" = 1 ]; then
    add_subdir environment
    add_subdir plasma-env
    add_subdir fcitx5
    add_subdir konsole
    add_subdir xdg-user-dirs
fi

finalize

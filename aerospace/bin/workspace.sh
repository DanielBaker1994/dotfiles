#!/bin/sh
# Go to a workspace; already there: focus its next window (wraps).  Usage: workspace.sh NAME
a=/opt/homebrew/bin/aerospace
if [ "$("$a" list-workspaces --focused)" = "$1" ]; then
    exec "$a" focus --boundaries-action wrap-around-the-workspace dfs-next
fi
exec "$a" workspace "$1"

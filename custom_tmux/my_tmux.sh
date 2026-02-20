#!/bin/bash
# Script to create or attach to a tmux session with a predefined layout

SESSION=main
TMUX_CONFIG="${HOME}/.tmux.conf"

# Check if tmux is installed
if ! command -v tmux >/dev/null 2>&1; then
    echo "Error: tmux is not installed. Please install it first."
    exit 1
fi

# Check if config file exists, use it if available
if [ -f "$TMUX_CONFIG" ]; then
    tmux="tmux -2 -f $TMUX_CONFIG"
else
    tmux="tmux -2"
    echo "Warning: tmux config file not found at $TMUX_CONFIG, using default config."
fi

# If the session is already running, just attach to it
if $tmux has-session -t "$SESSION" 2>/dev/null; then
    echo "Session $SESSION already exists. Attaching."
    sleep 1
    $tmux attach -t "$SESSION"
    exit 0
fi

# Create a new session, named $SESSION, and detach from it
if ! $tmux new-session -d -s "$SESSION"; then
    echo "Error: Failed to create tmux session '$SESSION'"
    exit 1
fi

# Create windows and panes
$tmux new-window -t "$SESSION:0"
$tmux split-window -v -t "$SESSION:0"

$tmux new-window -t "$SESSION:1"
$tmux new-window -t "$SESSION:2"

$tmux new-window -t "$SESSION:3"
$tmux split-window -h -t "$SESSION:3"

$tmux new-window -t "$SESSION:4"

# Select the first window and attach
$tmux select-window -t "$SESSION:0"
$tmux attach -t "$SESSION"

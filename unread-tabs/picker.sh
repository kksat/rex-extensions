#!/usr/bin/env bash
# Searchable picker for Rex tabs that need attention.
#
# Run by the unread_tabs action inside a floating terminal. Shows the items
# passed in $1 with fzf (or a numbered menu when fzf is missing) and, when a
# line is chosen, switches to that tab.
#
# The items file holds one tab-separated line per tab:
#   session_id  window_id  session  tab  status  detail
# The first two fields are hidden from the list and used to switch.

set -u

# Terminals started with shell=none get the server's minimal PATH, while
# fzf and jq often live in Homebrew or ~/.local/bin. Add the usual places.
for prefix in "/home/linuxbrew/.linuxbrew/bin" "/opt/homebrew/bin" \
	"$HOME/.linuxbrew/bin" "$HOME/.homebrew/bin" "$HOME/.local/bin"; do
	[ -d "$prefix" ] && PATH="$PATH:$prefix"
done
export PATH

items="${1:?usage: picker.sh ITEMS_FILE}"
trap 'rm -f "$items"' EXIT

choice=""

if command -v fzf >/dev/null 2>&1; then
	choice=$(fzf \
		--delimiter='\t' \
		--with-nth=3..6 \
		--exact \
		--layout=reverse \
		--border \
		--prompt='unread tabs ❯ ' \
		--header='enter: go to tab · esc: cancel' \
		< "$items" || true)
else
	# Numbered menu when fzf is not installed.
	n=0
	lines=()
	while IFS=$'\t' read -r sid wid sess tab status detail; do
		[ -n "$sid" ] || continue
		n=$((n + 1))
		lines+=("$sid"$'\t'"$wid")
		printf '%2d) %-14s %-24s %-12s %s\n' \
			"$n" "$sess" "$tab" "$status" "$detail"
	done < "$items"
	[ "$n" -gt 0 ] || exit 0
	printf 'Go to tab number: '
	read -r pick
	case "$pick" in '' | *[!0-9]*) exit 0 ;; esac
	[ "$pick" -ge 1 ] && [ "$pick" -le "$n" ] || exit 0
	choice=${lines[$((pick - 1))]}
fi

[ -n "$choice" ] || exit 0

session_id=$(printf '%s' "$choice" | cut -f1)
window_id=$(printf '%s' "$choice" | cut -f2)

# Make the window active on the server, so the right tab is selected even
# when no app is watching.
rex api call session.focus_window \
	"{\"session_id\":\"$session_id\",\"window_id\":\"$window_id\"}" \
	>/dev/null 2>&1 || true

# Ask the first connected app to show the session and the chosen window.
app=$(rex client ls --json 2>/dev/null |
	jq -r 'first(.clients[] | select(.info.kind == "app") | .client_id) // ""')
if [ -n "$app" ]; then
	rex api call client.perform \
		"{\"client_id\":\"$app\",\"action\":\"session.select\",\"args\":{\"session_id\":\"$session_id\",\"window_id\":\"$window_id\"}}" \
		>/dev/null 2>&1 || true
fi

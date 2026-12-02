#!/bin/bash
# Optional extras for guiamp. The bar widget works without them.
#
#   ./setup.sh service    keep cliamp running in the background, so closing
#                         its window doesn't stop the music
#   ./setup.sh keys       add keyboard shortcuts to ~/.config/hypr/bindings.lua
#   ./setup.sh all        both
#   ./setup.sh remove     undo both
#   ./setup.sh podcasts <file.opml>
#                         subscribe cliamp to every show in an OPML export
#                         (Pocket Casts, Apple Podcasts, AntennaPod, ...)

set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
bindings="$HOME/.config/hypr/bindings.lua"
marker="-- guiamp"
end_marker="-- end guiamp"

# Write stdin to file $1. A file already there with other contents is one of
# yours: it is kept beside it as a .bak copy, never overwritten unseen.
put_file() {
  local dest=$1 new
  new=$(mktemp)
  cat >"$new"
  if [[ -f $dest ]] && ! cmp -s "$new" "$dest"; then
    cp -p "$dest" "$dest.bak.$(date +%s)"
    echo "Kept the $dest you already had as a .bak copy."
  fi
  install -m 644 "$new" "$dest"
  rm -f "$new"
}

install_service() {
  for tool in tmux cliamp; do
    command -v "$tool" >/dev/null || { echo "needs $tool"; exit 1; }
  done
  mkdir -p "$HOME/.config/cliamp" "$HOME/.config/systemd/user"
  put_file "$HOME/.config/cliamp/tmux.conf" <"$here/extras/tmux.conf"
  # The unit names /usr/bin; point it at wherever tmux and cliamp really are
  # (cliamp is often in ~/.local/bin).
  sed -e "s#/usr/bin/tmux#$(command -v tmux)#g" -e "s#/usr/bin/cliamp#$(command -v cliamp)#g" \
    "$here/extras/cliamp-daemon.service" | put_file "$HOME/.config/systemd/user/cliamp-daemon.service"
  systemctl --user daemon-reload
  systemctl --user enable cliamp-daemon.service
  if pgrep -u "$USER" -x cliamp >/dev/null; then
    echo "Service enabled. cliamp is already running, so it takes over the next time you log in (or quit cliamp and run: systemctl --user start cliamp-daemon)."
  else
    systemctl --user start cliamp-daemon.service
    echo "Service enabled and started."
  fi
}

# Take the shortcuts out of bindings.lua: everything between the markers, or
# the two lines that followed the marker before there was an end marker.
strip_keys() {
  if grep -qxF -e "$end_marker" "$bindings"; then
    sed -i "/^$marker\$/,/^$end_marker\$/d" "$bindings"
  else
    sed -i "/^$marker\$/,+2d" "$bindings"
  fi
}

install_keys() {
  [[ -f $bindings ]] || { echo "no $bindings found"; exit 1; }
  if grep -qxF -e "$end_marker" "$bindings"; then
    echo "Shortcuts already in $bindings"
    return
  fi
  cp "$bindings" "$bindings.bak.$(date +%s)"
  # An older install, without hold to peek: replace it.
  grep -qxF -e "$marker" "$bindings" && strip_keys
  cat >> "$bindings" <<KEYS

$marker
o.bind_hold("SUPER + ALT + M", "guiamp", { panel = "jok.guiamp" },
  nil, "omarchy-shell -q jok.guiamp release")
o.bind("SUPER + CTRL + ALT + M", "guiamp search", "omarchy-shell jok.guiamp search")
$end_marker
KEYS
  hyprctl reload >/dev/null 2>&1 || true
  echo "Added SUPER+ALT+M (dropdown; hold to peek) and SUPER+CTRL+ALT+M (search) to $bindings"
}

remove_all() {
  if [[ -f $HOME/.config/systemd/user/cliamp-daemon.service ]]; then
    systemctl --user disable --now cliamp-daemon.service || true
    rm -f "$HOME/.config/systemd/user/cliamp-daemon.service" "$HOME/.config/cliamp/tmux.conf"
    systemctl --user daemon-reload
    echo "Service removed."
  fi
  if [[ -f $bindings ]] && grep -qxF -e "$marker" "$bindings"; then
    cp "$bindings" "$bindings.bak.$(date +%s)"
    strip_keys
    hyprctl reload >/dev/null 2>&1 || true
    echo "Shortcuts removed."
  fi
}

# The value of attribute $1 in the XML tag $2, with entities decoded.
xml_attr() {
  local v
  v=$(grep -oE "[[:space:]]$1=(\"[^\"]*\"|'[^']*')" <<<"$2" | head -n 1 | sed -E "s/^[[:space:]]$1=.//; s/.\$//") || true
  sed -e 's/&quot;/"/g' -e "s/&apos;/'/g" -e "s/&#39;/'/g" -e 's/&lt;/</g' -e 's/&gt;/>/g' \
    -e 's/&#38;/\&/g' -e 's/&amp;/\&/g' <<<"$v"
}

# A feed URL for comparing: no scheme, no trailing slash, lower case.
feed_key() { sed -E 's#^[A-Za-z]+://##; s#/+$##' <<<"$1" | tr '[:upper:]' '[:lower:]'; }

# The feeds cliamp is subscribed to, one key per line.
subscribed_feeds() {
  local out
  out=$(cliamp remote call --wait provider.playlists --params '{"provider":"podcast","offset":0,"limit":1000}' 2>/dev/null) || true
  { jq -r '.job.result.playlists[]? | select(.id | startswith("f:")) | .id[2:]' <<<"$out" 2>/dev/null || true; } \
    | while IFS= read -r url; do feed_key "$url"; done
}

# The feed cliamp's podcast search lists for the show named $1: the one at
# address $2 if it is among the results, or else the one with exactly that
# name. Nothing when the search doesn't find the show.
find_feed() {
  local out want
  out=$(cliamp remote call --wait provider.search \
    --params "$(jq -cn --arg q "$1" '{provider: "podcast", query: $q, limit: 10}')" 2>/dev/null) || true
  want=$(feed_key "$2")
  jq -r --arg want "$want" --arg name "$1" '
    def key: sub("^[A-Za-z]+://"; "") | sub("/+$"; "") | ascii_downcase;
    def tidy: ascii_downcase | sub("^\\s+"; "") | sub("\\s+$"; "");
    [.job.result.tracks[]? | select((.path // "") | test("^https?://\\S+$"))] as $t
    | ([$t[] | select((.path | key) == $want)][0]
       // [$t[] | select(((.title // "") | tidy) == ($name | tidy))][0]
       // empty)
    | .path' <<<"$out" 2>/dev/null | tail -n 1 || true
}

# Subscribe cliamp to every show in an OPML file. cliamp only subscribes to a
# show it has met in a search since it started, so each one is looked up by
# name first. Its subscribe is a toggle, so shows it already has are skipped,
# and a call that turns out to have unsubscribed one instead is undone.
import_podcasts() {
  local file=${1:-}
  [[ -n $file && -f $file ]] || { echo "usage: ./setup.sh podcasts <file.opml>"; exit 1; }
  for tool in jq cliamp; do
    command -v "$tool" >/dev/null || { echo "needs $tool"; exit 1; }
  done
  cliamp remote call --wait provider.list >/dev/null 2>&1 || { echo "cliamp isn't running: start it, then run this again"; exit 1; }

  local have count tags tag url name feed params after
  have=$(subscribed_feeds)
  count=$(grep -c . <<<"$have" || true)
  # One tag per <outline>, wherever the file breaks its lines.
  tags=$(tr '\r\n\t' '   ' <"$file" | grep -oE '<outline[^>]*>' || true)
  local added=0 skipped=0 failed=0
  while IFS= read -r tag; do
    url=$(xml_attr xmlUrl "$tag")
    [[ $url =~ ^https?://[^[:space:]]+$ ]] || continue
    name=$(xml_attr text "$tag")
    [[ -n $name ]] || name=$(xml_attr title "$tag")
    [[ -n $name ]] || name=$url
    if grep -qxF -- "$(feed_key "$url")" <<<"$have"; then
      echo "  = $name (already subscribed)"
      skipped=$((skipped + 1))
      continue
    fi
    feed=$(find_feed "$name" "$url")
    if [[ -z $feed ]]; then
      echo "  ! $name: not in cliamp's podcast directory"
      failed=$((failed + 1))
      continue
    fi
    if grep -qxF -- "$(feed_key "$feed")" <<<"$have"; then
      echo "  = $name (already subscribed)"
      skipped=$((skipped + 1))
      continue
    fi
    params=$(jq -cn --arg id "c:$feed" '{provider: "podcast", playlist: $id}')
    if ! cliamp remote call --wait provider.favorite --params "$params" 2>/dev/null \
        | jq -e '.job.state == "succeeded"' >/dev/null 2>&1; then
      echo "  ! $name: cliamp couldn't subscribe to $feed"
      failed=$((failed + 1))
      continue
    fi
    have=$(subscribed_feeds)
    after=$(grep -c . <<<"$have" || true)
    if ((after > count)); then
      echo "  + $name"
      added=$((added + 1))
      count=$after
    else
      # It was there under another address: put it back as it was.
      cliamp remote call --wait provider.favorite --params "$params" >/dev/null 2>&1 || true
      have=$(subscribed_feeds)
      count=$(grep -c . <<<"$have" || true)
      echo "  = $name (already subscribed)"
      skipped=$((skipped + 1))
    fi
  done <<<"$tags"
  if ((added + skipped + failed == 0)); then
    echo "No podcast feeds found in $file. Is it an OPML export?"
    exit 1
  fi
  echo "Subscribed to $added new show(s); $skipped already there; $failed not found."
  echo "They're under Subscriptions in the player's Shows tab (Y, then Tab to Podcasts)."
}

case "${1:-}" in
  service) install_service ;;
  keys) install_keys ;;
  all) install_service; install_keys ;;
  remove) remove_all ;;
  podcasts) import_podcasts "${2:-}" ;;
  *) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 1 ;;
esac

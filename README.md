# cliamp miniplayer for Omarchy

**Your music, one click from the Omarchy bar.**

A bar widget for the [cliamp](https://github.com/bjarneo/cliamp) terminal music
player. The playing track sits in the bar; click it and a small player drops down,
colored to match the album you're listening to. Search Spotify, tune in to
internet radio, play a podcast, read the lyrics, flip the cover for the
tracklist, all without opening a window.

<p align="center"><img src="docs/bar.gif" width="560" alt="The bar widget: a note, the live visualizer and the playing track, next to the clock"></p>

<table align="center">
  <tr>
    <td align="center" width="33%"><img src="docs/player.png" alt="The dropdown: album cover, track, lyric line and controls"></td>
    <td align="center" width="33%"><img src="docs/flip.gif" alt="The cover flips over to the album's tracklist and back"></td>
    <td align="center" width="33%"><img src="docs/search.png" alt="Search results for Propagandhi on Spotify, with the source picker under the search box"></td>
  </tr>
  <tr>
    <td align="center"><b>The player</b><br><sub>Cover, progress, the current lyric line and the controls.</sub></td>
    <td align="center"><b>Flip the cover</b><br><sub>The back of the sleeve is the album's tracklist.</sub></td>
    <td align="center"><b>Search any source</b><br><sub>Spotify, radio, podcasts: <kbd>Tab</kbd> switches.</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/lyrics.gif" alt="Holding L shows the full lyrics; letting go hides them"></td>
    <td align="center"><img src="docs/keys.gif" alt="Holding ? shows every keyboard shortcut; letting go hides them"></td>
    <td align="center"><img src="docs/radio.png" alt="Radio Paradise playing: the station's name, the song it's playing, and a pulsing LIVE mark"></td>
  </tr>
  <tr>
    <td align="center"><b>Lyrics</b><br><sub>Tap <kbd>L</kbd> to toggle, hold to peek.</sub></td>
    <td align="center"><b>Keybinds cheatsheet</b><br><sub>Tap <kbd>?</kbd> to toggle, hold to peek.</sub></td>
    <td align="center"><b>Live radio</b><br><sub>The station, what it's playing, and how long you've listened.</sub></td>
  </tr>
</table>

<p align="center"><b>Every album sets its own colors</b><br><sub>The same player on three covers (Nord theme).</sub></p>

<table align="center">
  <tr>
    <td align="center" width="33%"><img src="docs/player.png" alt="The player on The Clash's London Calling: a neutral dark background with the cover's green and pink"></td>
    <td align="center" width="33%"><img src="docs/album-renegades.png" alt="The player on Rage Against The Machine's Renegades: a blue border and progress bar from the cover"></td>
    <td align="center" width="33%"><img src="docs/album-morbid-stuff.png" alt="The player on PUP's Morbid Stuff: an olive background with the cover's yellow-green"></td>
  </tr>
  <tr>
    <td align="center"><sub>London Calling</sub></td>
    <td align="center"><sub>Renegades</sub></td>
    <td align="center"><sub>Morbid Stuff</sub></td>
  </tr>
</table>

<p align="center"><b>Or it wears your theme</b><br><sub>Press <kbd>C</kbd> to color the player by your Omarchy theme instead, light themes included.</sub></p>

<table align="center">
  <tr>
    <td align="center" width="33%"><img src="docs/theme-white.png" alt="The player in the White theme: white background, black text, grey accents"></td>
    <td align="center" width="33%"><img src="docs/theme-tokyo-night.png" alt="The player in the Tokyo Night theme: dark blue with a periwinkle accent"></td>
    <td align="center" width="33%"><img src="docs/theme-gruvbox.png" alt="The player in the Gruvbox theme: dark grey with a teal accent"></td>
  </tr>
  <tr>
    <td align="center"><sub>White</sub></td>
    <td align="center"><sub>Tokyo Night</sub></td>
    <td align="center"><sub>Gruvbox</sub></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/theme-catppuccin.png" alt="The player in the Catppuccin theme: dark navy with a light blue accent"></td>
    <td align="center"><img src="docs/theme-rose-pine.png" alt="The player in the Rose Pine theme: a cream background with dark text and a teal accent"></td>
    <td align="center"><img src="docs/theme-matte-black.png" alt="The player in the Matte Black theme: near-black with an orange accent"></td>
  </tr>
  <tr>
    <td align="center"><sub>Catppuccin</sub></td>
    <td align="center"><sub>Rose Pine</sub></td>
    <td align="center"><sub>Matte Black</sub></td>
  </tr>
</table>

> Unofficial. A community plugin made for [Omarchy](https://omarchy.org); not
> affiliated with Omarchy, 37signals, cliamp or Spotify.

## Quick start

1. **Get cliamp.** Install [cliamp](https://github.com/bjarneo/cliamp). Radio,
   podcasts and cliamp's own channels work straight away. Spotify (Premium
   only) can be set up from the player itself: see
   [Connecting Spotify](#connecting-spotify).
2. **Add the plugin:**

   ```bash
   omarchy plugin add https://github.com/Jok8675/omarchy-cliamp-miniplayer-plugin.git --enable
   ```

   When it asks where to put it in the bar, beside the clock works well.
3. **Play something in cliamp.** The track shows up in the bar. Click it.

That's all you need. The [optional extras](#optional-extras) add keyboard shortcuts
and keep the music going after you close cliamp's window.

## What it does

### In the bar

- **The playing track,** with a small live visualizer that settles when you
  pause. For a podcast it's the show's name; the episode is
  in the tooltip and the player.
- **Lyrics as they're sung.** While a song plays, its current line takes the
  title's place: each new line drops in as the last one falls out, and a line
  too long for the bar slides along to its end. Lyrics spread into whatever
  free space the bar has beside the widget; `maxWidth` only limits titles
  (and lyrics when there is no room). The title comes back between
  verses and when you pause. Rather see titles only? Press <kbd>T</kbd> in the
  player (or the button on the lyrics sheet) to switch; it remembers.
- **Mouse:** click to open the player, right-click to play or pause, middle-click
  to skip, scroll to change the volume.
- **Quiet when you're away.** Music pauses when the screen locks and before the
  laptop sleeps, so it never plays on the lock screen or starts up when you open
  the lid.

<p align="center"><img src="docs/bar-lyrics.gif" width="560" alt="Lyrics in the bar: each lyric line of The Clash's Lost in the Supermarket drops in beside the visualizer as the last one falls out"></p>

### In the player

- **Album colors.** Each cover gets its own theme, taken from the art and kept
  true to it: muted paintings stay muted, a bright logo stays bright, and
  black-and-white covers stay black and white. It follows your Omarchy theme:
  dark on a dark theme, and on a light theme the same colors on a light
  background with dark text. With no cover it's the theme's own colors, with
  its accent as the border. Prefer your theme's colors all the time? Press
  <kbd>C</kbd> (or the palette button) to switch between the album's colors
  and your theme's; it remembers.
- **Flip the cover** to see the album's tracklist. Click a track to play the
  album from there.
- **Lyrics.** The current line sits under the progress bar. Click it to see all
  of them, following the song; click any line to jump there. On the radio,
  lyrics follow a song that starts while you listen (one already playing when
  you tune in shows them without following), and station IDs and ads get none.
- **Search** for artists, songs and albums. An artist opens to their popular
  songs and albums; an album opens to its tracklist. Click the album or artist
  name in the player to go straight to them. Your recent searches wait under
  the empty search box, each source with its own.
- **Play, or add to the queue.** A track picked in an album or a playlist
  plays that album or playlist from there. A song picked from search plays
  right away, and what you were listening to carries on after it. To let the
  current track finish first, add the song to the queue instead: hover a
  track and click the add button, or press <kbd>Shift</kbd> <kbd>Enter</kbd>
  on it. Queued songs play next, in the order you added them, show right
  under the playing track in the Queue tab, leave the queue once played, and
  stay queued when you start another album.
- **Queue and playlists.** See what's coming up, jump to a track, reorder or
  remove tracks. Browse a source's library and play any of it.
- **The usual controls:** play, pause, seek, shuffle, repeat, and a volume slider
  that changes only cliamp, not the rest of your system.
- **Everything works from the keyboard.** See [Keyboard shortcuts](#keyboard-shortcuts).

### Every cliamp source

The player works with every source cliamp has set up, not just Spotify. A row of
source buttons sits under the search box and at the top of the playlists sheet;
click one or press <kbd>Tab</kbd> to switch. They start on whatever is playing.
<kbd>Tab</kbd> on the player itself opens the next source's playlists, stations
or shows.

| Source | Search finds | The playlists sheet shows |
|---|---|---|
| **Spotify** | artists, songs and albums | your playlists, liked songs and saved albums |
| **Radio** | stations, by name, genre or country | your favorites, stations near you, cliamp radio, and the most popular stations |
| **Podcasts** | shows, which open to their episodes | your subscriptions, then the top shows |
| **cliamp radio** | (not searchable) | cliamp's free music channels: Lofi, Synthwave, … |
| **Local** | your music files | cliamp's own playlists, like Recently Played |
| **SoundCloud** | tracks | trending and genre lists |
| **Mixcloud** | shows and mixes | discover and music-style lists, then recent shows under **Albums** |

- **Radio plays in one click,** and shows the station, the song it's playing,
  and a pulsing **LIVE** mark with how long you've been listening in place of
  the progress bar.
- **Favorite stations:** star any station, in the Stations tab, in search
  results, or the one playing (the ☆ beside its name), or press <kbd>Ctrl</kbd>
  <kbd>S</kbd>. Favorites are listed first in the Stations tab, and play in one
  click. Stations from cliamp's own list become cliamp favorites (they show in
  cliamp too); cliamp can't keep stations found by search, so the player keeps
  those itself.
- **Podcasts:** a show opens to its episodes, newest first with their dates;
  older ones load as you scroll, however many the feed has. An episode plays
  on its own: at its end it is marked played and playback stops. Flip the
  cover (or press <kbd>B</kbd>) for the show's latest episodes; long episodes
  show hours (1:19:05).
- **Played, started, new.** An episode you've started says how much is left
  ("21 min left"); one you've finished is dimmed with a check. Click the
  circle on a row (or press <kbd>M</kbd>) to mark it played or not;
  <kbd>Shift</kbd> <kbd>M</kbd> marks it and every older episode, and
  **Mark all played** does a whole show. **Hide played** leaves only what's
  left to hear. cliamp remembers where you stopped; the marks are the
  player's own, so cliamp's screen doesn't show them.
- **Subscribe to shows** with the button next to a show, in search results, the
  Shows tab or on its page (or <kbd>Ctrl</kbd> <kbd>S</kbd>). They're saved in
  cliamp and listed first in the
  Shows tab. Coming from Pocket Casts or another podcast app? **Import** in the
  Shows tab brings them all over: see [Bring your podcasts](#bring-your-podcasts).
- **You always know where it's playing from:** the footer says so
  ("Spotify · 13 of 19", "Radio · Live", "Podcasts · Ep. 727"), and so does the
  bar's tooltip for anything that isn't Spotify.
- **Any other cliamp source** (Tidal, Qobuz, YouTube Music, Bandcamp, Navidrome,
  Jellyfin, Plex, Emby, …) shows up in the picker on its own once you add it to
  cliamp, with its own icon, search, playlists, and an **Albums** section where
  the service lists albums. SoundCloud and Mixcloud need no account: add
  `[soundcloud]` or `[mixcloud]` with `enabled = true` to
  `~/.config/cliamp/config.toml` and restart cliamp. Beyond the sources in the
  table, these go through the same cliamp calls but haven't been tested.

## Requirements

- [Omarchy](https://omarchy.org) with shell plugins (built and tested on 4.5).
- [cliamp](https://github.com/bjarneo/cliamp). Spotify is optional: without it,
  radio, podcasts and cliamp's channels still work.
- `curl`, ImageMagick, `tmux`, `systemd-inhibit` and `gdbus`. These come with
  Omarchy.

## Optional extras

From the plugin's folder, `~/.config/omarchy/plugins/cliamp.miniplayer`:

```bash
./setup.sh keys      # add the two keyboard shortcuts below
./setup.sh service   # keep cliamp playing in the background
./setup.sh all       # both
./setup.sh remove    # undo both
./setup.sh podcasts <file.opml>   # import podcasts without the player (see below)
```

**`keys`** adds two shortcuts to `~/.config/hypr/bindings.lua` (it backs the file
up first): <kbd>Super</kbd> <kbd>Alt</kbd> <kbd>M</kbd> opens the player and
<kbd>Super</kbd> <kbd>Ctrl</kbd> <kbd>Alt</kbd> <kbd>M</kbd> opens it straight to
search.

**`service`** runs cliamp in a hidden background session that starts with your
desktop. Opening cliamp from the player shows that same cliamp, and closing its
window doesn't stop the music. To really quit, press <kbd>q</kbd> in cliamp; the
service starts a fresh one a moment later.

### Connecting Spotify

Pick **Spotify** in the player's source row. If cliamp doesn't have it yet, or
has been signed out, the player says so and offers **Set up Spotify** or
**Sign in to Spotify**.

With the background service (`./setup.sh service`) that one button does it all:
it turns Spotify on in cliamp's config (backing the file up), restarts cliamp,
starts the sign-in, and Spotify's page opens in your browser. Approve it there
and the player tells you when it's connected. Restarting cliamp stops the music
and clears the queue, and the button says so first.

Without the service, the player turns Spotify on and tells you the rest:
restart cliamp, choose Spotify there and press Enter.

A new sign-in uses the Spotify app built into cliamp, which everyone on cliamp
shares. Spotify rate-limits it at times, and your lists can then take a few
minutes to appear; the player tells you when that is happening. A Spotify
client ID of your own avoids it: see
[cliamp's Spotify docs](https://github.com/bjarneo/cliamp/blob/main/docs/spotify.md).

### Settings

Three settings go on the widget's entry in the bar layout in
`~/.config/omarchy/shell.json`, then `omarchy restart shell`:

```json
{ "id": "cliamp.miniplayer", "lyrics": false, "maxWidth": 300, "colors": "theme" }
```

| Setting | Default | What it does |
|---|---|---|
| `lyrics` | `true` | Whether the bar starts out showing the current lyric line while a song plays. <kbd>T</kbd> in the player switches, and that choice wins from then on |
| `maxWidth` | `220` | The widest the track (or lyric line) gets in the bar, in pixels |
| `colors` | `"album"` | What the player's colors start as: `"album"` or `"theme"`. <kbd>C</kbd> in the player switches, and that choice wins from then on |

### Bring your podcasts

Most podcast apps can export your subscriptions as an OPML file, and the player
imports it for you:

1. **Export it.** In **Pocket Casts**: Profile, then Settings, then Import &
   Export, then **Export OPML** (menu names vary a little between versions).
   Apple Podcasts, Overcast, AntennaPod and most others have an OPML export too.
2. **Import it.** Open the player's Shows tab (<kbd>Y</kbd>, then
   <kbd>Tab</kbd> to Podcasts), click **Import** (or <kbd>Ctrl</kbd>
   <kbd>O</kbd>) and pick the file.

A bar shows how far along it is ("Importing 7 of 10"), and you get a
notification when it's done, so you can close the player meanwhile. Shows you
already follow are skipped, and a feed cliamp can't read is listed, not fatal.
Only your list of shows comes across; which episodes you'd played stays in the
old app. cliamp remembers where you stop from here on.

From a script or a terminal, the same import is
`omarchy-shell cliamp.miniplayer importOpml /full/path/to/podcasts.opml`, or
`./setup.sh podcasts podcasts.opml` from the plugin's folder (that one works
without the player).

## Keyboard shortcuts

**Hold to peek:** hold a key that opens something (the player's shortcut,
<kbd>L</kbd> or <kbd>?</kbd>) and it shows only while you hold it. Tap it instead
to keep it open.

### Anywhere

Needs `./setup.sh keys`.

| Keys | Does |
|---|---|
| <kbd>Super</kbd> <kbd>Alt</kbd> <kbd>M</kbd> | open or close the player (hold to peek) |
| <kbd>Super</kbd> <kbd>Ctrl</kbd> <kbd>Alt</kbd> <kbd>M</kbd> | open straight to search |

### While the player is open

| Keys | Does |
|---|---|
| <kbd>Space</kbd> | play / pause |
| <kbd>←</kbd> <kbd>→</kbd> | seek 5 seconds |
| <kbd>N</kbd> <kbd>P</kbd> or <kbd>Shift</kbd> <kbd>←</kbd> <kbd>→</kbd> | next / previous track |
| <kbd>↑</kbd> <kbd>↓</kbd> | volume |
| <kbd>S</kbd> / <kbd>R</kbd> | shuffle / repeat |
| <kbd>F</kbd> | flip the cover to the tracklist (<kbd>↑</kbd> <kbd>↓</kbd> to pick, <kbd>Enter</kbd> to play) |
| <kbd>L</kbd> | lyrics (hold to peek) |
| <kbd>/</kbd> or <kbd>Ctrl</kbd> <kbd>F</kbd> | search; <kbd>/</kbd> again, on an empty box, closes it |
| <kbd>A</kbd> / <kbd>B</kbd> | the artist's page / the album's page (for a podcast, <kbd>B</kbd> opens the show) |
| <kbd>Q</kbd> / <kbd>Y</kbd> | the queue / the picked source's playlists, stations or shows |
| <kbd>Tab</kbd> / <kbd>Shift</kbd> <kbd>Tab</kbd> | the next / previous source's playlists (in search and the playlists sheet: switch source) |
| <kbd>C</kbd> | colors: the album's, or your theme's |
| <kbd>T</kbd> | the bar shows lyrics, or titles only |
| <kbd>O</kbd> | open cliamp |
| <kbd>?</kbd> | all shortcuts (hold to peek) |
| <kbd>Esc</kbd> | go back, then close |

**In search:** <kbd>↓</kbd> moves into the results (or your recent searches),
<kbd>Enter</kbd> plays or opens, <kbd>Del</kbd> forgets a recent search.

**In the queue and playlists:** <kbd>↑</kbd> <kbd>↓</kbd> pick, <kbd>Enter</kbd>
plays or opens, <kbd>Tab</kbd> goes from the queue to the playlists and then
through the sources (<kbd>Q</kbd> goes back to the queue), <kbd>Shift</kbd>
<kbd>↑</kbd> <kbd>↓</kbd> moves a track in the queue, <kbd>Del</kbd> removes it.

**Add to the queue:** <kbd>Shift</kbd> <kbd>Enter</kbd> on a song in search, an
album's or playlist's track, or a track on the back of the cover adds it to
the queue instead of playing it. It plays next; the Queue tab lists it under
the playing track, marked **Up next**.

**Episodes:** on a show's page in the Shows tab, <kbd>M</kbd> marks the picked
episode played or not, and <kbd>Shift</kbd> <kbd>M</kbd> marks it and all
older ones played.

**Podcasts and radio:** <kbd>Ctrl</kbd> <kbd>S</kbd> subscribes to (or
unsubscribes from) the show that's open or picked with the arrows, in search or
the Shows tab, and stars the station picked (in the Stations tab or search
results) or the one playing; in the Shows tab, <kbd>Ctrl</kbd> <kbd>O</kbd>
imports an OPML file.

**From scripts:** `omarchy-shell cliamp.miniplayer search` opens to search,
`omarchy-shell shell toggle cliamp.miniplayer` opens or closes the player,
`omarchy-shell cliamp.miniplayer isOpen` says whether it is open, and
`omarchy-shell cliamp.miniplayer importOpml <full path>` imports podcasts.

## Privacy and how it works

- The widget talks to cliamp on your machine, through cliamp's control socket and
  MPRIS. It never signs in to anything itself; Spotify goes through cliamp.
- Album covers are downloaded once per track (https only, up to 10 MB and 15
  seconds, saved at 640 px at most) into `~/.cache/cliamp.miniplayer`, keeping the
  50 most recent. The colors are read from them with ImageMagick.
- Radio and podcast searches are cliamp's own: the widget asks cliamp, and cliamp
  looks them up.
- Lyrics come from cliamp, which looks them up itself. With lyrics in the bar
  (the default), that happens for each song as it starts, player open or not.
- Recent searches, favorite stations cliamp can't keep itself, and which
  podcast episodes you've marked played stay on your machine, in
  `~/.local/state/cliamp.miniplayer`. Listening positions are read from
  cliamp's own `podcast_progress.json`.
- Track details (album, cover, station) come from `cliamp status`, which is always
  about the current track. cliamp's MPRIS data can keep the last song's album and
  cover when a radio stream starts, so it's only used for the title.
- **Pause on lock** asks the Omarchy shell whether the screen is locked
  (`omarchy-shell lock isLocked`), so it works with any lock screen. It only asks
  while music is playing.
- **Pause before sleep:** while music plays, the widget asks systemd for a short
  delay before sleep and pauses as soon as the laptop starts going to sleep.

## Troubleshooting

| Problem | Fix |
|---|---|
| Nothing in the bar | Make sure cliamp is running, and that the widget is on: `omarchy plugin enable cliamp.miniplayer` |
| No Spotify results or tracklist | cliamp isn't signed in to Spotify. Run `cliamp` and choose Spotify, or `cliamp spotify reset` to sign in again |
| A source is missing from the picker | The picker lists the sources cliamp has set up. Add one with `cliamp setup`, then reopen the player |
| The cover doesn't flip | Only albums (Spotify) and podcast episodes have a back; radio and channels don't |
| A change to the plugin's files doesn't show up | `omarchy restart shell` |

## Uninstall

```bash
~/.config/omarchy/plugins/cliamp.miniplayer/setup.sh remove   # only if you used the extras
omarchy plugin remove cliamp.miniplayer
```

## Credits

Built on [cliamp](https://github.com/bjarneo/cliamp) by bjarneo and the
[Omarchy](https://omarchy.org) shell.

## License

[MIT](LICENSE)

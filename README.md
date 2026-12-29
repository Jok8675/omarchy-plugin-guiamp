# guiamp

**Your music and podcasts in the Omarchy bar.**

guiamp puts the [cliamp](https://github.com/bjarneo/cliamp) terminal music
player in your Omarchy bar. The playing track sits beside the clock with a live
visualizer and the lyric being sung. Click it and a small player drops down,
in the colors of the album cover.

<p align="center"><img src="docs/bar-lyrics.gif" width="640" alt="Lyrics in the bar: each lyric line of The Clash's Lost in the Supermarket drops in beside the visualizer as the last one falls out"></p>

## Highlights

- **Lyrics as they're sung,** in the bar and in the player. Click a line to
  jump to it.
- **Album colors.** The player takes its colors from the cover, or from your
  Omarchy theme if you prefer (<kbd>C</kbd>). Light themes work too.
- **Flip the cover** to see the album's tracklist.
- **Search everything cliamp plays:** Spotify, internet radio, podcasts,
  SoundCloud, Mixcloud, your own files. <kbd>Tab</kbd> switches source.
- **Play now, or queue it.** A song from search plays right away and your
  album carries on after it. <kbd>Shift</kbd> <kbd>Enter</kbd> queues it to
  play next.
- **Podcasts:** subscribe, see what you've played and how much is left, and
  import your shows from another app.
- **Live radio** with favorites, the song on air and a LIVE timer.
- **All of it from the keyboard.** Hold <kbd>?</kbd> in the player to peek at
  every shortcut.
- **Quiet when you're away.** Music pauses when the screen locks and before
  the laptop sleeps.

<table align="center">
  <tr>
    <td align="center" width="33%"><img src="docs/player.png" alt="The dropdown: album cover, track, lyric line and controls"></td>
    <td align="center" width="33%"><img src="docs/flip.gif" alt="The cover flips over to the album's tracklist and back"></td>
    <td align="center" width="33%"><img src="docs/search.png" alt="Search results for Propagandhi on Spotify, with the source picker under the search box"></td>
  </tr>
  <tr>
    <td align="center"><b>The player</b></td>
    <td align="center"><b>Flip the cover</b></td>
    <td align="center"><b>Search any source</b></td>
  </tr>
  <tr>
    <td align="center"><img src="docs/lyrics.gif" alt="Holding L shows the full lyrics; letting go hides them"></td>
    <td align="center"><img src="docs/keys.gif" alt="Holding ? shows every keyboard shortcut; letting go hides them"></td>
    <td align="center"><img src="docs/radio.png" alt="Radio Paradise playing: the station's name, the song it's playing, and a pulsing LIVE mark"></td>
  </tr>
  <tr>
    <td align="center"><b>Lyrics</b> (<kbd>L</kbd>)</td>
    <td align="center"><b>Shortcuts</b> (<kbd>?</kbd>)</td>
    <td align="center"><b>Live radio</b></td>
  </tr>
</table>

<p align="center"><b>Your podcasts</b></p>

<table align="center">
  <tr>
    <td align="center" width="33%"><img src="docs/podcasts.png" alt="The Shows tab: a Latest episodes row above a wall of the covers of subscribed podcasts, three to a row, each with its name"></td>
    <td align="center" width="33%"><img src="docs/latest-episodes.png" alt="Latest episodes: the newest episodes from every subscribed show in one list, each with its show's cover, date, show name and length"></td>
  </tr>
  <tr>
    <td align="center"><b>Your shows</b></td>
    <td align="center"><b>Latest episodes</b></td>
  </tr>
</table>

<p align="center"><b>Every album sets its own colors</b></p>

<table align="center">
  <tr>
    <td align="center" width="33%"><img src="docs/player.png" alt="The player on The Clash's London Calling: a neutral dark background with the cover's green and pink"></td>
    <td align="center" width="33%"><img src="docs/album-at-peace.png" alt="The player on Propagandhi's At Peace: a dark navy background with a periwinkle border and progress bar from the painting's sky"></td>
    <td align="center" width="33%"><img src="docs/album-a-lesson-in-the-abuse.png" alt="The player on The Menzingers' A Lesson In The Abuse Of Information Technology: a dark olive background with the cover's mustard yellow"></td>
  </tr>
</table>

<p align="center"><b>Or it wears your theme</b></p>

<table align="center">
  <tr>
    <td align="center"><img src="docs/theme-white.png" alt="The player in the White theme: white background, black text, grey accents"></td>
    <td align="center"><img src="docs/theme-tokyo-night.png" alt="The player in the Tokyo Night theme: dark blue with a periwinkle accent"></td>
    <td align="center"><img src="docs/theme-gruvbox.png" alt="The player in the Gruvbox theme: dark grey with a teal accent"></td>
    <td align="center"><img src="docs/theme-catppuccin.png" alt="The player in the Catppuccin theme: dark navy with a light blue accent"></td>
    <td align="center"><img src="docs/theme-rose-pine.png" alt="The player in the Rose Pine theme: a cream background with dark text and a teal accent"></td>
    <td align="center"><img src="docs/theme-matte-black.png" alt="The player in the Matte Black theme: near-black with an orange accent"></td>
  </tr>
  <tr>
    <td align="center"><sub>White</sub></td>
    <td align="center"><sub>Tokyo Night</sub></td>
    <td align="center"><sub>Gruvbox</sub></td>
    <td align="center"><sub>Catppuccin</sub></td>
    <td align="center"><sub>Rose Pine</sub></td>
    <td align="center"><sub>Matte Black</sub></td>
  </tr>
</table>

## Install

You need [Omarchy](https://omarchy.org) with shell plugins (built and tested on
4.5) and [cliamp](https://github.com/bjarneo/cliamp) 3.0 or newer, which does
the playing (`cliamp --version`; cliamp 2 speaks an older protocol, which this
version of guiamp no longer reads).
Everything else the plugin uses already comes with Omarchy: `curl` and
ImageMagick for covers and their colors, `systemd-inhibit` and `gdbus` to pause
before sleep, `notify-send`, `tmux` to keep cliamp playing in the background,
and `jq` for `setup.sh podcasts`.

```bash
omarchy plugin add https://github.com/Jok8675/omarchy-plugin-guiamp.git --enable
```

When it asks where to put it in the bar, beside the clock works well. That's
the whole setup:

- **cliamp starts by itself** and keeps playing in the background, with no
  window to leave open (see [cliamp in the background](#cliamp-in-the-background)).
- **Click the note in the bar** to open the player, and search for something
  to play.
- **The player asks once** whether to add its two
  [desktop shortcuts](#keyboard-shortcuts). Nothing in your Hyprland config
  is touched unless you say yes.

Radio, podcasts and cliamp's own channels work straight away. Spotify (Premium
only) is set up from the player: see [Connecting Spotify](#connecting-spotify).

## In the bar

<p align="center"><img src="docs/bar.gif" width="560" alt="The bar widget: a note, the live visualizer and the playing track, next to the clock"></p>

- The playing track with a live visualizer. While a song plays, the lyric
  being sung takes the title's place. Press <kbd>T</kbd> in the player for
  titles only.
- Click opens the player, right-click hides or shows the text (the note and
  visualizer stay), middle-click skips, scroll changes the volume.
- While nothing plays the widget is only its note. A few seconds after a
  pause or the end of the queue the track's name folds away, and it comes
  back with the music. To keep the name in the bar while paused, set
  `alwaysShow` (see [Settings](#settings)).

## Sources

The player works with every source cliamp has set up. They sit at the top of
search and of the library, each with its name. A few sources are a row; more
than fit become a wheel, with the one you're on in the middle and the others
running off to either side and round again. Click one, scroll over them, or
press <kbd>Tab</kbd>, and the lists slide over to that source. The number row
goes straight to one: <kbd>1</kbd> is the first source on the wheel,
<kbd>2</kbd> the second, up to <kbd>9</kbd>, and its library opens. In search
a digit is part of what you type, so there it is <kbd>Alt</kbd> with the
number.

**Hide the ones you don't use:** the button in the top left corner (or
<kbd>Ctrl</kbd> <kbd>E</kbd>) shows every source as a button. Click one to
take it off the wheel, out of search, the library and <kbd>Tab</kbd>; click it
again to bring it back. One source always stays.

**Put them in your order:** in the same view, drag a source onto another's
place, or pick it with the arrows and move it with <kbd>Shift</kbd>
<kbd>←</kbd> <kbd>→</kbd>. The order is the wheel's, <kbd>Tab</kbd>'s and the
number keys', and the first source is where the library opens.

**Nothing to play?** The dropdown opens on the library instead of an empty
player.

| Source | Search finds | The playlists sheet shows |
|---|---|---|
| **Spotify** | artists, songs and albums | your playlists, liked songs and saved albums |
| **Radio** | stations, by name, genre or country | your favorites, stations near you, and the most popular stations |
| **Podcasts** | shows, which open to their episodes | your subscriptions, then the top shows |
| **cliamp radio** | (not searchable) | cliamp's free music channels: Lofi, Synthwave, … |
| **Local** | your music files | cliamp's own playlists, like Recently Played |
| **SoundCloud** | tracks | trending and genre lists |
| **Mixcloud** | shows and mixes | discover lists and recent shows |

SoundCloud and Mixcloud need no account. Since cliamp 3 they come as cliamp
plugins: install them with `cliamp plugins install` (see cliamp's plugin docs)
and restart cliamp. Other cliamp sources (Tidal, Qobuz, YouTube Music, Bandcamp, Navidrome,
Jellyfin, Plex, Emby, …) appear in the picker once you add them to cliamp, but
haven't been tested.

## Playing and the queue

- **A track in an album or playlist** plays that album or playlist from there.
- **A song from search** plays right away, and what you were listening to
  carries on after it.
- **Add to queue** with the button on a hovered track, or <kbd>Shift</kbd>
  <kbd>Enter</kbd>. Queued songs play next in the order you added them, leave
  the queue once played, and stay queued when you start another album.
- **The queue** (<kbd>Q</kbd>) shows what's coming, with queued songs right
  under the playing one. Jump to a track, reorder or remove. It is a page of
  its own, one button away from the library (<kbd>Y</kbd>) and back.
- **When something won't play** (no connection, a file that's gone, Spotify
  refusing a track), a note at the bottom of the player says why in plain
  words, with a button to try again; hover it for cliamp's own message. With
  the player closed it comes as a notification.

## Podcasts and radio

- **Episodes** are listed newest first; older ones load as you scroll. One you've
  started says how much is left, one you've finished gets a check.
  <kbd>M</kbd> marks an episode played or not, <kbd>Shift</kbd> <kbd>M</kbd>
  marks it and every older one. **Hide played** leaves only what's left to
  hear.
- **Subscribe** with the button beside a show, or <kbd>Ctrl</kbd> <kbd>S</kbd>.
- **Your shows are a wall of covers** at the top of the Shows tab. Click one
  for its episodes, or move over them with the arrow keys.
- **Latest episodes**, above the covers, is one list of the newest episodes
  from all your shows, newest first, each with its show's cover and the same
  played marks as a show's own page. It asks cliamp for each show's newest few, so the first look
  takes a few seconds.
- **Import from another app:** export your subscriptions as OPML (Pocket
  Casts: Profile, Settings, Import & Export, Export OPML), then click
  **Import** in the Shows tab, or press <kbd>Ctrl</kbd> <kbd>O</kbd>. Shows
  you already follow are skipped. Each show is looked up by name in cliamp's
  podcast directory, so a private or unlisted feed can't be imported; the
  ones it couldn't find are named at the end. Only the list of shows comes
  across, not which episodes you had played.
- **Radio** shows the station, the song on air and how long you've listened.
  Star a station (or <kbd>Ctrl</kbd> <kbd>S</kbd>) and it's listed first in the
  Stations tab.

## Keyboard shortcuts

Hold a key that opens something (the player's shortcut, <kbd>L</kbd> or
<kbd>?</kbd>) and it shows only while you hold it. Tap it to keep it open.

| Keys | Does |
|---|---|
| <kbd>Super</kbd> <kbd>Alt</kbd> <kbd>M</kbd> | open or close the player, from anywhere |
| <kbd>Super</kbd> <kbd>Ctrl</kbd> <kbd>Alt</kbd> <kbd>M</kbd> | open straight to search, from anywhere |
| <kbd>Space</kbd> | play / pause |
| <kbd>←</kbd> <kbd>→</kbd> | seek 5 seconds |
| <kbd>N</kbd> <kbd>P</kbd> or <kbd>Shift</kbd> <kbd>←</kbd> <kbd>→</kbd> | next / previous track |
| <kbd>↑</kbd> <kbd>↓</kbd> | volume (cliamp's only, not your system's) |
| <kbd>S</kbd> / <kbd>R</kbd> | shuffle / repeat |
| <kbd>F</kbd> | flip the cover to the tracklist |
| <kbd>L</kbd> | lyrics |
| <kbd>/</kbd> or <kbd>Ctrl</kbd> <kbd>F</kbd> | search |
| <kbd>A</kbd> / <kbd>B</kbd> | the artist's page / the album's or show's page |
| <kbd>Q</kbd> / <kbd>Y</kbd> | the queue / the source's playlists, stations or shows |
| <kbd>Tab</kbd> / <kbd>Shift</kbd> <kbd>Tab</kbd> | next / previous source |
| <kbd>1</kbd> – <kbd>9</kbd> | that source on the wheel, and its library (<kbd>Alt</kbd> with it in search) |
| <kbd>Ctrl</kbd> <kbd>E</kbd> | hide, show or reorder sources (in search and the library) |
| <kbd>C</kbd> | colors: the album's, or your theme's |
| <kbd>T</kbd> | the bar shows lyrics, or titles only |
| <kbd>O</kbd> | open cliamp |
| <kbd>?</kbd> | all shortcuts |
| <kbd>Esc</kbd> | go back, then close |

In lists and search:

| Keys | Does |
|---|---|
| <kbd>↑</kbd> <kbd>↓</kbd> | pick a row |
| <kbd>Enter</kbd> | play or open it |
| <kbd>Shift</kbd> <kbd>Enter</kbd> | add it to the queue |
| <kbd>Shift</kbd> <kbd>↑</kbd> <kbd>↓</kbd> | move a track in the queue |
| <kbd>Del</kbd> | remove a track from the queue, or forget a recent search |
| <kbd>Ctrl</kbd> <kbd>S</kbd> | subscribe to the show, or star the station |
| <kbd>Ctrl</kbd> <kbd>O</kbd> | import podcasts (Shows tab) |
| <kbd>M</kbd> / <kbd>Shift</kbd> <kbd>M</kbd> | mark an episode played / it and all older ones |

The two <kbd>Super</kbd> shortcuts work anywhere on the desktop, so they
live in your Hyprland config. The player offers to add them the first time it opens: **Add
shortcuts** puts them in `~/.config/hypr/bindings.lua` (keeping a backup of
the file), **Not now** leaves it alone and doesn't ask again. To add or remove
them later, from the plugin's folder (`~/.config/omarchy/plugins/jok.guiamp`):

```bash
./setup.sh keys      # add the two desktop shortcuts
./setup.sh remove    # take them out again
```

## cliamp in the background

guiamp runs cliamp in a hidden session, so the music doesn't need a window:

- It starts when the bar loads, and again whenever you open the player and
  cliamp isn't running. If cliamp is already open in a terminal of your own,
  that one is used and left alone.
- **Open cliamp** in the player (or <kbd>O</kbd>) shows that same cliamp in a
  terminal. Closing the terminal doesn't stop the music.
- cliamp works out its visualizer only while its own screen shows the
  player, and it starts on its browse page. When the bar's bars stand still
  during a song, guiamp switches that hidden screen back to the player. It
  leaves the screen alone while a terminal shows cliamp.
- While cliamp isn't playing, guiamp quits it when the player is closed:
  a minute after it's left with nothing loaded, ten minutes after a pause.
  Even stopped, cliamp keeps its audio output open and plays silence, which
  keeps the speakers awake and costs battery. The queue is saved first, and
  when you next open the player cliamp starts again with it, paused where it
  was. Until then the media keys have no player to talk to. A terminal
  showing cliamp keeps it running.
- Quit cliamp with <kbd>q</kbd> and a fresh one is back two seconds later.
  To stop it until you next use the player, run `bin/cliamp-session stop`
  from the plugin's folder. It ends by itself when you log out.
- Nothing is installed for this: the session is a temporary systemd user
  service (`guiamp-cliamp`) that exists only while it runs.
- To look after cliamp yourself instead, set `"background": false` (see
  [Settings](#settings)).

If you installed the background service with an earlier version's
`./setup.sh service`, it keeps doing this job and guiamp leaves it in charge.
`./setup.sh remove` takes it out, and guiamp takes over from then on.

## Setup and settings

### Connecting Spotify

Pick **Spotify** in the player's source row. If cliamp doesn't have it yet, or
has been signed out, the player offers **Set up Spotify** or **Sign in to
Spotify**.

That one button does everything: it turns Spotify on in cliamp's config
(backing the file up), restarts cliamp and opens Spotify's sign-in page in
your browser. Restarting cliamp stops the music and clears the queue, and the
button says so first. If cliamp is running in a terminal of your own instead
of guiamp's background session, the player turns Spotify on and tells you the
rest.

A new sign-in uses the Spotify app built into cliamp, which everyone on cliamp
shares. Spotify rate-limits it at times, and your lists can then take a few
minutes to appear. A client ID of your own avoids that: see
[cliamp's Spotify docs](https://github.com/bjarneo/cliamp/blob/main/docs/spotify.md).

### Settings

These go on the widget's entry in the bar layout in
`~/.config/omarchy/shell.json`, then `omarchy restart shell`:

```json
{ "id": "jok.guiamp", "lyrics": false, "maxWidth": 300, "colors": "theme", "alwaysShow": true, "background": false }
```

| Setting | Default | What it does |
|---|---|---|
| `lyrics` | `true` | Whether the bar starts out showing lyric lines. <kbd>T</kbd> in the player switches, and that choice wins from then on |
| `maxWidth` | `220` | The widest the track title gets in the bar, in pixels. Lyric lines also use free space beside the widget |
| `alwaysShow` | `false` | Keep the track's name in the bar while paused, instead of folding the widget down to its note |
| `background` | `true` | Whether guiamp starts cliamp itself and keeps it running in the background. With `false`, you run cliamp |
| `colors` | `"album"` | What the player's colors start as: `"album"` or `"theme"`. <kbd>C</kbd> switches, and that choice wins from then on |

### From scripts

```bash
omarchy-shell shell toggle jok.guiamp                # open or close the player
omarchy-shell jok.guiamp search                      # open straight to search
omarchy-shell jok.guiamp isOpen                      # "true" or "false"
omarchy-shell jok.guiamp importOpml /full/path.opml  # import podcasts
```

And from the plugin's folder, without opening the player:

```bash
./setup.sh podcasts <file.opml>   # import podcasts
bin/cliamp-session restart        # start cliamp afresh
```

## Privacy

- The widget talks only to cliamp on your machine. It never signs in to
  anything itself; Spotify, radio and podcast lookups, and lyrics all go
  through cliamp.
- Album covers are downloaded once per track (https only) into
  `~/.cache/jok.guiamp`, keeping the 50 most recent.
- The covers of your subscribed podcasts are loaded when the Shows tab shows
  them, from the address cliamp saved with each subscription (https only).
- Recent searches, favorite stations cliamp can't keep itself, episodes
  you've marked played and the sources you've hidden or moved stay on your
  machine, in `~/.local/state/jok.guiamp`.
- With lyrics in the bar (the default), cliamp looks up lyrics for each song
  as it starts, whether the player is open or not.

## Troubleshooting

| Problem | Fix |
|---|---|
| Nothing in the bar | Make sure the widget is on: `omarchy plugin enable jok.guiamp` |
| Only the note, and the player says nothing is playing | Nothing is playing yet: open the player and search. If the lists stay empty, cliamp isn't running: check that `cliamp` and `tmux` are installed, then reopen the player |
| No Spotify results or tracklist | cliamp isn't signed in to Spotify. Run `cliamp` and choose Spotify, or `cliamp spotify reset` to sign in again |
| A source is missing from the picker | The picker lists the sources cliamp has set up. Add one with `cliamp setup`, then reopen the player |
| Only Spotify in the picker, and nothing else loads | cliamp is older than 3.0: update it (`cliamp --version`) |
| The bars in the bar stand still while music plays | cliamp is on a browse page, where it skips the visualizer. guiamp puts it back on the player within a few seconds, but not while cliamp is open in a terminal: there, press <kbd>Esc</kbd> until the player shows |
| "Couldn't play …" | The note says why. The full message is in `~/.config/cliamp/cliamp.log` |
| The cover doesn't flip | Only albums and podcast episodes have a back; radio and channels don't |
| A change to the plugin's files doesn't show up | `omarchy restart shell` |

## Uninstall

```bash
cd ~/.config/omarchy/plugins/jok.guiamp
./setup.sh remove          # the desktop shortcuts, if you added them
bin/cliamp-session stop    # the background cliamp (or it ends when you log out)
omarchy plugin remove jok.guiamp
rm -rf ~/.local/state/jok.guiamp ~/.cache/jok.guiamp   # its saved state and cover cache
```

cliamp and its settings are left alone. If you used **Set up Spotify**, the
copy of cliamp's config from before is beside it as `config.toml.bak.*`.

## Credits

Built on [cliamp](https://github.com/bjarneo/cliamp) by bjarneo and the
[Omarchy](https://omarchy.org) shell. Unofficial: a community plugin, not
affiliated with Omarchy, 37signals, cliamp or Spotify.

## License

[MIT](LICENSE)

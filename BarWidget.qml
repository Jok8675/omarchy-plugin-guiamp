import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import qs.Ui
import qs.Commons
import qs.Commons as Commons

// cliamp in the bar: its icon and the playing track's name; the album art
// is in the dropdown. Reads cliamp's own MPRIS player only, so other players never
// show up here.
//
//   left click    open / close the dropdown
//   right click   hide / show the title (or lyric) text
//   middle click  next track
//   scroll        cliamp volume up / down
//   ? in the dropdown   keys cheatsheet
//   Q / Y in the dropdown   queue / playlists (or stations, shows, channels)
//   Tab in browse / search   next cliamp source
//   1-9 in the dropdown      that source (Alt+1-9 while typing)
//   Ctrl+P / Ctrl+E          source switcher / manage sources popover
//
// Spotify, radio, podcasts, cliamp's channels and local playlists all play
// here: whatever sources cliamp has set up (see "sources" below).
BarWidget {
  id: root
  moduleName: "jok.guiamp"

  // ---- player ------------------------------------------------------------

  readonly property var players: Mpris.players ? Mpris.players.values : []
  readonly property var player: {
    for (var i = 0; i < players.length; i++) {
      var p = players[i]
      if (p && String(p.dbusName || "").toLowerCase().endsWith(".cliamp")) return p
    }
    return null
  }

  // cliamp's MPRIS keeps the last track's title, cover and the rest once it
  // has nothing loaded (stopped, the queue cleared). `cliamp status` tells
  // that apart from a stop with a track still there, so the track's details
  // are read through trackPlayer: the player while it has a track, null
  // when it has none.
  readonly property bool stopped: !player || player.playbackState === MprisPlaybackState.Stopped
  property bool statusRead: false
  property bool cliampReady: false
  property int statusRetries: 0
  readonly property bool unloaded: stopped && statusRead && !nowTrack.path && !(trackIndex >= 0) && !(trackTotal > 0)
  readonly property var trackPlayer: unloaded ? null : player
  onStoppedChanged: refreshStatus()
  onPlayerChanged: {
    if (player) {
      statusRetries = 0
      sourcesRetries = 0
      refreshSoon.restart()
      if (!sourcesLoaded) sourcesRetry.restart()
    } else {
      cliampReady = false
      statusSeekable = false
      clearSeek()
    }
  }

  readonly property string title: trackPlayer ? showText(trackPlayer.trackTitle || "") : ""
  // cliamp's MPRIS metadata keeps any field a new track doesn't set: a radio
  // stream inherits the last song's album, cover and length. So past the
  // title, the track comes from `cliamp status` once that describes the same
  // track (by path); until then MPRIS is only trusted for Spotify tracks,
  // which always set every field.
  readonly property bool nowFresh: currentPath !== "" && nowTrack.path === currentPath
  readonly property bool mprisTrusted: currentPath === "" || /^spotify:/.test(currentPath)
  readonly property string artist: nowFresh ? String(nowTrack.artist || "")
    : mprisTrusted && trackPlayer ? cleanText(trackPlayer.trackArtist || "") : ""
  readonly property string album: {
    var a = nowFresh ? String(nowTrack.album || "") : mprisTrusted && trackPlayer ? cleanText(trackPlayer.trackAlbum || "") : ""
    return a === "-" ? "" : a   // cliamp radio's placeholder for no album
  }
  // A live stream (internet radio): no length, no seeking.
  readonly property bool isLive: nowFresh && nowTrack.live === true
  // A station's stream names it only with its first song title; until then
  // (or if it never does) the name it was played under stands in.
  readonly property string station: {
    if (!nowFresh) return ""
    var s = String(nowTrack.station || "")
    if (s === "" && isLive && nowTrack.provider_meta && typeof nowTrack.provider_meta === "object")
      s = String(nowTrack.provider_meta["radio.name"] || "").slice(0, 200)
    return s
  }

  // Some Spotify metadata carries Windows-1252 punctuation as raw C1 control
  // codes (0x92 for ’ and so on), which no font can draw: they show as the
  // missing-glyph box. Map them back to what they meant; drop the rest.
  readonly property var cp1252: ({
    0x80: "€", 0x82: "‚", 0x83: "ƒ", 0x84: "„", 0x85: "…", 0x86: "†", 0x87: "‡",
    0x88: "ˆ", 0x89: "‰", 0x8A: "Š", 0x8B: "‹", 0x8C: "Œ", 0x8E: "Ž",
    0x91: "‘", 0x92: "’", 0x93: "“", 0x94: "”", 0x95: "•", 0x96: "–", 0x97: "—",
    0x98: "˜", 0x99: "™", 0x9A: "š", 0x9B: "›", 0x9C: "œ", 0x9E: "ž", 0x9F: "Ÿ"
  })
  function cleanText(t) {
    t = String(t)
    if (!/[\u0080-\u009f]/.test(t)) return t
    return t.replace(/[\u0080-\u009f]/g, function(c) { return root.cp1252[c.charCodeAt(0)] || "" })
  }
  // Text to show: some stations and feeds send titles with HTML entities
  // still in them ("Keep Comin&apos; Up").
  readonly property var entities: ({ amp: "&", apos: "'", quot: '"', lt: "<", gt: ">", nbsp: " " })
  function showText(t) {
    t = cleanText(t)
    if (t.indexOf("&") < 0) return t
    return t.replace(/&(#x[0-9a-f]{1,5}|#\d{1,6}|[a-z]{2,4});/gi, function(m, e) {
      if (e.charAt(0) !== "#") return root.entities[e.toLowerCase()] || m
      var n = e.charAt(1).toLowerCase() === "x" ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10)
      return n >= 32 && n <= 0x10FFFF && (n < 0xD800 || n > 0xDFFF) ? String.fromCodePoint(n) : m
    })
  }
  // Every string in parsed cliamp output, cleaned in place; names and titles
  // as text to show, the rest (paths, ids, URLs) left exact.
  readonly property var shownKeys: ({ title: 1, artist: 1, album: 1, station: 1, stream_title: 1, name: 1, text: 1, genre: 1, section: 1 })
  function cleanJson(o, key) {
    if (typeof o === "string") return shownKeys[key] ? showText(o) : cleanText(o)
    if (Array.isArray(o)) { for (var i = 0; i < o.length; i++) o[i] = cleanJson(o[i], key) }
    else if (o && typeof o === "object") { for (var k in o) o[k] = cleanJson(o[k], k) }
    return o
  }
  readonly property string artUrl: nowFresh ? (typeof nowTrack.album_art_url === "string" ? nowTrack.album_art_url : "")
    : mprisTrusted && trackPlayer ? (trackPlayer.trackArtUrl || "") : ""
  readonly property bool hasTrack: title !== ""
  readonly property bool isPlaying: !!player && !!player.isPlaying
  // The track's name is in the bar only while cliamp plays. Paused or
  // stopped, the tile folds down to its note after a moment (so a track
  // change or a quick pause doesn't make the bar jump) and opens out again
  // with the music, or while the dropdown is open. "alwaysShow": true on the
  // widget's shell.json entry keeps the name there.
  readonly property bool alwaysShow: String(setting("alwaysShow", false)) === "true"
  readonly property bool labelOn: alwaysShow || isPlaying || popupOpen || idleHold.running
  Timer { id: idleHold; interval: 4000 }
  readonly property bool showLabel: hasTrack && !root.vertical && labelOn

  // ---- pause on lock -----------------------------------------------------
  // Music never plays behind the lock screen. Whatever plugin draws the lock,
  // the shell answers `lock isLocked`; it is only asked while cliamp plays.
  // Except while $XDG_RUNTIME_DIR/lid-finish exists: something (a "finish
  // with the lid closed" switch) asked for what's playing to play to its end,
  // and closing the lid locks the screen.

  Timer {
    interval: 1500
    repeat: true
    triggeredOnStart: true
    running: root.isPlaying
    onTriggered: if (!lockCheck.running) lockCheck.running = true
  }

  Process {
    id: lockCheck
    command: ["sh", "-c", '[ -e "${XDG_RUNTIME_DIR:-/tmp}/lid-finish" ] && echo false || exec omarchy-shell lock isLocked']
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (text.trim() === "true" && root.isPlaying && root.player) root.player.pause()
      }
    }
  }

  // Closing the lid locks and suspends within a fraction of a second, before
  // the check above runs, so the music would pick up again on wake. While
  // cliamp plays, hold a sleep delay and pause it as soon as logind announces
  // sleep; exiting releases the delay. pdeathsig cleans up if the shell stops it.
  Process {
    id: sleepPause
    // A binding only (assigning to it would drop it): off for a moment
    // after each exit, then back on watch if something is still playing.
    running: root.isPlaying && !sleepPauseRestart.running
    command: ["systemd-inhibit", "--what=sleep", "--mode=delay", "--who=cliamp",
      "--why=Pause music before sleep",
      "setpriv", "--pdeathsig", "TERM", "bash", "-c",
      'coproc M { exec setpriv --pdeathsig TERM gdbus monitor --system --dest org.freedesktop.login1 --object-path /org/freedesktop/login1; }\n'
      + 'while IFS= read -r line <&"${M[0]}"; do\n'
      + '  if [[ $line == *PrepareForSleep*true* ]]; then cliamp pause >/dev/null 2>&1; kill "$M_PID"; exit 0; fi\n'
      + 'done']
    onExited: if (root.isPlaying) sleepPauseRestart.restart()
  }
  Timer { id: sleepPauseRestart; interval: 2000 }

  // ---- cliamp status (shuffle, repeat, position) ---------------------------

  property bool popupOpen: false
  property real position: 0
  property real duration: 0
  property bool statusSeekable: false
  readonly property bool canSeekTrack: !isLive && ((!!player && player.canSeek) || statusSeekable)
  property bool shuffle: false
  property string repeatMode: "Off"
  property int year: 0
  property int trackIndex: -1
  property int trackTotal: 0
  property int trackNumber: 0
  property var nowTrack: ({})       // the playing track, as `cliamp status` has it
  property string nowPlaylist: ""   // what cliamp loaded it from, e.g. "cliamp:lofi"
  property int staleTries: 0
  property real volumeDb: 0
  property bool volumeDragging: false

  // cliamp's own volume, in dB. The slider maps 0-100% onto minDb..0 dB,
  // which is close to how loud it sounds; cliamp's +6 dB boost is left out.
  readonly property real minDb: -50
  readonly property real volumePct: Math.max(0, Math.min(100, (volumeDb - minDb) / -minDb * 100))
  function pctToDb(p) { return minDb + (-minDb) * Math.max(0, Math.min(100, p)) / 100 }
  property real pendingDb: NaN

  function setVolumePct(p) {
    volumeDb = pctToDb(p)
    pendingDb = Math.round(volumeDb * 10) / 10
    if (!volumeSend.running) volumeSend.start()
  }

  // omarchy-shell jok.guiamp search: open the dropdown straight to search
  // (bound to SUPER + CTRL + ALT + M). Again while searching closes it.
  function openToSearch() {
    if (popupOpen && listsOpen && listsTab === "playlists" && (searchField.activeFocus || searchMode)) { close(); return }
    openingToSearch = true
    popupOpen = true
    openingToSearch = false
    Qt.callLater(openSearch)
  }
  property bool openingToSearch: false

  // With nothing to play, the dropdown opens on the library instead of an
  // empty player. Decided as it opens from what is known, and once more when
  // cliamp's status (read as it opens) is in, if the player is still all
  // that shows.
  property bool openCheckDue: false
  function browseIfIdle() {
    if (!popupOpen || hasTrack || listsOpen || flipped || lyricsOpen || chaptersOpen || keysOpen) return
    listsTab = "playlists"
    listsOpen = true
  }

  ShellIpc {
    target: "jok.guiamp"
    function search() { root.openToSearch() }
    function toggle() { root.popupOpen = !root.popupOpen }
    // omarchy-shell jok.guiamp isOpen: "true" while the dropdown is open.
    function isOpen(): string { return root.popupOpen ? "true" : "false" }
    // The open/close hotkey's release (see ~/.config/hypr/bindings.lua): a
    // hold past hotkeyPeekMs was a peek, so the dropdown closes again.
    // releaseAt gets the time the key came up (date +%s%3N in the binding);
    // release, from shortcuts added before that, is timed as it arrives.
    function releaseAt(ms: string): void { root.peekRelease(Number(ms)) }
    function release() { root.peekRelease(0) }
    // omarchy-shell jok.guiamp importOpml /path/to/podcasts.opml
    function importOpml(path: string): void { root.importFile(path) }
  }

  // When the dropdown last opened, for telling a hotkey peek from a tap.
  // Timed from when the key came up, not from when the release gets here:
  // opening keeps the shell busy for a moment (longer while lists load), and
  // that wait made a quick tap look like a hold, so the dropdown flashed open
  // and shut. The hotkey is a chord, often held a little longer than a key in
  // the player, hence a longer limit than keysPeekMs.
  property real popupOpenedAt: 0
  readonly property int hotkeyPeekMs: 500
  function peekRelease(upAt) {
    var held = (upAt > 0 ? upAt : Date.now()) - popupOpenedAt
    if (popupOpen && popupOpenedAt > 0 && held >= hotkeyPeekMs) {
      console.info("guiamp: hotkey held " + Math.round(held) + " ms, a peek: closing")
      popupOpen = false
    }
    popupOpenedAt = 0
  }

  // Shape the shell's summon/hide/toggle routing looks for.
  readonly property bool opened: popupOpen
  function open() { popupOpen = true }
  function close() { popupOpen = false }

  function parseStatus(raw) {
    var s
    try { s = root.cleanJson(JSON.parse(String(raw || ""))) } catch (e) { return }
    // cliamp 3's state: player, track (null when nothing is loaded), queue
    // and settings.
    if (!s || !s.player || typeof s.player !== "object") return
    var q = s.queue && typeof s.queue === "object" ? s.queue : ({})
    var set = s.settings && typeof s.settings === "object" ? s.settings : ({})
    statusRead = true
    statusRetries = 0
    statusRetry.stop()
    var justReady = !cliampReady
    cliampReady = true
    statusSeekable = s.player.seekable === true
    var holdPos = seeking || Date.now() < seekHoldUntil
    if (!holdPos) {
      position = Number(s.player.position) || 0
      positionAt = Date.now()
    }
    duration = Number(s.player.duration) || 0
    if (!holdPos && chapters.length > 0) updateChapter()
    shuffle = q.shuffle === true
    // off, all or one; shown as Off, All, One.
    var rp = String(q.repeat || "off")
    repeatMode = rp.charAt(0).toUpperCase() + rp.slice(1)
    year = s.track ? (Number(s.track.year) || 0) : 0
    trackNumber = s.track ? (Number(s.track.track_number) || 0) : 0
    trackIndex = isFinite(Number(q.index)) ? Number(q.index) : -1
    trackTotal = Number(q.length) || 0
    nowTrack = s.track && typeof s.track === "object" ? s.track : ({})
    nowPlaylist = typeof q.source === "string" ? q.source : ""
    if (!volumeDragging && !volumeSend.running && isFinite(Number(set.volume))) volumeDb = Number(set.volume)
    // cliamp answered before it switched tracks: ask again shortly.
    if (currentPath !== "" && nowTrack.path !== currentPath && staleTries < 8) {
      staleTries++
      refreshSoon.restart()
    }
    if (openCheckDue) {
      openCheckDue = false
      browseIfIdle()
    }
    if (justReady) onCliampReady()
  }

  function onCliampReady() {
    sourcesRetries = 0
    loadSources()
    if (popupOpen) {
      loadSubs()
      loadFavs()
      if (listsOpen) {
        if (listsTab === "queue" && !queueListProc.running) refreshQueue()
        else if (listsTab === "playlists" && !openPlaylist && !playlistsProc.running) loadPlaylists()
      } else if ((sourcesLoaded || sources.length > 1) && !playlistsProc.running) {
        loadPlaylists()
      }
      if (hasPodcastSubs) ensureLatest()
      wantLyrics()
      wantChapters()
      loadBack()
    }
  }

  function refreshStatus() {
    if (!statusProc.running) statusProc.running = true
  }

  function cliamp(args) {
    Quickshell.execDetached(["cliamp"].concat(args))
    refreshSoon.restart()
  }

  // ---- cliamp in the background ---------------------------------------------
  //
  // cliamp plays from a hidden tmux session, so no window has to stay open
  // for the music. The widget starts that session itself (bin/cliamp-session)
  // when the bar loads and when the dropdown opens with no cliamp around;
  // cliamp already running in a terminal is left alone. Once started the
  // session looks after itself (it comes back when cliamp is quit, and ends
  // at logout), so a session stopped by hand stays stopped until the widget
  // is used again. "background": false on the widget's shell.json entry
  // turns this off.
  function pluginFile(rel) { return decodeURIComponent(String(Qt.resolvedUrl(rel)).replace(/^[a-z]+:\/\//, "")) }
  readonly property string openScript: pluginFile("bin/cliamp-open")
  readonly property string sessionScript: pluginFile("bin/cliamp-session")
  // A cliamp call with its result on one line; long lists a page a line.
  readonly property string callScript: pluginFile("bin/cliamp-call")
  readonly property string chaptersScript: pluginFile("bin/podcast-chapters")
  readonly property string setupScript: pluginFile("setup.sh")
  readonly property bool background: String(setting("background", true)) !== "false"
  function ensureCliamp() {
    if (background && !player) Quickshell.execDetached([sessionScript, "ensure"])
  }
  // A moment after loading, once the settings and cliamp's player are in.
  Timer { id: ensureSoon; interval: 3000; running: true; onTriggered: root.ensureCliamp() }
  // A cliamp that isn't playing still holds its audio output open, playing
  // silence, and that keeps the speakers and the audio chip awake (about
  // 0.7 W on battery). So with the dropdown closed the session is quit a
  // minute after cliamp is left with nothing loaded, and ten minutes after a
  // pause, the queue saved first (cliamp-session idle-stop checks again, and
  // puts the queue back when the session next starts). Opening the dropdown
  // starts it again (ensureCliamp).
  readonly property bool idleQuitDue: background && !!player && !isPlaying && !popupOpen
  Timer {
    id: idleQuit
    interval: root.unloaded ? 60000 : 600000
    running: root.idleQuitDue
    onTriggered: root.quitIdle()
  }
  function quitIdle() {
    if (!idleQuitDue) return
    if (unloaded) {
      Quickshell.execDetached([sessionScript, "idle-stop"])
      return
    }
    withQueue(function(q) {
      if (!q || !q.tracks.length || !root.idleQuitDue) return
      var params = { provider: "local", playlist: "guiamp-resume", tracks: q.tracks }
      Quickshell.execDetached([root.sessionScript, "idle-stop", JSON.stringify(params), String(Math.max(0, q.index))])
    })
  }

  function openCliamp() {
    close()
    Quickshell.execDetached(background ? [root.openScript] : [root.openScript, "plain"])
  }

  // ---- desktop shortcuts, offered once ---------------------------------------
  //
  // Super + Alt + M (open, hold to peek) and Super + Ctrl + Alt + M (search)
  // live in ~/.config/hypr/bindings.lua, which is the user's file: the
  // dropdown asks once, and "Add shortcuts" runs `setup.sh keys` (it backs
  // the file up first). The answer is kept in <stateDir>/shortcuts.
  property bool bindsKnown: false      // Hyprland's shortcuts have been read
  property var keysTaken: []           // what else already uses those keys
  property string keysAnswer: ""       // "", "later" or "added"
  property bool keysAnswerRead: false
  property string keysAddState: ""     // "", "working" or "failed"
  readonly property bool offerKeys: keysAnswerRead && keysAnswer === "" && bindsKnown && globalKeys.length === 0
  function answerKeys(v) {
    keysAnswer = v
    Quickshell.execDetached(["sh", "-c", 'mkdir -p "$1" && printf "%s" "$2" > "$1/shortcuts"', "sh", stateDir, v])
  }
  function addKeys() {
    if (keysAdd.running) return
    keysAddState = "working"
    keysAdd.running = true
  }
  FileView {
    id: keysAnswerFile
    path: root.stateDir + "/shortcuts"
    printErrors: false
    // Each monitor's bar has its own copy of the widget: they follow the file.
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      var v = String(text()).trim()
      if (v === "later" || v === "added") root.keysAnswer = v
      root.keysAnswerRead = true
    }
    onLoadFailed: root.keysAnswerRead = true
  }
  Process {
    id: keysAdd
    command: ["bash", root.setupScript, "keys"]
    onExited: function(code) {
      if (code !== 0) { root.keysAddState = "failed"; return }
      root.keysAddState = ""
      root.answerKeys("added")
      if (!bindsProc.running) bindsProc.running = true
      Quickshell.execDetached(["notify-send", "-a", "cliamp", "Shortcuts added",
        "Super + Alt + M opens the player (hold it to peek). Super + Ctrl + Alt + M opens search."])
    }
  }

  // 3:07, or 1:19:05 past an hour (podcast episodes).
  function clock(secs) {
    secs = Math.max(0, Math.floor(secs || 0))
    var h = Math.floor(secs / 3600), m = Math.floor(secs / 60) % 60, s = secs % 60
    return (h > 0 ? h + ":" + (m < 10 ? "0" : "") : "") + m + ":" + (s < 10 ? "0" : "") + s
  }

  // A number column wide enough for the biggest number in a list.
  function numColumn(list, key) {
    var most = list.length
    for (var i = 0; i < list.length; i++) most = Math.max(most, Number(list[i] && list[i][key]) || 0)
    return Style.space(most >= 1000 ? 36 : most >= 100 ? 30 : 22)
  }

  Process {
    id: statusProc
    command: ["cliamp", "status", "--json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.parseStatus(text)
    }
    onExited: function(code) {
      if (code !== 0 && !!root.player && !root.cliampReady && root.statusRetries < 10) {
        root.statusRetries++
        statusRetry.restart()
      }
    }
  }
  Timer { id: statusRetry; interval: 500; onTriggered: if (!!root.player && !root.cliampReady) root.refreshStatus() }

  Timer {
    interval: 1000
    repeat: true
    triggeredOnStart: true
    running: root.popupOpen
    onTriggered: root.refreshStatus()
  }

  Timer { id: refreshSoon; interval: 250; onTriggered: root.refreshStatus() }

  // Sends at most one volume change every 80 ms while dragging.
  Timer {
    id: volumeSend
    interval: 80
    onTriggered: {
      if (isNaN(root.pendingDb)) return
      Quickshell.execDetached(["cliamp", "volume", "--", String(root.pendingDb)])
      root.pendingDb = NaN
    }
  }

  // ---- cliamp's errors -----------------------------------------------------
  //
  // A track that won't play doesn't fail its IPC call: cliamp logs a warning
  // (play "<path>": ...) and shows it on its own hidden screen, nowhere else.
  // So the widget follows cliamp.log and puts those in a note at the bottom
  // of the dropdown, in plain words, or in a notification while it is closed.

  property string errorTitle: ""
  property string errorText: ""
  property string errorDetail: ""   // cliamp's own words, on hover
  property string errorPath: ""
  readonly property bool errorShown: errorText !== ""
  readonly property bool errorRetry: errorPath !== "" && (errorPath === currentPath || errorPath === nowTrack.path)

  Process {
    id: logTail
    running: true
    command: ["sh", "-c", 'exec tail -n0 -F "${CLIAMP_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/cliamp}/cliamp.log" 2>/dev/null']
    stdout: SplitParser { onRead: function(line) { root.takeLogLine(line) } }
    onExited: logTailRestart.start()
  }
  Timer { id: logTailRestart; interval: 5000; onTriggered: logTail.running = true }
  // The note goes once something plays, or after a minute.
  Timer { id: errorHide; interval: 60000; onTriggered: root.clearError() }
  // (onIsPlayingChanged also clears it.)

  function clearError() { errorTitle = ""; errorText = ""; errorDetail = ""; errorPath = "" }

  function takeLogLine(line) {
    var m = /\blevel=(WARN|ERROR)\b.*?\bmsg="((?:[^"\\]|\\.)*)"/.exec(line)
    if (!m) return
    var msg = m[2].replace(/\\(.)/g, "$1")
    var stamp = (/^time=(\S+)/.exec(line) || [])[1] || String(Date.now())
    var play = /^play "([^"]*)": ([\s\S]*)$/.exec(msg)
    var load = /^load URLs: ([\s\S]*)$/.exec(msg)
    if (!play && !load) return
    var path = play ? play[1] : ""
    var why = play ? play[2] : load[1]
    var name = path === "" ? ""
      : nowTrack.path === path && nowTrack.title ? showText(nowTrack.title)
      : currentPath === path ? title
      : ""
    errorTitle = !play ? "Couldn't load that list"
      : name !== "" ? "Couldn't play " + name
      : "Couldn't play that"
    errorText = plainError(why)
    errorDetail = why
    errorPath = path
    errorHide.restart()
    errorNotice.claim(stamp)
  }

  // cliamp's error chain (Go: "open source: http get: ...: dial tcp ...:
  // connect: network is unreachable") as one short sentence.
  function plainError(e) {
    var s = String(e).replace(/^play at \d+s: /, "")
    if (/network is unreachable|no route to host|no such host|name resolution|lookup \S+[^:]*: (no such host|server misbehaving|i\/o timeout)/i.test(s)) return "No internet connection."
    if (/i\/o timeout|deadline exceeded|handshake timeout|timed out/i.test(s)) return "The server didn't answer in time. Check the connection."
    if (/connection refused/i.test(s)) return "The server refused the connection."
    if (/connection reset|broken pipe|unexpected EOF/i.test(s)) return "The connection dropped."
    if (/audio key/i.test(s)) return "Spotify wouldn't stream this track right now."
    if (/stored auth|authenticat/i.test(s)) return "Spotify couldn't sign in."
    var st = /\bstatus(?: code)?:? (\d{3})\b/i.exec(s) || /\b(\d{3}) (?:Not Found|Forbidden|Gone|Unauthorized|Internal Server Error|Bad Gateway|Service Unavailable)\b/i.exec(s)
    if (st) {
      var n = Number(st[1])
      return n === 404 || n === 410 ? "It isn't on the server any more (" + n + ")."
        : n === 401 || n === 403 ? "The server wouldn't let it play (" + n + ")."
        : n === 429 ? "Too many requests. Try again in a minute."
        : n >= 500 ? "The server had a problem (" + n + ")."
        : "The server answered " + n + "."
    }
    if (/gated|restricted|unavailable/i.test(s)) return "This track isn't available."
    if (/no such file|does not exist/i.test(s)) return "The file isn't there any more."
    if (/unsupported|unknown format|decod/i.test(s)) return "cliamp can't play this kind of file."
    var parts = s.split(": ")
    var last = parts[parts.length - 1].trim()
    return last === "" ? "Something went wrong." : last.charAt(0).toUpperCase() + last.slice(1) + (/[.!?]$/.test(last) ? "" : ".")
  }

  // While the dropdown is closed, a notification. One widget per monitor
  // reads the same log: the first to claim a line's timestamp speaks for all
  // (an open dropdown claims it at once, so it wins), and a second failure
  // within 15 s only updates the note.
  QtObject {
    id: errorNotice
    property string stamp: ""
    function claim(s) { stamp = s; if (root.popupOpen) send(true); else errorNoticeSoon.restart() }
    function send(quiet) {
      Quickshell.execDetached(["sh", "-c",
        'f="${XDG_RUNTIME_DIR:-/tmp}/guiamp-last-error"; exec 9>>"$f.lock"; flock 9; '
        + 'read -r last when < "$f" 2>/dev/null; now=$(date +%s); '
        + '[ "$last" = "$1" ] && exit 0; printf "%s %s\\n" "$1" "$now" > "$f"; '
        + '[ "$4" = quiet ] && exit 0; [ -n "$when" ] && [ $((now - when)) -lt 15 ] && exit 0; '
        + 'notify-send -a cliamp -i dialog-error "$2" "$3" 2>/dev/null; true',
        "sh", stamp, root.errorTitle, root.errorText, quiet ? "quiet" : "loud"])
    }
  }
  Timer { id: errorNoticeSoon; interval: 400; onTriggered: errorNotice.send(root.popupOpen) }

  function retryError() {
    clearError()
    Quickshell.execDetached(["cliamp", "remote", "call", "player.play"])
    refreshSoon.restart()
  }

  // ---- sources -------------------------------------------------------------
  //
  // cliamp's configured providers (Spotify, radio, podcasts, ...), from
  // provider.list. Search and the playlists sheet each have a picker over
  // them, shared, which starts on whatever is playing when the dropdown opens.

  property var sources: [{ key: "spotify", name: "Spotify", searchable: true, catalog: false }]
  property string pickedSource: "spotify"
  property bool sourcesLoaded: false
  property bool userPickedSource: false
  property int pendingSourceNumber: 0
  property int sourcesRetries: 0
  property string lastSavedSourcesJson: ""
  function saveSourcesCache() {
    var out = []
    for (var i = 0; i < sources.length && out.length < 40; i++) {
      var s = sources[i]
      if (!s || typeof s.key !== "string" || !/^[a-z0-9_-]{1,32}$/.test(s.key)) continue
      var e = {
        key: s.key,
        name: String(s.name || s.key).slice(0, 40),
        searchable: s.searchable === true,
        catalog: s.catalog === true,
        albums: s.albums === true
      }
      if (s.setup === true) e.setup = true
      out.push(e)
    }
    if (out.length === 0) return
    var json = JSON.stringify(out)
    if (json === lastSavedSourcesJson) return
    lastSavedSourcesJson = json
    Quickshell.execDetached(["sh", "-c", 'mkdir -p "$1" && printf "%s" "$2" > "$1/sources-cache.json"',
      "sh", stateDir, json])
  }
  FileView {
    id: sourcesCacheFile
    path: root.stateDir + "/sources-cache.json"
    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      try {
        var list = JSON.parse(text())
        if (!Array.isArray(list) || list.length === 0) return
        var out = [], seen = {}
        for (var i = 0; i < list.length && out.length < 40; i++) {
          var p = list[i]
          if (!p || typeof p.key !== "string" || !/^[a-z0-9_-]{1,32}$/.test(p.key) || seen[p.key]) continue
          seen[p.key] = true
          var s = {
            key: p.key,
            name: String(p.name || p.key).slice(0, 40),
            searchable: p.searchable === true,
            catalog: p.catalog === true,
            albums: p.albums === true
          }
          if (p.setup === true) s.setup = true
          out.push(s)
        }
        if (out.length === 0) return
        root.lastSavedSourcesJson = JSON.stringify(out)
        if (root.sourcesLoaded) return
        root.sources = root.orderSources(out)
        if (root.popupOpen && root.pendingSourceNumber > 0 && root.pendingSourceNumber <= root.shownSources.length) {
          var pn = root.pendingSourceNumber
          root.pendingSourceNumber = 0
          root.pickSourceNumber(pn)
        } else if (!root.listsOpen && !root.userPickedSource) {
          root.pickedSource = root.firstShown()
        }
      } catch (e) {}
    }
  }
  // Sources hidden from the pickers (see "Edit sources" on the carousel),
  // kept in <stateDir>/hidden-sources.json. One always stays, and a hidden
  // one shows for as long as something has picked it (an import, an
  // artist's page).
  property var hiddenSources: []
  function isHidden(key) { return hiddenSources.indexOf(key) >= 0 }
  readonly property var shownSources: {
    var out = sources.filter(function(s) { return !root.isHidden(s.key) || s.key === root.pickedSource })
    return out.length > 0 ? out : sources
  }
  readonly property var searchSources: shownSources.filter(function(s) { return s.searchable })
  // The first source that isn't hidden, what's playing before the rest.
  function firstShown() {
    if (playingSource !== "" && findSource(playingSource) && !isHidden(playingSource)) return playingSource
    for (var i = 0; i < sources.length; i++) if (!isHidden(sources[i].key)) return sources[i].key
    return sources.length > 0 ? sources[0].key : "spotify"
  }
  function setHidden(list) {
    hiddenSources = list
    Quickshell.execDetached(["sh", "-c", 'mkdir -p "$1" && printf "%s" "$2" > "$1/hidden-sources.json"',
      "sh", stateDir, JSON.stringify(list)])
  }
  function toggleHidden(key) {
    var list = hiddenSources.slice(), at = list.indexOf(key)
    if (at >= 0) list.splice(at, 1)
    else {
      var left = sources.filter(function(s) { return s.key !== key && list.indexOf(s.key) < 0 })
      if (left.length === 0) return   // the last one stays
      list.push(key)
      // Off the one being hidden, to the next that is left.
      if (pickedSource === key) {
        var from = 0
        for (var i = 0; i < sources.length; i++) if (sources[i].key === key) from = i
        for (var j = 1; j <= sources.length; j++) {
          var next = sources[(from + j) % sources.length].key
          if (list.indexOf(next) < 0) { pickedSource = next; break }
        }
      }
    }
    setHidden(list)
  }
  FileView {
    id: hiddenFile
    path: root.stateDir + "/hidden-sources.json"
    printErrors: false
    // Each monitor's bar has its own copy of the widget: they follow the file.
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      try {
        var list = JSON.parse(text())
        if (!Array.isArray(list)) return
        var out = []
        for (var i = 0; i < list.length && out.length < 40; i++)
          if (typeof list[i] === "string" && /^[a-z0-9_-]{1,32}$/.test(list[i]) && out.indexOf(list[i]) < 0) out.push(list[i])
        if (JSON.stringify(out) === JSON.stringify(root.hiddenSources)) return
        root.hiddenSources = out
        if ((root.sourcesLoaded || root.sources.length > 1) && root.isHidden(root.pickedSource) && !root.listsOpen && !root.userPickedSource)
          root.pickedSource = root.firstShown()
      } catch (e) {}
    }
  }
  // The order the sources go in, on the wheel and for the number keys:
  // keys, kept in <stateDir>/source-order.json. Sources not in it (none
  // moved yet, or one cliamp got since) follow in cliamp's order.
  property var sourceOrder: []
  function orderSources(list) {
    var order = sourceOrder
    if (order.length === 0) return list
    var rank = function(s) { var at = order.indexOf(s.key); return at >= 0 ? at : order.length }
    return list.map(function(s, i) { return { s: s, r: rank(s), i: i } })
      .sort(function(a, b) { return a.r - b.r || a.i - b.i })
      .map(function(e) { return e.s })
  }
  // Source `from` to place `to`; the ones between shift over by one.
  function moveSource(from, to) {
    if (from === to || from < 0 || to < 0 || from >= sources.length || to >= sources.length) return
    var list = sources.slice()
    list.splice(to, 0, list.splice(from, 1)[0])
    sourceOrder = list.map(function(s) { return s.key })
    sources = list
    sourceEditCursor = to
    saveSourcesCache()
    Quickshell.execDetached(["sh", "-c", 'mkdir -p "$1" && printf "%s" "$2" > "$1/source-order.json"',
      "sh", stateDir, JSON.stringify(sourceOrder)])
  }
  FileView {
    id: sourceOrderFile
    path: root.stateDir + "/source-order.json"
    printErrors: false
    // As with the hidden ones: every monitor's widget follows the file.
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      try {
        var list = JSON.parse(text())
        if (!Array.isArray(list)) return
        var out = []
        for (var i = 0; i < list.length && out.length < 40; i++)
          if (typeof list[i] === "string" && /^[a-z0-9_-]{1,32}$/.test(list[i]) && out.indexOf(list[i]) < 0) out.push(list[i])
        if (JSON.stringify(out) === JSON.stringify(root.sourceOrder)) return
        root.sourceOrder = out
        if (root.sourcesLoaded || root.sources.length > 1) {
          root.sources = root.orderSources(root.sources)
          if (!root.sourcesLoaded && !root.listsOpen && !root.userPickedSource) root.pickedSource = root.firstShown()
        }
      } catch (e) {}
    }
  }
  // Source switcher popover & inline source management: clicking the header
  // pill (or Ctrl+P) opens a vertical list of sources; Manage (or Ctrl+E)
  // lets you hide, show or reorder them in place.
  property bool sourcePopoverOpen: false
  property int sourcePopoverCursor: -1
  property bool sourcesEditing: false
  property int sourceEditCursor: -1
  function openSourcePopover(edit) {
    if (!listsOpen || listsTab !== "playlists") {
      listsTab = "playlists"
      listsOpen = true
    }
    sourcesEditing = !!edit
    sourcePopoverOpen = true
    if (sourcesEditing) {
      sourceEditCursor = 0
      for (var i = 0; i < sources.length; i++) if (sources[i].key === pickedSource) { sourceEditCursor = i; break }
    } else {
      sourcePopoverCursor = 0
      for (var j = 0; j < shownSources.length; j++) if (shownSources[j].key === pickedSource) { sourcePopoverCursor = j; break }
    }
    escCatcher.forceActiveFocus()
  }
  function closeSourcePopover() {
    sourcePopoverOpen = false
    sourcesEditing = false
    sourcePopoverCursor = -1
    sourceEditCursor = -1
  }
  function editSources() {
    openSourcePopover(true)
  }
  function doneEditingSources() {
    closeSourcePopover()
  }
  readonly property bool pickerOpen: popupOpen && listsOpen && listsTab === "playlists"
  onPickerOpenChanged: if (!pickerOpen) closeSourcePopover()
  readonly property bool currentSourceSearchable: {
    var s = findSource(pickedSource)
    return !!(s && s.searchable)
  }
  // Unified source: search and library share the picked source.
  readonly property string searchSource: pickedSource
  readonly property var sourceIcons: ({
    spotify: 0xF04C7, radio: 0xF0439, podcast: 0xF0994, cliamp: 0xF02CB, local: 0xF02CA,
    youtube: 0xF05C3, yt: 0xF05C3, ytmusic: 0xF05C3, soundcloud: 0xF04C0, mixcloud: 0xF015F,
    tidal: 0xF078D, qobuz: 0xF0025, bandcamp: 0xF0803, netease: 0xF05EE,
    navidrome: 0xF048B, lyrion: 0xF071F, plex: 0xF06BA, jellyfin: 0xF0F01, emby: 0xF0D19,
    audiobookshelf: 0xF0067, abs: 0xF0067
  })
  // Sites whose tracks are plain web addresses, and the source they belong to.
  readonly property var sourceHosts: ({
    "soundcloud.com": ["soundcloud"], "mixcloud.com": ["mixcloud"], "bandcamp.com": ["bandcamp"],
    "music.youtube.com": ["ytmusic", "youtube", "yt"], "youtube.com": ["youtube", "yt", "ytmusic"],
    "youtu.be": ["youtube", "yt", "ytmusic"], "music.163.com": ["netease"], "music.yandex.ru": ["yandex"],
    "music.yandex.com": ["yandex"]
  })
  function sourceIcon(key) { return String.fromCodePoint(sourceIcons[key] || 0xF0388) }
  function findSource(key) {
    for (var i = 0; i < sources.length; i++) if (sources[i].key === key) return sources[i]
    return null
  }
  function sourceName(key) {
    var s = findSource(key)
    if (s) return s.name
    return key ? key.charAt(0).toUpperCase() + key.slice(1) : ""
  }
  // Tab / Shift+Tab: the source after (or before) `current` in `list`.
  function cycleSource(list, current, dir) {
    if (list.length < 2) return
    pendingSourceNumber = 0
    userPickedSource = true
    var at = 0
    for (var i = 0; i < list.length; i++) if (list[i].key === current) at = i
    pickedSource = list[(at + dir + list.length) % list.length].key
  }

  // 1-9: a source's place on the wheel is its number (0 past the ninth).
  function sourceNumber(key) {
    var list = shownSources
    for (var i = 0; i < list.length && i < 9; i++) if (list[i].key === key) return i + 1
    return 0
  }
  // The source with number n: switch to it and open Browse.
  function pickSourceNumber(n) {
    if (n < 1 || n > 9) return
    var list = shownSources
    if (n > list.length) {
      // Cold open before provider.list has answered: remember the pick and
      // switch as soon as the sources arrive.
      if (!sourcesLoaded) {
        pendingSourceNumber = n
        closeSourcePopover()
        listsTab = "playlists"
        listsOpen = true
        loadSources()
      }
      return
    }
    pendingSourceNumber = 0
    userPickedSource = true
    var s = list[n - 1]
    pickedSource = s.key
    closeSourcePopover()
    listsTab = "playlists"
    listsOpen = true
  }

  function loadSources() { if (!sourcesProc.running) sourcesProc.running = true }

  // ---- setting up and signing in to Spotify, from here ---------------------
  //
  // cliamp signs in to Spotify on its own screen: started on Spotify while
  // signed out, it shows "Sign in to Spotify. Press Enter", and Enter opens
  // Spotify's page in the browser. In the background session (see "cliamp
  // in the background") that screen is one the widget can reach, so the
  // button here does it all: turns Spotify on in cliamp's config if it
  // isn't, restarts cliamp (which opens on Spotify), presses Enter there,
  // and waits for the sign-in to land. With cliamp in a terminal of the
  // user's own it turns Spotify on and says what is left to do in cliamp.
  // Other services that need a sign-in are pointed at cliamp.
  property var needsSignIn: ({})   // source -> true, once cliamp has said so
  property string setupState: ""   // "", working, waiting, manual, done, failed
  property int setupTries: 0
  function noteSignIn(src) {
    if (!src || needsSignIn[src]) return
    var m = {}
    for (var k in needsSignIn) m[k] = true
    m[src] = true
    needsSignIn = m
  }
  function clearSignIn(src) {
    if (!needsSignIn[src]) return
    var m = {}
    for (var k in needsSignIn) if (k !== src) m[k] = true
    needsSignIn = m
  }
  // What stands between a source and its music: "" nothing, "add" (not in
  // cliamp's config yet), "signin".
  function setupNeed(src) {
    var sv = findSource(src)
    if (sv && sv.setup) return "add"
    return needsSignIn[src] === true ? "signin" : ""
  }
  function startSpotifySetup() {
    if (setupProc.running) return
    setupPoll.stop()
    setupState = "working"
    setupBegan = Date.now() - 2000
    setupProc.running = true
  }
  Process {
    id: setupProc
    command: ["sh", "-c",
      'dir="${CLIAMP_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/cliamp}"; conf="$dir/config.toml"\n'
      + 'if ! grep -q "^\\[spotify\\]" "$conf" 2>/dev/null; then\n'
      + '  mkdir -p "$dir" || exit 1\n'
      + '  if [ -f "$conf" ]; then cp "$conf" "$conf.bak.$(date +%s)" || exit 1; fi\n'
      + '  printf "\\n[spotify]\\n" >> "$conf" || exit 1\n'
      + 'fi\n'
      + '[ -n "$1" ] && "$1" restart || { echo manual; exit 0; }\n'
      + 'i=0\n'
      + 'while [ $i -lt 60 ]; do\n'
      + '  if tmux -L cliamp capture-pane -p -t cliamp 2>/dev/null | grep -q "Sign in to Spotify"; then\n'
      + '    tmux -L cliamp send-keys -t cliamp Enter; echo started; exit 0\n'
      + '  fi\n'
      + '  if [ $((i % 8)) -eq 7 ] && timeout 4 cliamp remote call provider.playlists --params \'{"provider":"spotify","offset":0,"limit":1}\' >/dev/null 2>&1; then\n'
      + '    echo ready; exit 0\n'
      + '  fi\n'
      + '  i=$((i+1)); sleep 0.25\n'
      + 'done\n'
      + 'echo manual', "sh", root.background ? root.sessionScript : ""]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var what = String(text || "").trim().split("\n").pop()
        if (what === "ready") { root.setupState = "working"; root.setupDone(); return }
        if (what !== "started" && what !== "manual") return
        root.setupState = what === "started" ? "waiting" : "manual"
        root.setupTries = 0
        setupPoll.start()
      }
    }
    onExited: function(code) { if (code !== 0) root.setupState = "failed" }
  }
  // Signed in yet? Asked every few seconds, for up to five minutes.
  Timer {
    id: setupPoll
    interval: 2500
    repeat: true
    onTriggered: {
      if (++root.setupTries > 120) {
        stop()
        if (root.setupState === "waiting") root.setupState = "failed"
        return
      }
      if (!setupCheck.running) setupCheck.running = true
    }
  }
  // Signed in means cliamp has written fresh credentials since this began.
  // (Asking Spotify instead can hang for minutes: see setupDone.)
  property real setupBegan: 0
  Process {
    id: setupCheck
    command: ["sh", "-c",
      'f="${CLIAMP_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/cliamp}/spotify_credentials.json"; '
      + '[ -s "$f" ] && [ "$(stat -c %Y "$f")" -ge "$1" ] && echo yes',
      "sh", String(Math.floor(root.setupBegan / 1000))]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: if (String(text).trim() === "yes") root.setupDone() }
  }
  function setupDone() {
    setupPoll.stop()
    if (setupState === "" || setupState === "done") return
    setupState = "done"
    clearSignIn("spotify")
    // Back to cliamp's player view (its visualizer only runs there), and word that it worked.
    // Without a client ID of your own, cliamp uses its built-in Spotify app,
    // shared by everyone on it: Spotify rate-limits it at times, and lists
    // then take minutes to arrive. Say which it is.
    Quickshell.execDetached(["sh", "-c", 'tmux -L cliamp send-keys -t cliamp Escape 2>/dev/null; sleep 8; '
      + 'log="${CLIAMP_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/cliamp}/cliamp.log"; '
      + 'if tail -n 40 "$log" 2>/dev/null | grep -q "rate-limited"; then '
      + 'notify-send -a cliamp "Spotify is connected" "Spotify is limiting the app cliamp shares with everyone right now, so your lists may take a few minutes. A Spotify client ID of your own avoids this: see the Spotify page in the cliamp docs." 2>/dev/null; '
      + 'else notify-send -a cliamp "Spotify is connected" "Search and your playlists are ready in the player." 2>/dev/null; fi; true'])
    playlistCache = ({})
    playlistsFor = ""
    loadSources()
    if (listsOpen && listsTab === "playlists" && pickedSource === "spotify" && !openPlaylist) loadPlaylists(true)
    if (searchOpen && searchSource === "spotify") runSearch()
  }
  // The sign-in page again, from the address cliamp logged for it.
  function openSignInPage() {
    Quickshell.execDetached(["sh", "-c",
      'log="${CLIAMP_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/cliamp}/cliamp.log"; '
      + 'url=$(grep -o "sign-in URL: https://accounts\\.spotify\\.com/[^\\\" ]*" "$log" 2>/dev/null | tail -n 1 | sed "s/^sign-in URL: //"); '
      + '[ -n "$url" ] && xdg-open "$url"'])
  }
  function takeSources(raw) {
    var r = jobResult(raw)
    if (!r || !Array.isArray(r.items)) return
    var first = [], rest = []
    for (var i = 0; i < r.items.length && i < 40; i++) {
      var p = r.items[i]
      if (!p || typeof p.key !== "string" || !/^[a-z0-9_-]{1,32}$/.test(p.key)) continue
      var s = { key: p.key, name: String(p.name || p.key).slice(0, 40), searchable: p.search === true, catalog: p.catalog === true, albums: p.albums === true }
      if (s.key === "spotify") first.push(s)
      else rest.push(s)
    }
    // Spotify keeps a place in the picker when cliamp doesn't have it yet:
    // picking it offers to set it up (see setupNeed).
    if (first.length === 0 && rest.length > 0)
      rest.push({ key: "spotify", name: "Spotify", searchable: true, catalog: false, albums: false, setup: true })
    if (first.length + rest.length > 0) {
      sources = orderSources(first.concat(rest))
      saveSourcesCache()
    }
    // The picker starts on what's playing, and doesn't start on a source
    // cliamp doesn't have.
    var firstLoad = !sourcesLoaded
    var prevSource = pickedSource
    sourcesLoaded = true
    sourcesRetries = 0
    sourcesRetry.stop()
    if (popupOpen && pendingSourceNumber > 0) {
      var pn = pendingSourceNumber
      pendingSourceNumber = 0
      pickSourceNumber(pn)
    } else {
      var playing = playingSource !== "" && findSource(playingSource) && !isHidden(playingSource) ? playingSource : ""
      var cur = findSource(pickedSource)
      if (!cur) pickedSource = firstShown()
      else if (firstLoad && !userPickedSource) {
        if (playing !== "" && !listsOpen) pickedSource = playing
        else if (playing === "" || cur.setup || isHidden(pickedSource)) pickedSource = firstShown()
      }
    }
    // Stars and Subscribe buttons need these before they are first shown.
    loadSubs()
    loadFavs()
    if (popupOpen) {
      if (listsOpen && listsTab === "playlists" && !openPlaylist && pickedSource === prevSource && !playlistsProc.running) loadPlaylists()
      if (podLatestView) ensureLatest()
    }
  }
  Process {
    id: sourcesProc
    command: ["cliamp", "remote", "call", "provider.list"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.takeSources(text) }
    onExited: function(code) {
      if (code !== 0 && !root.sourcesLoaded && (root.popupOpen || !!root.player) && root.sourcesRetries < 20) {
        root.sourcesRetries++
        sourcesRetry.restart()
      }
    }
  }
  Timer { id: sourcesRetry; interval: 500; onTriggered: if (!root.sourcesLoaded && (root.popupOpen || !!root.player)) root.loadSources() }

  // Where the playing track came from: Spotify by its path; otherwise by
  // what `cliamp status` says about it (a podcast feed, a radio station, the
  // playlist it was loaded from).
  readonly property string podcastFeed: nowFresh && nowTrack.provider_meta && typeof nowTrack.provider_meta["podcast.feed"] === "string"
    ? nowTrack.provider_meta["podcast.feed"] : ""
  readonly property string podcastGuid: nowFresh && nowTrack.provider_meta && typeof nowTrack.provider_meta["podcast.guid"] === "string"
    ? nowTrack.provider_meta["podcast.guid"] : ""
  readonly property string playingSource: {
    var p = currentPath
    if (/^spotify:/.test(p)) return "spotify"
    if (podcastFeed !== "") return "podcast"
    if (isLive || station !== "") return "radio"
    if (nowFresh) {
      var m = /^([a-z0-9_-]{1,32}):/.exec(nowPlaylist)
      if (m && findSource(m[1])) return m[1]
      // A track's own details are named "<source>.<field>".
      var meta = nowTrack.provider_meta
      if (meta && typeof meta === "object") {
        for (var k in meta) {
          var mk = /^([a-z0-9_-]{1,32})\./.exec(k)
          if (mk && findSource(mk[1])) return mk[1]
        }
      }
    }
    if (/^https:\/\/radio\.cliamp\.stream\//.test(p)) return "cliamp"
    if (/^(\/|file:)/.test(p)) return "local"
    // A source's own scheme ("tidal:track:1"), or a site that is one.
    var sc = /^([a-z0-9_-]{1,32}):(?!\/\/)/.exec(p)
    if (sc && findSource(sc[1])) return sc[1]
    var host = /^https?:\/\/([^\/:]+)/.exec(p)
    if (host) {
      var h = host[1].toLowerCase()
      for (var site in sourceHosts) {
        if (h !== site && h.slice(-site.length - 1) !== "." + site) continue
        for (var c = 0; c < sourceHosts[site].length; c++)
          if (findSource(sourceHosts[site][c])) return sourceHosts[site][c]
      }
    }
    return ""
  }
  // What the footer shows after the source's name.
  readonly property string sourceDetail: {
    if (playingSource === "radio") return "Live"
    if (playingSource === "podcast") {
      if (chapters.length > 0 && chapterIndex >= 0)
        return (trackNumber > 0 ? "Ep. " + trackNumber + " · " : "") + "Ch. " + (chapterIndex + 1) + " of " + chapters.length
      return trackNumber > 0 ? "Ep. " + trackNumber : ""
    }
    if (playingSource === "spotify" || playingSource === "") {
      var ready = backState === "ready" && backKey === albumKey
      var pos = -1
      if (ready) {
        for (var i = 0; i < backTracks.length; i++)
          if (backTracks[i].path === currentPath) { pos = i; break }
      }
      // The song's place on its album, from the album's tracklist (so a
      // two-disc album counts straight through); just the track number
      // until that has loaded.
      var n = pos >= 0 ? pos + 1 : trackNumber
      if (n <= 0) return ""
      return ready && pos >= 0 ? n + " of " + backTracks.length : "Track " + n
    }
    // A channel or playlist: the place in cliamp's queue.
    return trackIndex >= 0 && trackTotal > 0 ? (trackIndex + 1) + " of " + trackTotal : ""
  }


  // ---- lyrics ------------------------------------------------------------
  //
  // cliamp looks the lyrics up itself; we ask once per track (while the
  // dropdown is open, or always with lyrics in the bar) and follow along
  // with an estimate of the position.

  property real positionAt: 0
  property var lyrics: []
  property bool lyricsOpen: false   // the full lyrics view
  // 0 closed .. 1 open; the lyrics sheet slides with it.
  property real lyricsShown: lyricsOpen ? 1 : 0
  Behavior on lyricsShown {
    NumberAnimation { duration: Style.duration(root.lyricsOpen ? 280 : 220); easing.type: Easing.OutCubic }
  }
  property string lyricsFor: ""

  // ---- chapters (podcasts) -----------------------------------------------
  //
  // Podcast chapters from the feed (Podcasting 2.0 JSON, Podlove Simple
  // Chapters, show-notes timestamps) or embedded ID3/MP4 tags via
  // bin/podcast-chapters. Follows the episode position just like lyrics.

  property var chapters: []
  property string chaptersSource: ""
  property string chaptersFor: ""
  property int chapterIndex: -1
  property int chapterCursor: -1
  property bool chaptersOpen: false
  property real chaptersShown: chaptersOpen ? 1 : 0
  Behavior on chaptersShown {
    NumberAnimation { duration: Style.duration(root.chaptersOpen ? 280 : 220); easing.type: Easing.OutCubic }
  }
  readonly property bool hasChapters: playingSource === "podcast" && chapters.length > 0
  readonly property var currentChapter: chapterIndex >= 0 && chapterIndex < chapters.length ? chapters[chapterIndex] : null
  readonly property string chapterTitle: currentChapter ? String(currentChapter.title || "") : ""

  // ---- keys cheatsheet ---------------------------------------------------
  // ? (or the keyboard button in the footer) slides it over the dropdown,
  // like the lyrics sheet. Only one sheet is open at a time.
  property bool keysOpen: false
  property real keysShown: keysOpen ? 1 : 0
  Behavior on keysShown {
    NumberAnimation { duration: Style.duration(root.keysOpen ? 280 : 220); easing.type: Easing.OutCubic }
  }
  readonly property real sheetShown: Math.max(lyricsShown, chaptersShown, keysShown, listsShown)
  onKeysOpenChanged: if (keysOpen) {
    lyricsOpen = false
    chaptersOpen = false
    listsOpen = false
    if (!bindsProc.running) bindsProc.running = true
  }
  onLyricsOpenChanged: if (lyricsOpen) { keysOpen = false; chaptersOpen = false; listsOpen = false }
  onChaptersOpenChanged: if (chaptersOpen) {
    keysOpen = false
    lyricsOpen = false
    listsOpen = false
    chapterCursor = -1
  }

  // ---- queue & playlists sheet ---------------------------------------------
  // Q opens it on the queue (the live playlist cliamp is playing through),
  // Y on the picked source's library: Spotify playlists, radio stations,
  // podcast shows, cliamp radio channels, cliamp's own playlists. Opening one
  // lists its tracks; playing one loads it as the queue and jumps to that
  // track. A single live station just plays.
  property bool listsOpen: false
  property string listsTab: "queue"   // "queue" | "playlists"
  property real listsShown: listsOpen ? 1 : 0
  Behavior on listsShown {
    NumberAnimation { duration: Style.duration(root.listsOpen ? 280 : 220); easing.type: Easing.OutCubic }
  }
  property int listCursor: -1         // keyboard row in the list on show, -1 none

  property var queueTracks: []
  property int queueIndex: -1
  // The queue as shown: songs waiting to play next sit right under the
  // playing one, in their order, wherever cliamp keeps them in its list
  // (it appends them at the end). Each row knows its real place (`at`).
  property var queueRows: []
  function buildQueueRows(tracks, index) {
    var rows = [], waiting = []
    for (var i = 0; i < tracks.length; i++)
      if (tracks[i].play_next > 0 && i !== index) waiting.push({ track: tracks[i], at: i, waiting: true, first: false })
    waiting.sort(function(a, b) { return a.track.play_next - b.track.play_next })
    if (waiting.length > 0) waiting[0].first = true
    var placed = index < 0 || index >= tracks.length
    if (placed) rows = waiting.slice()
    for (var j = 0; j < tracks.length; j++) {
      if (!(tracks[j].play_next > 0) || j === index) rows.push({ track: tracks[j], at: j, waiting: false, first: false })
      if (j === index) rows = rows.concat(waiting)
    }
    return rows
  }
  function setQueue(tracks, index, keep) {
    var put = function() {
      root.queueTracks = tracks
      root.queueIndex = index
      root.queueRows = root.buildQueueRows(tracks, index)
    }
    if (keep) keepScroll(queueList, put)
    else put()
  }
  function currentQueueRow() {
    for (var i = 0; i < queueRows.length; i++) if (queueRows[i].at === queueIndex) return i
    return 0
  }
  property string queueState: "idle"  // idle | loading | ready | error
  property bool queuePlaced: false    // scrolled to the current track yet
  property var playlists: []
  property string playlistsState: "idle"
  property string playlistsFor: ""    // the source `playlists` came from
  // The second tab, named for what the picked source keeps.
  readonly property string libraryLabel: pickedSource === "radio" ? "Stations"
    : pickedSource === "podcast" ? "Shows" : pickedSource === "cliamp" ? "Channels" : "Playlists"
  property var playlistCache: ({})    // source -> its last list, shown while it reloads
  property var openPlaylist: null
  property var playlistTracks: []
  property string playlistTracksState: "idle"
  // A show's episodes arrive 200 at a time (cliamp's page size); older ones
  // follow as the list is scrolled to its end.
  property int playlistTotal: 0
  property int playlistLoaded: 0
  readonly property bool showOpen: !!openPlaylist && openPlaylist.provider === "podcast" && !openPlaylist.isAlbum
  // The open page is every show's latest episodes, not one show.
  readonly property bool latestOpen: !!openPlaylist && openPlaylist.latest === true
  readonly property string showFeed: showOpen && !latestOpen ? String(openPlaylist.id).replace(/^[cf]:/, "") : ""
  // Search within an open podcast show (and latest episodes).
  property string epSearchText: ""
  readonly property string epQuery: showOpen ? epSearchText.trim().toLowerCase() : ""
  function episodeMatches(t, q) {
    if (!q) return true
    var hay = (String(t.title || "") + " " + String(t.artist || "") + " " + String(t.album || "") + " " + episodeDay(t)).toLowerCase()
    var words = q.split(/\s+/)
    for (var i = 0; i < words.length; i++) {
      if (words[i] && hay.indexOf(words[i]) < 0) return false
    }
    return true
  }
  onEpQueryChanged: {
    listCursor = -1
    if (epQuery !== "") loadMoreEpisodes()
  }
  // What the open list shows: a show's episodes filtered by played state and search query.
  readonly property var plShown: {
    var list = showOpen && podHidePlayed
      ? playlistTracks.filter(function(t) { return root.episodeState(t) !== "played" }) : playlistTracks
    if (epQuery === "") return list
    var q = epQuery
    return list.filter(function(t) { return root.episodeMatches(t, q) })
  }
  function loadMoreEpisodes() {
    if (!showOpen || latestOpen || playlistTracksState !== "ready" || playlistLoaded >= playlistTotal || plMoreProc.running) return
    if (epQuery !== "" && playlistLoaded >= 5000) return
    plMoreProc.forId = openPlaylist.id
    plMoreProc.command = ["cliamp", "remote", "call", "provider.tracks", "--params",
      JSON.stringify({ provider: "podcast", playlist: openPlaylist.id, offset: playlistLoaded, limit: 200 })]
    plMoreProc.running = true
  }
  function takeMoreEpisodes(raw, forId) {
    if (!openPlaylist || openPlaylist.id !== forId) return
    var r = jobResult(raw)
    if (!r || !Array.isArray(r.items) || r.items.length === 0) { playlistTotal = playlistLoaded; return }
    var all = playlistTracks.slice()
    for (var i = 0; i < r.items.length; i++) {
      var t = cleanTrack(r.items[i])
      if (t) all.push(t)
    }
    playlistLoaded += r.items.length
    keepScroll(plTrackList, function() { root.playlistTracks = all })
    // Keep scanning older pages while a search query is active so the full archive is searchable.
    if (epQuery !== "" && playlistLoaded < playlistTotal && playlistLoaded < 5000) Qt.callLater(loadMoreEpisodes)
  }
  Process {
    id: plMoreProc
    property string forId: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.takeMoreEpisodes(text, plMoreProc.forId) }
  }

  function openLists(tab) {
    if (listsOpen && listsTab === tab) { listsOpen = false; return }
    listsTab = tab
    listsOpen = true
  }
  onListsOpenChanged: {
    if (listsOpen) {
      lyricsOpen = false
      chaptersOpen = false
      keysOpen = false
      listCursor = -1
      queuePlaced = false
      refreshListsTab()
    } else {
      podShowsOpen = false
      closeSourcePopover()
      closeSearch()
      if (popupOpen) escCatcher.forceActiveFocus()
    }
  }
  onListsTabChanged: {
    listCursor = -1
    if (listsTab === "queue") closeSourcePopover()
    if (listsOpen) refreshListsTab()
  }
  onOpenPlaylistChanged: {
    listCursor = -1
    epSearchText = ""
    if (epSearchField.text !== "") epSearchField.text = ""
  }
  property bool podShowsOpen: false
  onPodShowsOpenChanged: listCursor = -1
  readonly property bool hasPodcastSubs: Object.keys(podcastSubs).length > 0
  readonly property bool podLatestView: listsOpen && listsTab === "playlists" && pickedSource === "podcast"
    && !openPlaylist && !searchMode && !podShowsOpen && hasPodcastSubs
  onPodLatestViewChanged: if (podLatestView) ensureLatest()
  readonly property string filterQuery: !currentSourceSearchable && listsOpen && listsTab === "playlists" && !openPlaylist
    ? searchQuery.trim().toLowerCase() : ""
  readonly property var visiblePlaylists: {
    if (filterQuery === "") return playlists
    var q = filterQuery, out = []
    for (var i = 0; i < playlists.length; i++) {
      var p = playlists[i]
      if ((p.name && p.name.toLowerCase().indexOf(q) >= 0)
          || (p.section && p.section.toLowerCase().indexOf(q) >= 0)) out.push(p)
    }
    return out
  }
  onListCursorChanged: Qt.callLater(root.showListCursor)
  function activeListView() { return listsTab === "queue" ? queueList : (openPlaylist ? plTrackList : (podLatestView ? latestList : playlistList)) }
  // Scroll the row (or the podcast tile) the keyboard is on into view.
  function showListCursor() {
    if (listCursor < 0) return
    var view = activeListView()
    if (view === latestList) {
      if (listCursor === 0) latestList.contentY = latestList.originY
      else latestList.positionViewAtIndex(listCursor - 1, ListView.Contain)
      return
    }
    if (view !== playlistList || podHead === 0) view.positionViewAtIndex(listCursor, ListView.Contain)
    else if (listCursor < podGridStart) playlistList.contentY = playlistList.originY
    else if (listCursor < podHead) playlistList.showTile(listCursor - podGridStart)
    else view.positionViewAtIndex(listCursor - podHead, ListView.Contain)
  }

  function refreshListsTab() {
    if (listsTab === "queue") refreshQueue()
    else {
      loadPlaylists()
      if (podLatestView) ensureLatest()
    }
  }

  function activeListLength() {
    if (listsTab === "queue") return queueRows.length
    if (openPlaylist) return plShown.length
    if (podLatestView) return 1 + latestShown.length
    return visiblePlaylists.length
  }

  function activateListRow(i) {
    if (listsTab === "queue") { if (i >= 0) playQueueRow(i); return }
    // An episode plays on its own; anything else plays its list from there.
    if (showOpen) { if (i >= 0 && i < plShown.length) { playOnly(plShown[i]); showPlayer() } return }
    if (openPlaylist) { playPlaylist(openPlaylist, Math.max(0, i)); return }
    if (podLatestView) {
      if (i === 0) { podShowsOpen = true; return }
      if (i >= 1 && i - 1 < latestShown.length) { playOnly(latestShown[i - 1]); showPlayer() }
      return
    }
    if (i >= 0 && i < visiblePlaylists.length) openPlaylistTracks(visiblePlaylists[i])
  }

  // -- queue
  function refreshQueue() {
    if (queueState !== "ready") queueState = "loading"
    rerun(queueListProc)
  }

  function takeQueueList(raw) {
    var r = jobResult(raw)
    if (!r || !Array.isArray(r.items)) {
      if (queueState !== "ready") queueState = "error"
      return
    }
    var out = []
    for (var i = 0; i < r.items.length; i++) if (r.items[i]) out.push(r.items[i])
    var idx = Number(r.index)
    setQueue(out, out.length === 0 ? -1 : (isFinite(idx) ? idx : 0), queuePlaced)
    queueState = "ready"
    if (!queuePlaced && queueIndex >= 0) {
      queuePlaced = true
      Qt.callLater(function() { queueList.positionViewAtIndex(root.currentQueueRow(), ListView.Center) })
    }
  }

  function playQueueRow(i) {
    var row = queueRows[i]
    if (!row) return
    // The song that's up next is skipped to, so cliamp plays it as queued:
    // jumped to, it would stay waiting and play a second time.
    if (row.waiting && row.first) runOps([["player.next", {}]])
    else Quickshell.execDetached(["cliamp", "remote", "call", "queue.play", "--params", JSON.stringify({ index: row.at })])
    if (!row.waiting) setQueue(queueTracks, row.at, true)
    showPlayer()
    refreshSoon.restart()
    queueRefreshSoon.restart()
  }

  // A list given a new model starts again from the top. Where it is the same
  // list again (a row moved, removed or starred, or a refresh), keep its place.
  function keepScroll(view, change) {
    var y = view.contentY - view.originY
    change()
    var put = function() { view.contentY = view.originY + Math.max(0, Math.min(y, view.contentHeight - view.height)) }
    put()
    Qt.callLater(function() {
      put()
      // The row the keyboard is on stays in view.
      if (root.listsOpen && root.listCursor >= 0) {
        if (view === root.activeListView()) root.showListCursor()
        else view.positionViewAtIndex(root.listCursor, ListView.Contain)
      }
    })
  }

  function removeQueueRow(i) {
    var row = queueRows[i]
    if (!row) return
    Quickshell.execDetached(["cliamp", "remote", "call", "queue.remove", "--params", JSON.stringify({ index: row.at })])
    var next = queueTracks.slice()
    next.splice(row.at, 1)
    // The songs waiting behind it move up.
    if (row.waiting) next = next.map(function(t) {
      return t.play_next > row.track.play_next ? Object.assign({}, t, { play_next: t.play_next - 1 }) : t
    })
    setQueue(next, row.at < queueIndex ? queueIndex - 1 : queueIndex, true)
    if (listCursor >= queueRows.length) listCursor = queueRows.length - 1
    queueRefreshSoon.restart()
  }

  // Move a track one row up or down (by: -1 or 1), past any songs waiting
  // to play next: those keep the order they were added in.
  function moveQueueRow(i, by) {
    var row = queueRows[i]
    if (!row || row.waiting) return
    var j = i + by
    while (j >= 0 && j < queueRows.length && queueRows[j].waiting) j += by
    if (j < 0 || j >= queueRows.length) return
    var from = row.at, to = queueRows[j].at
    Quickshell.execDetached(["cliamp", "remote", "call", "queue.move", "--params", JSON.stringify({ from: from, to: to })])
    var next = queueTracks.slice()
    var t = next.splice(from, 1)[0]
    next.splice(to, 0, t)
    var cur = queueIndex
    if (cur === from) cur = to
    else if (from < cur && to >= cur) cur--
    else if (from > cur && to <= cur) cur++
    setQueue(next, cur, true)
    // The keyboard row follows the track.
    if (listCursor === i) for (var k = 0; k < queueRows.length; k++) if (queueRows[k].track === t) { listCursor = k; break }
    queueRefreshSoon.restart()
  }

  Process {
    id: queueListProc
    property bool skip: false
    command: [root.callScript, "--pages", "1000", "queue.list"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: if (!queueListProc.skip) root.takeQueueList(text) }
    onExited: function(code) { if (queueListProc.skip) { queueListProc.skip = false; return } if (code !== 0 && root.queueState === "loading") root.queueState = "error" }
  }
  // Re-read the queue once a change has settled.
  Timer { id: queueRefreshSoon; interval: 1500; onTriggered: if (root.listsOpen) root.refreshQueue() }

  // Disk cache for playlists & catalogs (Spotify, Radio, Podcasts) plus
  // per-source freshness TTL so switching sources doesn't re-fetch on every click.
  property var playlistCacheAt: ({})
  readonly property int playlistTtlMs: 3 * 60 * 1000
  readonly property var diskCachedSources: ({ spotify: true, radio: true, podcast: true })
  function savePlaylistsDiskCache() {
    var out = {}
    for (var k in diskCachedSources) {
      var list = playlistCache[k]
      if (Array.isArray(list) && list.length > 0) out[k] = { at: playlistCacheAt[k] || Date.now(), items: list.slice(0, 500) }
    }
    Quickshell.execDetached(["sh", "-c", 'mkdir -p "$1" && printf "%s" "$2" > "$1/playlists-cache.json"',
      "sh", stateDir, JSON.stringify(out)])
  }
  FileView {
    id: playlistsCacheFile
    path: root.stateDir + "/playlists-cache.json"
    printErrors: false
    onLoaded: {
      try {
        var data = JSON.parse(text())
        if (!data || typeof data !== "object") return
        var c = root.playlistCache, atMap = root.playlistCacheAt, albs = [], subs = {}
        var changed = false
        for (var src in root.diskCachedSources) {
          var entry = data[src]
          if (!entry || !Array.isArray(entry.items)) continue
          var out = []
          for (var i = 0; i < entry.items.length && out.length < 500; i++) {
            var p = entry.items[i]
            if (!p || typeof p.id !== "string" || p.id === "") continue
            var e = {
              id: p.id.slice(0, 1024),
              name: String(p.name || p.id).slice(0, 200),
              section: String(p.section || "").slice(0, 80),
              count: Number(p.count) || 0,
              provider: src
            }
            if (p.fav !== undefined) e.fav = !!p.fav
            if (p.isAlbum) {
              e.isAlbum = true
              e.albumId = String(p.albumId || "").slice(0, 1024)
              if (src === "spotify") albs.push(e)
            }
            if (src === "podcast" && e.id.indexOf("f:") === 0) subs[root.feedKey(e.id.slice(2))] = e.id.slice(2)
            out.push(e)
          }
          if (out.length > 0 && !c[src]) {
            c[src] = out
            // Mark disk-loaded entries slightly stale so a background refresh runs once if needed,
            // while still displaying instantly.
            atMap[src] = Number(entry.at) || 0
            changed = true
          }
        }
        if (!changed) return
        root.playlistCache = c
        root.playlistCacheAt = atMap
        if (albs.length > 0 && !root.albumRows["spotify"]) {
          var m = root.albumRows
          m["spotify"] = albs
          root.albumRows = m
        }
        if (Object.keys(subs).length > 0 && Object.keys(root.podcastSubs).length === 0) root.podcastSubs = subs
        if (c[root.pickedSource] && root.playlistsState !== "ready" && root.playlists.length === 0) {
          root.playlists = c[root.pickedSource]
          root.playlistsState = "ready"
          root.playlistsFor = root.pickedSource
        }
      } catch (e) {}
    }
  }

  // -- playlists
  // Sources with a catalog (radio, podcasts) list it: it holds their saved
  // entries as well as the top stations or shows. The rest list playlists.
  function loadPlaylists(force) {
    var src = pickedSource, s = findSource(src)
    if (s && s.setup) {
      playlists = []
      playlistsState = "error"
      playlistsFor = src
      return
    }
    var cached = playlistCache[src]
    var fresh = !force && cached && playlistCacheAt[src] && (Date.now() - playlistCacheAt[src] < playlistTtlMs)
    if (playlistsFor !== src) {
      playlists = cached || []
      playlistsState = cached ? "ready" : "loading"
      playlistsFor = src
    } else if (playlistsState !== "ready") {
      if (cached) { playlists = cached; playlistsState = "ready" }
      else playlistsState = "loading"
    }
    if (fresh) return
    playlistsProc.forSource = src
    // A catalog (radio's popular stations, the podcast charts) is loaded
    // into cliamp first, then listed with the source's own playlists.
    playlistsProc.command = [callScript].concat(s && s.catalog ? ["--catalog", "500"] : [],
      ["--pages", "1000", "provider.playlists", JSON.stringify({ provider: src })])
    rerun(playlistsProc)
    if (s && s.albums) loadAlbums(src)
  }
  // A change of source slides its page in from the side the wheel turned
  // from: sourceSlide runs from 1 to 0 as the library or the search results
  // settle into place.
  property string sourceWas: ""
  property int sourceDir: 1
  property real sourceSlide: 0
  NumberAnimation {
    id: sourceSlideAnim
    target: root
    property: "sourceSlide"
    from: 1
    to: 0
    duration: Style.duration(280)
    easing.type: Easing.OutCubic
  }
  onPickedSourceChanged: {
    // Which way round: the shorter one, as the wheel turns.
    var list = shownSources, a = -1, b = -1
    for (var i = 0; i < list.length; i++) {
      if (list[i].key === sourceWas) a = i
      if (list[i].key === pickedSource) b = i
    }
    if (a >= 0 && b >= 0 && a !== b) {
      var ahead = (b - a + list.length) % list.length
      sourceDir = ahead <= list.length - ahead ? 1 : -1
    }
    sourceWas = pickedSource
    if (pickerOpen && !Style.reduceMotion) sourceSlideAnim.restart()
    if (listsOpen && listsTab === "playlists") {
      openPlaylist = null
      podShowsOpen = false
      listCursor = -1
      loadPlaylists()
    }
  }

  function takePlaylists(raw, forSource) {
    if (forSource !== pickedSource) return
    var r = jobResult(raw)
    if (!r) {
      if (playlistsState !== "ready") playlistsState = "error"
      return
    }
    clearSignIn(forSource)
    var list = Array.isArray(r.items) ? r.items : []
    var out = []
    for (var i = 0; i < list.length; i++) {
      var pl = list[i]
      // cliamp marks subscribed shows in their name; they're already under
      // their own Subscriptions heading.
      if (!pl || !pl.id) continue
      var id = String(pl.id).slice(0, 1024), name = String(pl.name || pl.id)
      var e = { id: id, name: name.replace(/^\[subscribed\]\s*/i, "").slice(0, 200),
        section: String(pl.section || "").slice(0, 80), count: Number(pl.track_count) || 0, provider: forSource }
      // Radio: cliamp stars its favorites' names; the star is a button here,
      // and favorites get a heading of their own above the popular stations.
      if (forSource === "radio" && /^[cf]:/.test(id)) {
        e.fav = id.indexOf("f:") === 0 || /^★/.test(name)
        e.name = name.replace(/^★\s*/, "").slice(0, 200)
        e.section = id.indexOf("f:") === 0 ? "Favorites" : "Popular"
      }
      out.push(e)
    }
    if (forSource === "podcast") {
      takeSubsFrom(list)
    }
    if (forSource === "radio") {
      takeFavsFrom(list)
      // The plugin's favorites join cliamp's, after them (or after cliamp's
      // own two entries when it has none), each station once.
      var mine = []
      for (var j = 0; j < myStations.length; j++) {
        var st = myStations[j]
        if (radioFavs[st.url]) continue
        var bits = []
        if (st.meta["radio.country"]) bits.push(String(st.meta["radio.country"]).replace(/^The /, ""))
        mine.push({ id: "m:" + st.url, name: st.name + (st.meta["radio.bitrate"] ? " [" + st.meta["radio.bitrate"] + "k]" : "")
          + (bits.length ? " · " + bits[0] : ""), section: "Favorites", count: 0, provider: "radio", fav: true })
      }
      var at = 0
      for (var n = 0; n < out.length; n++) if (!/^c:/.test(out[n].id)) at = n + 1
      out = out.slice(0, at).concat(mine).concat(out.slice(at))
    }
    // The same list read again (a star changed, or the cached one refreshed).
    if (albumRows[forSource]) out = out.concat(albumRows[forSource])
    if (playlistsState === "ready") keepScroll(playlistList, function() { root.playlists = out })
    else playlists = out
    playlistsState = "ready"
    var cache = playlistCache
    cache[forSource] = out
    playlistCache = cache
    var atMap = playlistCacheAt
    atMap[forSource] = Date.now()
    playlistCacheAt = atMap
    if (diskCachedSources[forSource]) savePlaylistsDiskCache()
  }

  // -- podcast episodes: new, started, played
  //
  // cliamp remembers how far each episode was listened to, in
  // podcast_progress.json; an episode heard to its end counts as played. It
  // has no way to mark one by hand, so those marks are kept here, in
  // <stateDir>/episodes.json, and win over cliamp's position: single
  // episodes marked played or not, and per show a day up to which all of
  // its episodes count as played (which covers ones never loaded).
  readonly property string cliampDir: Quickshell.env("CLIAMP_CONFIG_DIR")
    || ((Quickshell.env("XDG_CONFIG_HOME") || (Quickshell.env("HOME") + "/.config")) + "/cliamp")
  property var podProgress: ({})      // cliamp's: episode key -> { pos, dur } in seconds
  property var podMarks: ({})         // ours: episode key -> true (played) or false (not played)
  property var podBefore: ({})        // ours: feed -> "YYYY-MM-DD"
  property bool podHidePlayed: false
  // Subscribed shows are a grid of their artwork at the top of the Shows
  // tab. cliamp keeps each show's artwork address with the subscription
  // (podcast_subscriptions.json); provider.playlists doesn't carry it.
  property var podArt: ({})   // feed -> image address
  function podArtFor(feed) { return podArt[feedKey(feed)] || "" }
  // An episode's picture: its show's cover, or else the one the feed names.
  function episodeArt(t) {
    var a = podArtFor(episodeFeed(t))
    if (a !== "") return a
    var own = t && typeof t.album_art_url === "string" ? t.album_art_url : ""
    return /^https:\/\/[^\s"'<>\\]+$/.test(own) ? own : ""
  }
  FileView {
    id: podSubsFile
    path: root.cliampDir + "/podcast_subscriptions.json"
    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      try {
        var list = JSON.parse(text()), out = {}, subs = {}
        if (!Array.isArray(list)) return
        for (var i = 0; i < list.length && i < 2000; i++) {
          var e = list[i]
          if (!e || typeof e.feed_url !== "string") continue
          var feed = e.feed_url
          if (feed.length <= 1024 && /^https?:\/\/\S+$/.test(feed)) subs[root.feedKey(feed)] = feed
          if (typeof e.artwork !== "string") continue
          var art = e.artwork
          if (art.length > 1024 || !/^https:\/\/[^\s"'<>\\]+$/.test(art)) continue
          // The directory's image host scales to any size asked for: ask
          // for a tile's worth, not the 600 px original.
          out[root.feedKey(feed)] = art.replace(/\/\d{2,4}x\d{2,4}bb(\.[a-z]{3,4})$/, "/300x300bb$1")
        }
        root.podArt = out
        if (Object.keys(subs).length > 0 && Object.keys(root.podcastSubs).length === 0) root.podcastSubs = subs
      } catch (err) {}
    }
  }
  readonly property int podGridCols: 3
  // The top of the Shows list is the head: the "Latest episodes" row (when
  // there are subscriptions), then the subscriptions as the grid's tiles.
  // The rest of the list follows as rows. The keyboard cursor counts through
  // all of them in `playlists` order.
  readonly property int podGridStart: 0
  readonly property int podGridCount: {
    if (pickedSource !== "podcast") return 0
    var n = podGridStart
    while (n < playlists.length && playlists[n].provider === "podcast" && playlists[n].section === "Subscriptions"
        && /^f:/.test(playlists[n].id)) n++
    return n - podGridStart
  }
  readonly property int podHead: podGridStart + podGridCount
  // Up or down within the head: a row of the grid at a time, and to the
  // rows above and below it.
  function stepPodHead(cur, dir, rows) {
    var start = podGridStart, count = podGridCount, head = podHead, cols = podGridCols
    var lastRow = count > 0 ? Math.floor((count - 1) / cols) : 0
    if (cur < start) return dir < 0 ? cur : count > 0 ? start : head < rows ? head : cur
    if (cur >= head) return count > 0 ? start + lastRow * cols : start > 0 ? 0 : cur
    var t = cur - start
    if (dir < 0) return t - cols >= 0 ? cur - cols : start > 0 ? 0 : cur
    if (t + cols < count) return cur + cols
    if (Math.floor(t / cols) < lastRow) return head - 1
    return head < rows ? head : cur
  }

  // -- the latest episodes of every subscribed show, as one list
  // cliamp has no such list, so the newest few of each show are asked for
  // (six shows at a time) and put together newest first. It opens like a
  // show's page, and the last one read is shown while it is read again.
  readonly property var latestEntry: ({ id: "latest:", name: "Latest episodes", section: "Subscriptions", count: 0,
    provider: "podcast", latest: true })
  readonly property int latestPerShow: 5
  readonly property int latestMax: 150
  property var latestEpisodes: []
  property string latestState: "idle"   // idle | loading | ready | error
  property real latestAt: 0
  readonly property bool latestLoading: latestProc.running
  readonly property var latestShown: podHidePlayed
    ? latestEpisodes.filter(function(t) { return episodeState(t) !== "played" })
    : latestEpisodes
  function saveLatestCache(list, at) {
    var payload = JSON.stringify({ at: at, episodes: list.slice(0, latestMax) })
    Quickshell.execDetached(["sh", "-c", 'mkdir -p "$1" && printf "%s" "$2" > "$1/latest-episodes.json"',
      "sh", stateDir, payload])
  }
  FileView {
    id: latestCacheFile
    path: root.stateDir + "/latest-episodes.json"
    printErrors: false
    onLoaded: {
      try {
        var data = JSON.parse(text())
        if (!data || !Array.isArray(data.episodes)) return
        var out = []
        for (var i = 0; i < data.episodes.length && out.length < root.latestMax; i++) {
          var t = root.cleanTrack(data.episodes[i])
          if (t && root.episodeKey(t) !== "") out.push(t)
        }
        if (out.length === 0) return
        if (root.latestEpisodes.length === 0) {
          root.latestEpisodes = out
          root.latestAt = Number(data.at) || 0
          root.latestState = "ready"
        }
      } catch (e) {}
    }
  }
  function ensureLatest() {
    if (!hasPodcastSubs) { latestState = "ready"; return }
    if (latestEpisodes.length > 0) latestState = "ready"
    if (latestEpisodes.length === 0 || Date.now() - latestAt > 5 * 60 * 1000) {
      if (latestEpisodes.length === 0) latestState = "loading"
      if (!latestProc.running) loadLatest()
    }
  }
  property var latestBuf: []
  function loadLatest() {
    var feeds = []
    for (var k in podcastSubs) feeds.push(podcastSubs[k])
    if (feeds.length === 0) { latestState = "ready"; playlistTracksState = "ready"; return }
    latestBuf = []
    if (latestEpisodes.length === 0) latestState = "loading"
    var args = feeds.slice(0, 500).map(function(f) {
      return JSON.stringify({ provider: "podcast", playlist: "f:" + f, offset: 0, limit: root.latestPerShow })
    })
    // Run 10 feeds in parallel with an 8 s per-feed cap so one slow feed
    // never stalls the rest, streaming each show's JSON line as it finishes.
    latestProc.command = ["sh", "-c",
      'for p in "$@"; do printf "%s\\0" "$p"; done'
      + ' | xargs -0 -P 10 -n 1 sh -c \'out=$(timeout 8 cliamp remote call provider.tracks --params "$1" 2>/dev/null | tr -d "\\n"); [ -n "$out" ] && printf "%s\\n" "$out"\' sh; true', "sh"].concat(args)
    rerun(latestProc)
  }
  function takeLatestLine(line) {
    if (!line || line.trim() === "") return
    var r = jobResult(line)
    if (!r || !Array.isArray(r.items)) return
    var added = false
    for (var j = 0; j < r.items.length && j < latestPerShow; j++) {
      var t = cleanTrack(r.items[j])
      if (t && episodeKey(t) !== "") {
        latestBuf.push({ t: t, day: episodeDate(t), n: latestBuf.length })
        added = true
      }
    }
    // On a cold load (no cached episodes yet), stream results onto the screen
    // as feeds arrive instead of waiting for the slowest one.
    if (added && latestEpisodes.length === 0 && !latestFlush.running) latestFlush.start()
  }
  function applyLatest(finalize) {
    var all = latestBuf.slice()
    var showing = !!openPlaylist && openPlaylist.latest === true
    if (all.length === 0) {
      if (finalize) {
        if (latestState === "loading") latestState = latestProc.failed ? "error" : "ready"
        if (showing && playlistTracksState === "loading") playlistTracksState = latestProc.failed ? "error" : "ready"
      }
      return
    }
    // Newest first; episodes of one day stay in the order they came.
    all.sort(function(a, b) { return a.day < b.day ? 1 : a.day > b.day ? -1 : a.n - b.n })
    var out = all.slice(0, latestMax).map(function(e) { return e.t })
    if (latestState === "ready") keepScroll(latestList, function() { root.latestEpisodes = out })
    else latestEpisodes = out
    latestState = "ready"
    if (finalize) {
      latestAt = Date.now()
      saveLatestCache(out, latestAt)
    }
    if (!showing) return
    playlistLoaded = out.length
    playlistTotal = out.length
    if (playlistTracksState === "ready") keepScroll(plTrackList, function() { root.playlistTracks = out })
    else playlistTracks = out
    playlistTracksState = "ready"
  }
  Timer {
    id: latestFlush
    interval: 250
    onTriggered: root.applyLatest(false)
  }
  Process {
    id: latestProc
    property bool skip: false
    property bool failed: false
    stdout: SplitParser { onRead: function(line) { if (!latestProc.skip) root.takeLatestLine(line) } }
    onExited: function(code) {
      latestFlush.stop()
      if (latestProc.skip) { latestProc.skip = false; return }
      latestProc.failed = code !== 0
      root.applyLatest(true)
    }
  }
  FileView {
    id: progressFile
    path: root.cliampDir + "/podcast_progress.json"
    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      try {
        var eps = JSON.parse(text()).episodes, out = {}, n = 0
        if (!eps || typeof eps !== "object") return
        for (var k in eps) {
          var e = eps[k]
          if (!e || k.length > 4096 || ++n > 20000) continue
          out[k] = { pos: Number(e.position_sec) || 0, dur: Number(e.duration_sec) || 0 }
        }
        root.podProgress = out
      } catch (err) {}
    }
  }
  FileView {
    id: podFile
    path: root.stateDir + "/episodes.json"
    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      try {
        var d = JSON.parse(text())
        if (!d || typeof d !== "object") return
        var marks = {}, before = {}, n = 0
        if (d.marks && typeof d.marks === "object")
          for (var k in d.marks) if (typeof d.marks[k] === "boolean" && k.length <= 4096 && ++n <= 20000) marks[k] = d.marks[k]
        if (d.before && typeof d.before === "object")
          for (var f in d.before) if (/^\d{4}-\d{2}-\d{2}$/.test(d.before[f]) && f.length <= 2048) before[f] = d.before[f]
        root.podMarks = marks
        root.podBefore = before
        root.podHidePlayed = d.hidePlayed === true
      } catch (err) {}
    }
  }
  function savePod() {
    Quickshell.execDetached(["sh", "-c", 'mkdir -p "$1" && printf "%s" "$2" > "$1/episodes.json"',
      "sh", stateDir, JSON.stringify({ marks: podMarks, before: podBefore, hidePlayed: podHidePlayed })])
  }
  function episodeFeed(t) {
    var m = t && t.provider_meta
    return m && typeof m["podcast.feed"] === "string" ? m["podcast.feed"] : ""
  }
  // The name cliamp files an episode's position under: its feed and its guid.
  function episodeKey(t) {
    var m = t && t.provider_meta
    if (!m || typeof m["podcast.feed"] !== "string" || typeof m["podcast.guid"] !== "string") return ""
    return m["podcast.feed"] + "\u0000" + m["podcast.guid"]
  }
  function episodeDate(t) {
    var m = t && t.provider_meta, d = m ? String(m["podcast.published"] || "") : ""
    return /^\d{4}-\d{2}-\d{2}/.test(d) ? d.slice(0, 10) : ""
  }
  readonly property var monthNames: ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
  // "Nov 28" this year, "Nov 2023" before.
  function episodeDay(t) {
    var d = episodeDate(t)
    if (d === "") return ""
    var mon = monthNames[Number(d.slice(5, 7)) - 1] || ""
    return d.slice(0, 4) === String(new Date().getFullYear()) ? mon + " " + Number(d.slice(8, 10)) : mon + " " + d.slice(0, 4)
  }
  function episodeHeard(t) {
    var p = podProgress[episodeKey(t)]
    return p && p.dur > 0 && (p.pos >= p.dur - 60 || p.pos >= p.dur * 0.97)
  }
  // "played", "started" or "new".
  function episodeState(t) {
    var key = episodeKey(t)
    if (key === "") return "new"
    var mark = podMarks[key]
    if (mark === true) return "played"
    var heard = episodeHeard(t)
    if (mark !== false) {
      if (heard) return "played"
      var cut = podBefore[episodeFeed(t)], day = episodeDate(t)
      if (cut && day !== "" && day <= cut) return "played"
    }
    var p = podProgress[key]
    return p && !heard && p.pos >= 30 ? "started" : "new"
  }
  function episodeLeft(t) {
    var p = podProgress[episodeKey(t)]
    if (!p || p.dur <= 0) return ""
    var m = Math.max(1, Math.round((p.dur - p.pos) / 60))
    return (m >= 60 ? Math.floor(m / 60) + " h " + (m % 60) + " min" : m + " min") + " left"
  }
  function setEpisodeMark(key, played) {
    if (key === "") return
    var m = {}
    for (var k in podMarks) m[k] = podMarks[k]
    m[key] = played
    podMarks = m
    savePod()
  }
  // Played or not, by hand.
  function toggleEpisode(t) { setEpisodeMark(episodeKey(t), episodeState(t) !== "played") }
  // This episode and every older one of its show.
  function markOlderPlayed(t) {
    var feed = episodeFeed(t), day = episodeDate(t)
    if (feed === "" || day === "") { toggleEpisode(t); return }
    var b = {}, m = {}
    for (var f in podBefore) b[f] = podBefore[f]
    b[feed] = day
    // Older ones marked "not played" before are played now too.
    for (var k in podMarks) if (!(k.indexOf(feed + "\u0000") === 0 && podMarks[k] === false)) m[k] = podMarks[k]
    podBefore = b
    podMarks = m
    savePod()
  }
  // A whole show: everything up to today played, or (again) all of that undone.
  function showAllPlayed(feed) { return typeof podBefore[feed] === "string" && podBefore[feed] >= new Date().toISOString().slice(0, 10) }
  function toggleShowPlayed(feed) {
    if (feed === "") return
    var undo = showAllPlayed(feed), b = {}, m = {}
    for (var f in podBefore) if (f !== feed) b[f] = podBefore[f]
    if (!undo) b[feed] = new Date().toISOString().slice(0, 10)
    for (var k in podMarks) if (k.indexOf(feed + "\u0000") !== 0) m[k] = podMarks[k]
    podBefore = b
    podMarks = m
    savePod()
  }
  function toggleHidePlayed() { podHidePlayed = !podHidePlayed; savePod() }

  // An episode that plays to its end is marked played. Played on its own
  // (not as part of a show loaded whole), playback then stops rather than
  // rolling on into whatever follows it in the queue.
  property string podEndingPath: ""
  Timer {
    interval: 15000
    repeat: true
    running: root.playingSource === "podcast" && root.isPlaying
    onTriggered: {
      root.refreshStatus()
      if (!(root.duration > 120) || !root.nowFresh) return
      var left = root.duration - root.estimatedPosition()
      if (left > 40) { root.podEndingPath = ""; podStop.stop(); return }
      var key = root.episodeKey(root.nowTrack)
      if (key !== "" && root.podMarks[key] !== true) root.setEpisodeMark(key, true)
      root.podEndingPath = root.nowPlaylist === "" ? root.currentPath : ""
      if (root.podEndingPath !== "" && !podStop.running) {
        podStop.interval = Math.max(500, (left + 0.8) * 1000)
        podStop.restart()
      }
    }
  }
  // The end itself: whatever cliamp has moved on to (the next thing in the
  // queue, or with repeat the same episode again) is paused.
  Timer {
    id: podStop
    onTriggered: {
      if (root.podEndingPath === "") return
      var left = root.duration - root.estimatedPosition()
      if (root.currentPath === root.podEndingPath && root.isPlaying && left > 0.3 && left <= 60) {
        interval = (left + 0.8) * 1000
        restart()
        return
      }
      root.podEndingPath = ""
      root.holdPodStop()
    }
  }
  // cliamp is between tracks for a moment when one ends ("not playing",
  // then playing again): the stop holds for a few seconds, so whatever it
  // starts next is paused (see onIsPlayingChanged).
  property real podStopUntil: 0
  function holdPodStop() {
    podStopUntil = Date.now() + 5000
    if (isPlaying && player) player.pause()
  }

  // -- albums
  // Some sources list albums of their own (Mixcloud's shows, a media
  // server's library). They join the source's list under their own heading.
  property var albumRows: ({})   // source -> rows
  function loadAlbums(src) {
    albumsProc.forSource = src
    albumsProc.command = ["cliamp", "remote", "call", "provider.albums", "--params",
      JSON.stringify({ provider: src, offset: 0, limit: 100 })]
    rerun(albumsProc)
  }
  function takeAlbums(raw, forSource) {
    var r = jobResult(raw)
    if (!r || !Array.isArray(r.items)) return
    var rows = []
    for (var i = 0; i < r.items.length && rows.length < 100; i++) {
      var a = r.items[i]
      if (!a || (typeof a.id !== "string" && typeof a.id !== "number")) continue
      var id = String(a.id).slice(0, 1024), name = String(a.name || id).slice(0, 200)
      var who = String(a.artist || "").slice(0, 100)
      rows.push({ id: "album:" + id, albumId: id, name: who ? name + " · " + who : name, section: "Albums",
        count: Number(a.track_count) || 0, provider: forSource, isAlbum: true })
    }
    var m = albumRows
    m[forSource] = rows
    albumRows = m
    if (playlistsFor === forSource && pickedSource === forSource && playlistsState === "ready") {
      var list = playlists.filter(function(pl) { return !pl.isAlbum }).concat(rows)
      keepScroll(playlistList, function() { root.playlists = list })
      var cache = playlistCache
      cache[forSource] = list
      playlistCache = cache
      var atMap = playlistCacheAt
      atMap[forSource] = Date.now()
      playlistCacheAt = atMap
      if (diskCachedSources[forSource]) savePlaylistsDiskCache()
    }
  }
  Process {
    id: albumsProc
    property bool skip: false
    property string forSource: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: if (!albumsProc.skip) root.takeAlbums(text, albumsProc.forSource) }
    onExited: skip = false
  }

  // In-memory LRU cache for opened playlists, albums and podcast shows so
  // drilling in and out is instant (5 min TTL).
  property var tracklistCache: ({})
  property var tracklistCacheOrder: []
  readonly property int tracklistCacheMax: 24
  readonly property int tracklistTtlMs: 5 * 60 * 1000
  function trackCacheKey(provider, id, isAlbum) {
    return (provider || "spotify") + "\u0000" + (isAlbum ? "a:" : "p:") + String(id || "")
  }
  function putTrackCache(key, tracks, total, loaded) {
    if (!key || !Array.isArray(tracks) || tracks.length === 0) return
    var m = tracklistCache, ord = tracklistCacheOrder.filter(function(k) { return k !== key })
    m[key] = { tracks: tracks, total: total, loaded: loaded, at: Date.now() }
    ord.push(key)
    while (ord.length > tracklistCacheMax) {
      var evict = ord.shift()
      delete m[evict]
    }
    tracklistCache = m
    tracklistCacheOrder = ord
  }

  function openPlaylistTracks(pl) {
    // One of the plugin's favorite stations: play it.
    if (/^m:/.test(pl.id)) {
      var url = pl.id.slice(2)
      var st = myStations.filter(function(x) { return x.url === url })[0]
      if (st) playMyStation(st)
      showPlayer()
      return
    }
    // Every show's newest episodes: what was read last time, at once, and
    // read again if that was a while ago.
    if (pl.latest === true) {
      openPlaylist = pl
      playlistTracks = latestEpisodes
      playlistTotal = latestEpisodes.length
      playlistLoaded = latestEpisodes.length
      playlistTracksState = latestEpisodes.length > 0 ? "ready" : "loading"
      if (latestEpisodes.length === 0 || Date.now() - latestAt > 5 * 60 * 1000) loadLatest()
      return
    }
    openPlaylist = pl
    var ckey = trackCacheKey(pl.provider, pl.isAlbum ? pl.albumId : pl.id, pl.isAlbum)
    var cached = tracklistCache[ckey]
    if (cached && cached.tracks && cached.tracks.length > 0) {
      playlistTracks = cached.tracks
      playlistTotal = cached.total
      playlistLoaded = cached.loaded
      playlistTracksState = "ready"
      if (Date.now() - cached.at < tracklistTtlMs) return
    } else {
      playlistTracks = []
      playlistTotal = 0
      playlistLoaded = 0
      playlistTracksState = "loading"
    }
    plTracksProc.forId = pl.id
    // Podcast feeds run to thousands of episodes; the newest few hundred will do.
    plTracksProc.command = pl.isAlbum
      ? [callScript, "--pages", "1000", "provider.album_tracks", JSON.stringify({ provider: pl.provider, album: pl.albumId })]
      : [callScript, "--pages", pl.provider === "podcast" ? "200" : "1000", "provider.tracks",
          JSON.stringify({ provider: pl.provider || "spotify", playlist: pl.id })]
    rerun(plTracksProc)
  }

  function takePlaylistTracks(raw, forId) {
    if (!openPlaylist || openPlaylist.id !== forId) return
    var r = jobResult(raw)
    if (!r) { if (playlistTracksState !== "ready") playlistTracksState = "error"; return }
    // Spotify answers with no tracks at all for some playlists (its own and
    // algorithmic ones): that is an empty list, not a failure.
    var list = Array.isArray(r.items) ? r.items : []
    var out = []
    for (var i = 0; i < list.length; i++) {
      var t = cleanTrack(list[i])
      if (t) out.push(t)
    }
    // A radio station is a single live stream, and some albums are one long
    // track (a Mixcloud show): play it rather than list it.
    if (out.length === 1 && (out[0].live || openPlaylist.isAlbum)) {
      var pl = openPlaylist
      openPlaylist = null
      playPlaylist(pl, 0)
      return
    }
    playlistLoaded = list.length
    playlistTotal = Math.max(list.length, Number(r.total) || 0)
    if (playlistTracksState === "ready") keepScroll(plTrackList, function() { root.playlistTracks = out })
    else playlistTracks = out
    playlistTracksState = "ready"
    putTrackCache(trackCacheKey(openPlaylist.provider, openPlaylist.isAlbum ? openPlaylist.albumId : openPlaylist.id, openPlaylist.isAlbum),
      out, playlistTotal, playlistLoaded)
    if (epQuery !== "" && playlistLoaded < playlistTotal) Qt.callLater(loadMoreEpisodes)
  }

  // The playlist replaces the queue and plays from track `index`, so
  // skipping carries on through the playlist. Songs waiting to play next
  // are kept. Returns to the player after.
  function playPlaylist(pl, index) {
    if (!pl) return
    var load = loadOp(pl.isAlbum ? { provider: pl.provider, album: pl.albumId }
      : { provider: pl.provider || "spotify", playlist: pl.id }, index)
    withQueue(function(q) {
      root.runOps([load].concat(root.requeueOps(root.pendingOf(q))))
    })
    queuePlaced = false
    queueState = "loading"
    setQueue([], -1, false)
    showPlayer()
    refreshSoon.restart()
    playlistLoadedRefresh.restart()
    queueRefresh.restart()
  }
  // A playlist load takes a moment; read the queue after it.
  Timer {
    id: playlistLoadedRefresh
    interval: 2500
    // The queue is the new one now: find the playing track in it again.
    onTriggered: if (root.listsOpen) { root.queuePlaced = false; root.refreshQueue() }
  }

  // -- podcast subscriptions
  // cliamp keeps them: subscribing is its "favorite" on a show, a toggle, so
  // the current state is checked before each call. They head the Shows
  // list, and a show's page (from search or the Shows list) has a button for
  // them, or Ctrl+S. ./setup.sh podcasts imports a whole OPML export.
  property var podcastSubs: ({})   // feed key -> the feed URL cliamp has
  function feedKey(url) { return String(url || "").replace(/^[A-Za-z]+:\/\//, "").replace(/\/+$/, "").toLowerCase() }
  function isSubscribed(feed) { return feed !== "" && podcastSubs[feedKey(feed)] !== undefined }
  function takeSubsFrom(list) {
    var m = {}
    for (var i = 0; i < list.length; i++) {
      var id = String(list[i] && list[i].id || "")
      if (id.indexOf("f:") === 0) m[feedKey(id.slice(2))] = id.slice(2)
    }
    podcastSubs = m
  }
  function loadSubs() {
    if (!findSource("podcast") || subsProc.running) return
    subsProc.running = true
  }
  // The show Ctrl+S acts on: the one open (a podcast album in search, or a
  // show from the Shows list), else the one the keyboard cursor is on.
  readonly property string openShowFeed: {
    if (searchOpen && browseAlbum && browseAlbum.provider === "podcast") return String(browseAlbum.id)
    if (searchOpen && !browseAlbum && !browseArtist && searchCursor >= 0) {
      var r = searchRows[searchCursor]
      if (r && r.kind === "album" && r.item && r.item.provider === "podcast") return String(r.item.id)
    }
    if (listsOpen && listsTab === "playlists" && openPlaylist && openPlaylist.provider === "podcast" && !latestOpen)
      return String(openPlaylist.id).replace(/^[cf]:/, "")
    if (listsOpen && listsTab === "playlists" && !openPlaylist && !podLatestView && pickedSource === "podcast" && listCursor >= 0) {
      var pl = playlists[listCursor]
      if (pl && /^[cf]:https?:/.test(pl.id)) return pl.id.slice(2)
    }
    return ""
  }
  function toggleSubscribe(feed) {
    if (!/^https?:\/\/\S+$/.test(feed) || feed.length > 1024 || subToggle.running) return
    var on = isSubscribed(feed), key = feedKey(feed)
    // Unsubscribing goes by the address cliamp saved it under.
    var id = on ? "f:" + podcastSubs[key] : "c:" + feed
    var m = {}
    for (var k in podcastSubs) if (k !== key) m[k] = podcastSubs[k]
    if (!on) m[key] = feed
    podcastSubs = m
    subToggle.command = ["cliamp", "remote", "call", "provider.favorite", "--params",
      JSON.stringify({ provider: "podcast", playlist: id })]
    subToggle.running = true
  }
  Process {
    id: subsProc
    command: ["cliamp", "remote", "call", "provider.playlists", "--params", "{\"provider\":\"podcast\",\"offset\":0,\"limit\":500}"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var r = root.jobResult(text)
        if (r && Array.isArray(r.items)) root.takeSubsFrom(r.items)
      }
    }
  }
  // -- radio favorites
  // cliamp's favorite stations: a toggle (provider.favorite) on a station in
  // its Stations list ("c:N", the Nth station of a list that changes over
  // time) or on a favorite ("f:" + its stream URL). cliamp can't favorite a
  // station found by search (or near you), so those stars are kept here
  // instead, in ~/.local/state/jok.guiamp/radio-favorites.json. Both
  // kinds head the Stations tab together, and any station can be starred:
  // in the list, in search results, or the one playing.
  property var radioFavs: ({})   // cliamp's: stream URL -> true
  property var myStations: []    // the plugin's: [{ name, url, meta }]
  function isCliampFav(url) { return url !== "" && radioFavs[url] === true }
  function isMyFav(url) {
    for (var i = 0; i < myStations.length; i++) if (myStations[i].url === url) return true
    return false
  }
  function isFavStation(url) { return isCliampFav(url) || isMyFav(url) }

  FileView {
    id: myStationsFile
    path: root.stateDir + "/radio-favorites.json"
    printErrors: false
    onLoaded: {
      try {
        var list = JSON.parse(text())
        if (!Array.isArray(list)) return
        var out = []
        for (var i = 0; i < list.length && out.length < 200; i++) {
          var st = list[i]
          if (!st || typeof st.url !== "string" || !/^https?:\/\/\S+$/.test(st.url) || st.url.length > 2048) continue
          var meta = {}
          if (st.meta && typeof st.meta === "object")
            for (var k in st.meta) if (typeof st.meta[k] === "string" && k.length <= 64) meta[k] = st.meta[k].slice(0, 512)
          out.push({ name: String(st.name || st.url).slice(0, 200), url: st.url, meta: meta })
        }
        root.myStations = out
      } catch (e) {}
    }
  }
  function setMyStations(list) {
    myStations = list
    Quickshell.execDetached(["sh", "-c", 'mkdir -p "$1" && printf "%s" "$2" > "$1/radio-favorites.json"',
      "sh", stateDir, JSON.stringify(list)])
    var cache = playlistCache
    delete cache["radio"]
    playlistCache = cache
    if (listsOpen && listsTab === "playlists" && pickedSource === "radio" && !openPlaylist) loadPlaylists(true)
  }
  // Star or unstar one of the plugin's own: a station as cliamp hands it over
  // ({ title, path, provider_meta }), or from the playing track.
  function toggleMyStation(name, url, meta) {
    if (!/^https?:\/\/\S+$/.test(url) || url.length > 2048) return
    if (isMyFav(url)) { setMyStations(myStations.filter(function(st) { return st.url !== url })); return }
    var m = {}
    if (meta && typeof meta === "object")
      for (var k in meta) if (typeof meta[k] === "string" && k.length <= 64) m[k] = meta[k].slice(0, 512)
    setMyStations([{ name: String(name || url).slice(0, 200), url: url, meta: m }].concat(myStations).slice(0, 200))
  }
  // A station row in search results: cliamp's favorite if it is one, else the plugin's.
  function toggleSearchStation(t) {
    if (!t || !t.live) return
    if (isCliampFav(t.path)) toggleStation({ id: "f:" + t.path })
    else toggleMyStation(t.title, t.path, t.provider_meta)
  }
  // Play one of the plugin's favorites: a station is a single live stream.
  function playMyStation(st) {
    var track = { title: st.name, path: st.url, stream: true, live: true }
    if (st.meta && Object.keys(st.meta).length > 0) track.provider_meta = st.meta
    playOnly(track)
  }
  function takeFavsFrom(list) {
    var m = {}
    for (var i = 0; i < list.length; i++) {
      var id = String(list[i] && list[i].id || "")
      if (id.indexOf("f:") === 0) m[id.slice(2)] = true
    }
    radioFavs = m
  }
  function loadFavs() {
    if (!findSource("radio") || favsProc.running || favStep.running) return
    favsProc.running = true
  }
  // The playing station's place in the Stations list, when it was played from there.
  readonly property string playingStationId: {
    var m = /^radio:(c:\d+)$/.exec(nowPlaylist)
    return isLive && m ? m[1] : ""
  }
  readonly property bool canFavPlaying: isLive && /^https?:\/\/\S+$/.test(currentPath)
  // Star or unstar a station: a row of the Stations tab ({ id, fav }), or the
  // one playing (no argument).
  function toggleStation(row) {
    if (favStep.running) return
    // One of the plugin's own favorites (a row of the list, or playing).
    if (row && /^m:/.test(row.id)) { toggleMyStation(row.name, row.id.slice(2), null); return }
    if (!row && !isCliampFav(currentPath) && (isMyFav(currentPath) || playingStationId === "")) {
      var meta = nowTrack.provider_meta && typeof nowTrack.provider_meta === "object" ? nowTrack.provider_meta : null
      toggleMyStation(station || title, currentPath, meta)
      return
    }
    var id, checkUrl = ""
    if (row) id = row.id
    else if (isCliampFav(currentPath)) id = "f:" + currentPath
    else { id = playingStationId; checkUrl = currentPath }
    if (!/^(c:\d+|f:\S+)$/.test(id)) return
    // Shown at once; the list read back after the call settles it.
    if (!row) {
      var m = {}
      for (var u in radioFavs) if (u !== currentPath) m[u] = true
      if (checkUrl !== "") m[currentPath] = true
      radioFavs = m
    } else if (row.fav !== undefined) {
      var list = playlists.slice()
      for (var i = 0; i < list.length; i++) if (list[i].id === row.id) {
        var copy = {}
        for (var k in list[i]) copy[k] = list[i][k]
        copy.fav = !copy.fav
        list[i] = copy
      }
      keepScroll(playlistList, function() { root.playlists = list })
    }
    favStep.checkUrl = checkUrl
    favStep.id = id
    // The favorites just before the toggle and just after, a line each.
    favStep.command = ["sh", "-c",
      'cliamp remote call provider.playlists --params "$2" | tr -d "\\n"; echo; '
      + 'cliamp remote call provider.favorite --params "$1" >/dev/null 2>&1; '
      + 'cliamp remote call provider.playlists --params "$2" | tr -d "\\n"',
      "sh", JSON.stringify({ provider: "radio", playlist: id }),
      JSON.stringify({ provider: "radio", offset: 0, limit: 500 })]
    favStep.running = true
  }
  function takeFavStep(text) {
    var lines = String(text || "").split("\n").filter(function(l) { return l.trim() !== "" })
    var was = lines.length >= 2 ? jobResult(lines[0]) : null
    var r = lines.length >= 1 ? jobResult(lines[lines.length - 1]) : null
    if (r && Array.isArray(r.items)) takeFavsFrom(r.items)
    // Starring the playing station by its place in the list: if the list had
    // moved on, the toggle hit another station. Undo it: take a new star off
    // again, or give back one it took away (the same toggle once more). Only
    // with the list from just before the toggle to compare against.
    if (r && was && Array.isArray(was.items) && favStep.checkUrl !== "" && !isCliampFav(favStep.checkUrl)) {
      var before = []
      for (var w = 0; w < was.items.length; w++) {
        var wid = String(was.items[w] && was.items[w].id || "")
        if (wid.indexOf("f:") === 0) before.push(wid.slice(2))
      }
      var lost = before.filter(function(u) { return !root.isCliampFav(u) })
      if (lost.length > 0) {
        Quickshell.execDetached(["cliamp", "remote", "call", "provider.favorite", "--params",
          JSON.stringify({ provider: "radio", playlist: favStep.id })])
        var back = {}
        for (var b in radioFavs) back[b] = true
        for (var j = 0; j < lost.length; j++) back[lost[j]] = true
        radioFavs = back
      }
      for (var u in radioFavs) {
        if (before.indexOf(u) < 0 && lost.length === 0) {
          Quickshell.execDetached(["cliamp", "remote", "call", "provider.favorite", "--params",
            JSON.stringify({ provider: "radio", playlist: "f:" + u })])
          var m = {}
          for (var k in radioFavs) if (k !== u) m[k] = true
          radioFavs = m
        }
      }
    }
    var cache = playlistCache
    delete cache["radio"]
    playlistCache = cache
    if (listsOpen && listsTab === "playlists" && pickedSource === "radio" && !openPlaylist) loadPlaylists(true)
  }
  Process {
    id: favsProc
    command: ["cliamp", "remote", "call", "provider.playlists", "--params", "{\"provider\":\"radio\",\"offset\":0,\"limit\":500}"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var r = root.jobResult(text)
        if (r && Array.isArray(r.items)) root.takeFavsFrom(r.items)
      }
    }
  }
  Process {
    id: favStep
    property string checkUrl: ""
    property string id: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.takeFavStep(text) }
  }

  // -- importing podcasts (OPML)
  // Most podcast apps (Pocket Casts, Apple Podcasts, Overcast, AntennaPod)
  // export their subscriptions as an OPML file. Import (or Ctrl+O) in the
  // Shows tab picks one with the desktop's file chooser, then subscribes to
  // each show in turn. cliamp only subscribes to a show it has met in a
  // search since it started, so each one is looked up by name first: the
  // result with the file's feed, or else the one with exactly its name (the
  // directory then lists the show under another address). Subscribing is a
  // toggle, so shows cliamp already has are skipped, each call is checked
  // against cliamp's list after it, and one that unsubscribed a show (kept
  // under another address) is undone.
  property string importState: "idle"   // idle | picking | reading | running | done | error
  property var importQueue: []
  property int importTotal: 0
  property int importDone: 0
  property string importNow: ""         // the show being subscribed to
  property int importAdded: 0
  property int importSkipped: 0
  property var importFailed: []         // names cliamp couldn't find or subscribe to
  property string importMessage: ""     // the error, when importState is "error"
  readonly property bool importBusy: importState === "picking" || importState === "reading" || importState === "running"

  function startImport() {
    if (importBusy || !findSource("podcast")) return
    importState = "picking"
    // The chooser is a window of its own: step aside for it.
    popupOpen = false
    importPick.running = true
  }
  // Back to the Shows tab, where the progress shows.
  function showImport() {
    popupOpen = true
    Qt.callLater(function() {
      root.pendingSourceNumber = 0
      root.userPickedSource = true
      root.pickedSource = "podcast"
      root.openPlaylist = null
      root.listsTab = "playlists"
      root.listsOpen = true
    })
  }
  function xmlAttr(tag, name) {
    var m = new RegExp("\\s" + name + "\\s*=\\s*(\"([^\"]*)\"|'([^']*)')", "i").exec(tag)
    if (!m) return ""
    var v = m[2] !== undefined ? m[2] : m[3]
    return v.replace(/&quot;/g, '"').replace(/&apos;|&#39;/g, "'").replace(/&lt;/g, "<").replace(/&gt;/g, ">")
      .replace(/&#38;|&amp;/g, "&").trim()
  }
  // Every show in an OPML file: its feed and name, each feed once.
  function parseOpml(text) {
    var out = [], seen = {}, re = /<outline\b[^>]*>/gi, m
    while ((m = re.exec(text)) !== null && out.length < 1000) {
      var url = xmlAttr(m[0], "xmlUrl")
      if (!/^https?:\/\/\S+$/.test(url) || url.length > 1024 || seen[feedKey(url)]) continue
      seen[feedKey(url)] = true
      out.push({ url: url, name: (xmlAttr(m[0], "text") || xmlAttr(m[0], "title") || url).slice(0, 200) })
    }
    return out
  }
  // Read an OPML file and import it (from the chooser, or a script).
  function importFile(path) {
    path = String(path || "").trim()
    if (importState === "reading" || importState === "running" || !findSource("podcast")) return
    if (path.charAt(0) !== "/" || path.length > 4096) {
      importState = "error"
      importMessage = "Give the file's full path."
    } else {
      importState = "reading"
      importRead.command = ["head", "-c", "4000000", "--", path]
      importRead.running = true
    }
    if (!popupOpen) showImport()
  }
  function takeOpml(text) {
    if (String(text || "").trim() === "") {
      importState = "error"
      importMessage = "Couldn't read that file."
      return
    }
    var shows = parseOpml(String(text || ""))
    if (shows.length === 0) {
      importState = "error"
      importMessage = "No podcasts in that file. Is it an OPML export?"
      return
    }
    importQueue = shows
    importTotal = shows.length
    importDone = 0
    importAdded = 0
    importSkipped = 0
    importFailed = []
    importState = "running"
    importNext()
  }
  function importNext() {
    if (importState !== "running") return
    if (importQueue.length === 0) { finishImport(); return }
    var show = importQueue[0]
    importQueue = importQueue.slice(1)
    importNow = show.name
    if (isSubscribed(show.url)) {
      importSkipped++
      importDone++
      Qt.callLater(importNext)
      return
    }
    importFind.show = show
    importFind.command = ["cliamp", "remote", "call", "provider.search", "--params",
      JSON.stringify({ provider: "podcast", query: show.name, limit: 10 })]
    importFind.running = true
  }
  function importFail(show) {
    var failed = importFailed.slice()
    failed.push(show.name)
    importFailed = failed
    importDone++
    Qt.callLater(importNext)
  }
  // The search is back: subscribe to the show it found, if it found it.
  function takeImportFind(text) {
    var show = importFind.show
    if (importState !== "running" || !show) return
    var r = jobResult(text)
    var list = r && Array.isArray(r.items) ? r.items : []
    var want = feedKey(show.url), name = show.name.trim().toLowerCase(), feed = "", byName = ""
    for (var i = 0; i < list.length; i++) {
      var path = String(list[i] && list[i].path || "")
      if (!/^https?:\/\/\S+$/.test(path)) continue
      if (feedKey(path) === want) { feed = path; break }
      if (byName === "" && String(list[i].title || "").trim().toLowerCase() === name) byName = path
    }
    if (feed === "") feed = byName
    if (feed === "") { importFail(show); return }
    if (isSubscribed(feed)) {
      importSkipped++
      importDone++
      Qt.callLater(importNext)
      return
    }
    importStep.show = show
    importStep.feed = feed
    importStep.undo = false
    importStep.before = Object.keys(podcastSubs).length
    runImportStep("c:" + feed)
  }
  // Subscribe (a toggle), then read cliamp's list back: its last line.
  function runImportStep(id) {
    importStep.command = ["sh", "-c",
      'cliamp remote call provider.favorite --params "$1" >/dev/null 2>&1; '
      + 'cliamp remote call provider.playlists --params "$2" | tr -d "\\n"',
      "sh", JSON.stringify({ provider: "podcast", playlist: id }),
      JSON.stringify({ provider: "podcast", offset: 0, limit: 500 })]
    importStep.running = true
  }
  function takeImportStep(text) {
    var r = jobResult(text)
    if (r && Array.isArray(r.items)) takeSubsFrom(r.items)
    var show = importStep.show
    if (!importStep.undo) {
      var after = Object.keys(podcastSubs).length
      if (isSubscribed(importStep.feed)) importAdded++
      else if (r && after < importStep.before) {
        // It was there under another address: put it back.
        importStep.undo = true
        runImportStep("c:" + importStep.feed)
        return
      } else {
        var failed = importFailed.slice()
        failed.push(show.name)
        importFailed = failed
      }
    } else importSkipped++
    importDone++
    Qt.callLater(importNext)
  }
  function finishImport() {
    importState = "done"
    importNow = ""
    var cache = playlistCache
    delete cache["podcast"]
    playlistCache = cache
    if (listsOpen && listsTab === "playlists" && pickedSource === "podcast" && !openPlaylist) loadPlaylists(true)
    Quickshell.execDetached(["notify-send", "-a", "cliamp", "Podcasts imported", importSummary])
  }
  function cancelImport() {
    importQueue = []
    if (importState === "running") finishImport()
    else importState = "idle"
  }
  readonly property string importSummary: {
    var bits = [importAdded + (importAdded === 1 ? " new show" : " new shows")]
    if (importSkipped > 0) bits.push(importSkipped + " already there")
    if (importFailed.length > 0) bits.push(importFailed.length + " not found")
    return bits.join(" · ")
  }

  // The desktop's file chooser (Omarchy's, or zenity's on older systems).
  Process {
    id: importPick
    command: ["sh", "-c",
      'if command -v omarchy-file-select >/dev/null 2>&1; then omarchy-file-select --title "Import podcasts (OPML)" --extensions "opml xml"; '
      + 'elif command -v zenity >/dev/null 2>&1; then zenity --file-selection --title="Import podcasts (OPML)" --file-filter="OPML | *.opml *.xml"; '
      + 'else exit 2; fi']
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var path = String(text || "").split("\n")[0].trim()
        if (path !== "") root.importFile(path)
      }
    }
    onExited: function(code) {
      if (code === 2) {
        root.importState = "error"
        root.importMessage = "No file chooser found."
      } else if (root.importState === "picking") root.importState = "idle"   // nothing picked
      root.showImport()
    }
  }
  Process {
    id: importRead
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.takeOpml(text) }
    onExited: function(code) {
      if (code !== 0 && root.importState === "reading") {
        root.importState = "error"
        root.importMessage = "Couldn't read that file."
      }
    }
  }
  Process {
    id: importFind
    property var show: null
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.takeImportFind(text) }
  }
  Process {
    id: importStep
    property var show: null
    property string feed: ""
    property bool undo: false
    property int before: 0
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.takeImportStep(text) }
  }

  // Once cliamp has it, read the real state back, and the Shows list with it.
  Process {
    id: subToggle
    onExited: {
      var cache = root.playlistCache
      delete cache["podcast"]
      root.playlistCache = cache
      root.loadSubs()
      if (root.listsOpen && root.listsTab === "playlists" && root.pickedSource === "podcast" && !root.openPlaylist) root.loadPlaylists(true)
    }
  }

  Process {
    id: playlistsProc
    property bool skip: false
    property string forSource: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: if (!playlistsProc.skip) root.takePlaylists(text, playlistsProc.forSource) }
    stderr: StdioCollector { waitForEnd: true; onStreamFinished: if (!playlistsProc.skip && /sign-in required/i.test(text)) root.noteSignIn(playlistsProc.forSource) }
    onExited: function(code) { if (playlistsProc.skip) { playlistsProc.skip = false; return } if (code !== 0 && root.playlistsState === "loading") root.playlistsState = "error" }
  }
  Process {
    id: plTracksProc
    property bool skip: false
    property string forId: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: if (!plTracksProc.skip) root.takePlaylistTracks(text, plTracksProc.forId) }
    onExited: function(code) { if (plTracksProc.skip) { plTracksProc.skip = false; return } if (code !== 0 && root.playlistTracksState === "loading") root.playlistTracksState = "error" }
  }

  // Columns of sections (one, so descriptions get the full width); k is the
  // key caps, d what they do. "Anywhere" comes from Hyprland, the rest is fixed.
  readonly property var keyColumns: [
    (globalKeys.length > 0 ? [{ title: "Anywhere", keys: globalKeys }] : [])
      .concat([barMouseSection])
      .concat(dropdownKeySections)
  ]
  readonly property var barMouseSection: ({ title: "On the bar", keys: [
    { pair: [{ k: ["Click"], d: "Open / close" }, { k: ["Right click"], d: "Hide / show text" }] },
    { pair: [{ k: ["Scroll"], d: "Volume" }, { k: ["Mid click"], d: "Next" }] }
  ] })
  // Plain keys only reach the dropdown while it is open and focused. Every
  // key handleKey takes is here; keep the two in step.
  readonly property var dropdownKeySections: [
      { title: "Playback", note: "Only while the dropdown is open.", keys: [
        { pair: [{ k: ["Space"], d: "Play / pause" }, { k: ["↑", "↓"], d: "Volume" }] },
        { pair: [{ k: ["N", "P"], d: "Next / prev" }, { k: ["S"], d: "Shuffle" }] },
        { pair: [{ k: ["R"], d: "Repeat" }, { k: ["←", "→"], d: "Seek 5 s" }] },
        { k: ["Shift"], d: "with ← →: next / previous" }
      ] },
      { title: "Browse", keys: [
        { pair: [{ k: ["/"], d: "Search / focus" }, { k: ["O"], d: "Open cliamp" }] },
        { pair: [{ k: ["A"], d: "Artist" }, { k: ["B"], d: "Album" }] },
        { pair: [{ k: ["Q"], d: "Queue" }, { k: ["Y"], d: "Browse" }] },
        { pair: [{ k: ["F"], d: "Flip cover" }, { k: ["T"], d: "Bar lyrics" }] },
        { pair: [{ k: ["L"], d: "Lyrics / chapters · peek" }, { k: ["C"], d: "Colors" }] },
        { k: ["Ctrl", "P"], d: "Switch source · Ctrl E: manage" },
        { k: ["Tab"], d: "Next source · Shift: back" },
        { k: ["1–9"], d: "Source by number · typing: Alt" }
      ] },
      { title: "Lists, search & tracklist", keys: [
        { pair: [{ k: ["↑", "↓", "←", "→"], d: "Pick" }, { k: ["Enter"], d: "Open" }] },
        { k: ["Shift", "Enter"], d: "Add to queue: it plays next" },
        { pair: [{ k: ["Shift", "↑", "↓"], d: "Move" }, { k: ["Del"], d: "Remove" }] },
        { pair: [{ k: ["Ctrl", "S"], d: "Sub / ★" }, { k: ["Ctrl", "O"], d: "Import" }] },
        { pair: [{ k: ["Ctrl", "F"], d: "Search" }, { k: ["Bksp"], d: "Up" }] },
        { pair: [{ k: ["M"], d: "Played" }, { k: ["Shift", "M"], d: "+ older" }] }
      ] },
      { title: "Dropdown", keys: [
        { pair: [{ k: ["Esc"], d: "Back / close" }, { k: ["?"], d: "Keys · peek" }] }
      ] }
  ]

  // The desktop-wide binds for this widget, read from Hyprland so a rebind
  // shows up: any bind whose description starts with "guiamp".
  property var globalKeys: []
  // In each section the descriptions line up after its widest keys. Short
  // entries sit two to a row ({ pair: [a, b] }); the second of each pair
  // starts at keysPairX of the width, its description after the widest
  // second key in the section.
  readonly property real keysPairX: 0.55
  readonly property var bindLabels: ({ "guiamp": "Open · hold to peek", "guiamp search": "Search" })

  function parseBinds(raw) {
    var list
    try { list = root.cleanJson(JSON.parse(String(raw || ""))) } catch (e) { return }
    if (!Array.isArray(list)) return
    var mods = [[64, "Super"], [4, "Ctrl"], [8, "Alt"], [1, "Shift"]]
    var out = [], taken = []
    for (var i = 0; i < list.length; i++) {
      var b = list[i]
      var desc = String(b && b.description || "")
      // Something else on the keys the shortcuts would take (see offerKeys).
      if (b && !b.mouse && !b.release && String(b.key).toUpperCase() === "M" && (b.modmask === 72 || b.modmask === 76)
          && !/^guiamp\b/i.test(desc))
        taken.push({ keys: b.modmask === 72 ? "Super + Alt + M" : "Super + Ctrl + Alt + M", what: desc.slice(0, 60) })
      if (!/^guiamp\b/i.test(desc) || b.mouse || !b.key) continue
      var caps = []
      for (var m = 0; m < mods.length; m++) if (b.modmask & mods[m][0]) caps.push(mods[m][1])
      caps.push(String(b.key).length === 1 ? String(b.key).toUpperCase() : String(b.key))
      var label = bindLabels[desc.toLowerCase()]
      if (!label) {
        label = desc.replace(/^guiamp\s*/i, "")
        label = label.charAt(0).toUpperCase() + label.slice(1)
      }
      out.push({ k: caps, d: label })
    }
    globalKeys = out
    keysTaken = taken
    bindsKnown = true
  }

  Process {
    id: bindsProc
    command: ["hyprctl", "binds", "-j"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.parseBinds(text)
    }
  }
  property int lyricIndex: -1
  readonly property string lyricLine: lyricIndex >= 0 && lyricIndex < lyrics.length ? lyrics[lyricIndex].text : ""
  // The bar's line (see barText): the current one until the next, an
  // instrumental break (an empty line) or 12 s, whichever comes first.
  property int barLineIdx: -1
  property real barLineLeft: 0   // seconds it has left, set before barLineIdx
  property var lyricGaps: []     // where the lyrics' empty lines start
  function clearLyrics() {
    lyrics = []
    lyricGaps = []
    lyricIndex = -1
    barLineLeft = 0
    barLineIdx = -1
  }

  function estimatedPosition() {
    if (seeking) return position
    return position + (isPlaying && positionAt > 0 ? (Date.now() - positionAt) / 1000 : 0)
  }

  // On a live stream the position counts from tuning in, not from the
  // song's start. A song that begins while listening starts where its title
  // appeared; one already playing at tune-in has no known start, and its
  // lyrics show unsynced.
  property real liveSongStart: -1
  property string liveSongPath: ""

  // What a set of lyrics belongs to. The path too: two tracks in a row can
  // share a title, and a station keeps its path while its titles change.
  function lyricsKey() { return title + "\u0001" + currentPath }
  function wantLyrics() { if (popupOpen || (barLyrics && !vertical)) fetchLyrics() }

  function fetchLyrics() {
    var key = lyricsKey()
    if (!hasTrack || lyricsFor === key) return
    // Past Spotify, what is playing is only known once cliamp's status has
    // caught up with the new track, or on a station with its new title
    // (onNowTrackChanged tries again then).
    if (!mprisTrusted && !nowFresh) return
    if (isLive && String(nowTrack.title || "").trim() !== title.trim()) return
    lyricsFor = key
    clearLyrics()
    // No lyrics for podcast episodes, nor for a station's stream title unless
    // cliamp could split it into artist and title: anything else (station
    // IDs, ads, show names) would just match some random song.
    if (playingSource === "podcast" || /^spotify:episode:/.test(currentPath)) return
    if (isLive && (artist === "" || /https?:|www\.|\.(com|org|net|fm)\b|\(?\d{3}\)?[ .-]?\d{3}[ .-]?\d{4}/i.test(title + " " + artist))) return
    lyricsProc.requestedFor = key
    rerun(lyricsProc)
  }

  function parseLyrics(raw, forKey) {
    if (forKey !== lyricsKey()) return
    var d
    try { d = root.cleanJson(JSON.parse(String(raw || ""))) } catch (e) { return }
    var list = d ? d.lines : null
    if (!Array.isArray(list)) return
    var out = [], gaps = []
    for (var i = 0; i < list.length && out.length < 1000; i++) {
      var l = list[i]
      var start = Number(l && l.start)
      var text = String(l && l.text || "").trim().slice(0, 200)
      if (isFinite(start) && text !== "") out.push({ start: start, text: text })
      else if (isFinite(start) && gaps.length < 1000) gaps.push(start)
    }
    out.sort(function(a, b) { return a.start - b.start })
    lyricGaps = gaps.sort(function(a, b) { return a - b })
    lyrics = out
    updateLyric()
  }

  function updateLyric() {
    var t = estimatedPosition(), idx = -1
    if (isLive) {
      if (liveSongStart < 0) { lyricIndex = -1; barLineIdx = -1; return }
      t -= liveSongStart
    }
    for (var i = 0; i < lyrics.length; i++) {
      if (lyrics[i].start <= t) idx = i
      else break
    }
    lyricIndex = idx
    var end = -1
    if (idx >= 0) {
      var from = lyrics[idx].start
      end = Math.min(from + 12, idx + 1 < lyrics.length ? lyrics[idx + 1].start : Infinity)
      for (var g = 0; g < lyricGaps.length; g++)
        if (lyricGaps[g] > from) { end = Math.min(end, lyricGaps[g]); break }
    }
    var bar = idx >= 0 && t < end ? idx : -1
    if (bar >= 0) barLineLeft = end - t
    barLineIdx = bar
  }

  function clearChapters() {
    chapters = []
    chaptersSource = ""
    chapterIndex = -1
    chapterCursor = -1
  }
  function chaptersKey() { return podcastFeed + "\u0001" + (podcastGuid || currentPath) }
  function wantChapters() { if (popupOpen) fetchChapters() }

  function fetchChapters() {
    if (!hasTrack || playingSource !== "podcast" || !nowFresh) return
    var key = chaptersKey()
    if (key === "\u0001" || chaptersFor === key) return
    chaptersFor = key
    clearChapters()
    chaptersProc.requestedFor = key
    chaptersProc.command = [chaptersScript, podcastFeed, podcastGuid, currentPath, String(Math.round(duration || 0)), title]
    rerun(chaptersProc)
  }

  function parseChapters(raw, forKey) {
    if (forKey !== chaptersKey()) return
    var d
    try { d = root.cleanJson(JSON.parse(String(raw || ""))) } catch (e) { return }
    var list = d && Array.isArray(d.chapters) ? d.chapters : []
    var out = []
    for (var i = 0; i < list.length && out.length < 500; i++) {
      var c = list[i]
      if (!c || typeof c !== "object") continue
      var start = Number(c.start)
      var end = Number(c.end)
      var ctitle = String(c.title || "").trim().slice(0, 200)
      if (!isFinite(start) || start < 0 || ctitle === "") continue
      out.push({
        start: start,
        end: isFinite(end) && end > start ? end : start,
        title: ctitle,
        img: typeof c.img === "string" && /^https?:\/\//.test(c.img) ? c.img : "",
        url: typeof c.url === "string" && /^https?:\/\//.test(c.url) ? c.url : ""
      })
    }
    chaptersSource = typeof d.source === "string" ? d.source : ""
    chapters = out
    updateChapter()
  }

  function chapterAt(secs) {
    var idx = -1
    for (var i = 0; i < chapters.length; i++) {
      if (chapters[i].start <= secs + 0.25) idx = i
      else break
    }
    return idx
  }

  function updateChapter() {
    if (chapters.length === 0) { chapterIndex = -1; return }
    chapterIndex = chapterAt(estimatedPosition())
  }

  function prevChapter() {
    if (!hasChapters) { if (player) player.previous(); return }
    var t = estimatedPosition()
    var i = chapterIndex >= 0 ? chapterIndex : chapterAt(t)
    if (i < 0) { seekTo(chapters[0].start, 220); return }
    // More than 3 s into the chapter: restart it; otherwise go to the previous one.
    if (t - chapters[i].start > 3) seekTo(chapters[i].start, 220)
    else if (i > 0) seekTo(chapters[i - 1].start, 220)
    else seekTo(chapters[0].start, 220)
  }

  function nextChapter() {
    if (!hasChapters) { if (player) player.next(); return }
    var i = chapterIndex >= 0 ? chapterIndex : chapterAt(estimatedPosition())
    if (i + 1 < chapters.length) seekTo(chapters[i + 1].start, 220)
    else if (player && player.canGoNext) player.next()
  }

  onPopupOpenChanged: {
    popupOpenedAt = popupOpen ? Date.now() : 0
    if (popupOpen) {
      ensureCliamp()
      sourcesRetries = 0
      statusRetries = 0
      pendingSourceNumber = 0
      // Not asked about the desktop shortcuts yet: see whether they're there.
      if (keysAnswer === "" && !bindsProc.running) bindsProc.running = true
      loadSources()
      loadSubs()
      loadFavs()
      // The pickers start on what's playing.
      if (playingSource !== "" && findSource(playingSource) && !isHidden(playingSource)) pickedSource = playingSource
      else if (isHidden(pickedSource)) pickedSource = firstShown()
      wantLyrics()
      wantChapters()
      loadBack()   // album tracklist: the footer's "Track n of m", and a ready back cover
      // Silently pre-warm stale caches so Browse and Latest episodes are hot
      // before the user even switches to them.
      if (sourcesLoaded || sources.length > 1) loadPlaylists()
      if (hasPodcastSubs) ensureLatest()
      if (!openingToSearch) {
        openCheckDue = true
        browseIfIdle()
      }
    }
    else {
      pendingSourceNumber = 0
      if (!player) sourcesRetry.stop()
      openCheckDue = false
      flipped = false
      lyricsOpen = false
      chaptersOpen = false
      keysOpen = false
      listsOpen = false
      closeSearch()
      if (!coverFlip.running) shownCover = coverSource
    }
  }
  onTitleChanged: {
    refreshSoon.restart()
    // A new song on the same station, well past tuning in (the first title
    // arrives within seconds of it): the song starts about now.
    var at = estimatedPosition()
    liveSongStart = isLive && currentPath === liveSongPath && at > 20 ? at : -1
    liveSongPath = currentPath
    // The last song's lyrics go at once, even while the new one's wait.
    lyricsFor = ""
    clearLyrics()
    Qt.callLater(wantLyrics)
    if (popupOpen && listsOpen && listsTab === "queue") refreshQueue()
  }
  // The title and the path change one after the other, in either order, and
  // cliamp's status follows: try on each, once they have all settled (a
  // no-op once fetched).
  onNowTrackChanged: {
    Qt.callLater(wantLyrics)
    Qt.callLater(wantChapters)
    // A pick with no cover of its own: don't hold the last one for it.
    if (pendingCoverFlip && nowFresh && artUrl === "") {
      pendingCoverFlip = false
      if (!coverFlip.running) shownCover = coverSource
    }
  }
  // Position is read from cliamp (it isn't streamed), so read it again on
  // play and pause; on play it carries on from where it stopped.
  onIsPlayingChanged: {
    if (isPlaying) clearError()
    // An episode just ended and the stop is being held: don't roll on.
    if (isPlaying && Date.now() < podStopUntil && player) {
      podStopUntil = 0
      player.pause()
      return
    }
    if (isPlaying) positionAt = Date.now()
    else idleHold.restart()
    refreshStatus()
  }
  // A new track: read it from cliamp (see nowFresh), dropdown open or not,
  // so the bar's colors and tooltip follow it too.
  onCurrentPathChanged: {
    clearSeek()
    staleTries = 0
    refreshStatus()
    sweepSoon.restart()
    queueRefreshSoon.restart()
    if (podEndingPath !== "" && podEndingPath !== currentPath) {
      podEndingPath = ""
      podStop.stop()
      holdPodStop()
    }
    // Another track or station: nothing of the last one's timing or lyrics holds.
    liveSongStart = -1
    liveSongPath = currentPath
    lyricsFor = ""
    clearLyrics()
    chaptersFor = ""
    clearChapters()
    chaptersOpen = false
    Qt.callLater(wantLyrics)
    Qt.callLater(wantChapters)
  }

  Process {
    id: lyricsProc
    property bool skip: false
    property string requestedFor: ""
    command: ["cliamp", "remote", "call", "lyrics.get"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: if (!lyricsProc.skip) root.parseLyrics(text, lyricsProc.requestedFor)
    }
    onExited: skip = false
  }

  Process {
    id: chaptersProc
    property bool skip: false
    property string requestedFor: ""
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: if (!chaptersProc.skip) root.parseChapters(text, chaptersProc.requestedFor)
    }
    onExited: skip = false
  }

  Timer {
    interval: 200
    repeat: true
    running: (root.lyrics.length > 0 && (root.popupOpen || (root.barLyrics && root.isPlaying && !root.vertical)))
      || (root.chapters.length > 0 && root.popupOpen)
    onTriggered: {
      if (root.lyrics.length > 0) root.updateLyric()
      if (root.chapters.length > 0) root.updateChapter()
    }
  }
  // Bar lyrics follow the song with the dropdown closed too: read the
  // position again now and then, in case it moved in cliamp itself.
  Timer {
    interval: 4000
    repeat: true
    running: root.barLyricsLive && !root.popupOpen
    onTriggered: root.refreshStatus()
  }

  // ---- back cover (album tracklist) --------------------------------------
  //
  // Spotify has no back-cover art, so the back is drawn here: the album's
  // tracklist, found by searching Spotify for the album through cliamp and
  // matching it by its cover. Clicking a track plays it from the queue when
  // it is already there, otherwise cliamp plays it and appends it. A podcast
  // episode's back lists its show's latest episodes. Other sources (radio,
  // channels) have no album to show, so their cover doesn't flip.

  property bool flipped: false
  property var backTracks: []
  property string backState: "idle"   // idle, loading, ready, error, none
  property string backKey: ""
  property string backProvider: "spotify"
  readonly property bool canFlip: playingSource === "spotify" || playingSource === "podcast"
    || (playingSource === "" && album !== "" && hasSpotify)
  readonly property string albumKey: album + "\u0001" + artist
  readonly property string currentPath: {
    var md = trackPlayer ? trackPlayer.metadata : null
    return md && md["xesam:url"] ? String(md["xesam:url"]) : ""
  }

  function toggleFlip() {
    if (!flipped && !canFlip) return
    flipped = !flipped
    backCursor = -1
    if (flipped) loadBack()
  }

  // ---- keyboard ------------------------------------------------------------
  //
  // Player:      Space play/pause, Left/Right seek 5 s, Shift+Left/Right or
  //              N/P next/previous, Up/Down volume, S shuffle, R repeat,
  //              F flip, / or Ctrl+F search, A artist, B album, L lyrics, O open
  //              cliamp, Esc back/close.
  // Sources:     Tab / Shift+Tab next / previous, in search and the playlists sheet.
  //              1-9 the source in that place on the wheel, and its library;
  //              in search digits are typed, so there it is Alt+1-9.
  // Back cover:  Up/Down pick a track, Enter play it, F or Esc flip back.
  // Search:      Down from the box into the results, Up/Down move, Enter
  //              play/open, typing returns to the box, Esc steps back.

  property int backCursor: -1     // keyboard cursor on the back cover
  property int searchCursor: -1   // keyboard cursor in search results

  // Play back-cover track i (the click path too).
  function playBackRow(i) {
    if (i < 0 || i >= backTracks.length) return
    if (i !== trackList.currentIndex) {
      trackList.currentIndex = i
      playFromAlbum(backAlbumId, backTracks[i], i, backProvider, backTracks)
    }
    flipped = false
  }

  // The rows the search cursor moves over, and whether each is selectable.
  function kbRows() {
    if (browseAlbum) return browseShown.map(function(t) { return { kind: "track", item: t } })
    if (showRecents) return recentRows
    return browseArtist ? artistRows : searchRows
  }
  function selectable(r) { return r && (r.kind === "song" || r.kind === "album" || r.kind === "artist" || r.kind === "track" || r.kind === "recent") }
  function stepSearchCursor(dir) {
    var rows = kbRows(), i = searchCursor
    for (;;) {
      i += dir
      if (i < 0 || i >= rows.length) return dir < 0 ? -1 : searchCursor
      if (selectable(rows[i])) return i
    }
  }
  function activateSearchRow(i) {
    var rows = kbRows(), r = rows[i]
    if (!selectable(r)) return
    if (r.kind === "recent") {
      useRecent(r.item)
    } else if (r.kind === "track") {
      playFromAlbum(browseAlbum.id, r.item, i, browseAlbum.provider, browseTracks)
      finishSearch()
    } else if (r.kind === "song") {
      playNow(r.item)
      finishSearch()
    } else if (r.kind === "album") {
      openBrowse(r.item)
      searchCursor = -1
    } else if (r.kind === "artist") {
      openArtist(r.item)
      searchCursor = -1
    }
  }
  // Shift+Enter: the picked song goes to the queue, and search stays open.
  function queueSearchRow(i) {
    var r = kbRows()[i]
    if (r && (r.kind === "song" || r.kind === "track")) addToQueue(r.item)
  }
  onSearchRowsChanged: if (!browseArtist && !browseAlbum) searchCursor = -1
  // Keep the keyboard cursor in view.
  onSearchCursorChanged: if (searchCursor >= 0 && !showRecents) {
    if (browseAlbum) browseList.positionViewAtIndex(searchCursor, ListView.Contain)
    else resultsList.positionViewAtIndex(searchCursor, ListView.Contain)
  }
  onBackCursorChanged: if (backCursor >= 0) trackList.positionViewAtIndex(backCursor, ListView.Contain)
  onChapterCursorChanged: if (chapterCursor >= 0) chaptersList.positionViewAtIndex(chapterCursor, ListView.Contain)

  // Coalesced seek controller: updates the UI immediately on every arrow tap,
  // chapter jump, or scrub, debounces bursts into a single player.seek IPC
  // call, and holds position against stale 1 s status polls until cliamp lands.
  property real seekTarget: -1
  property bool seekQueued: false
  property real seekHoldUntil: 0
  property string seekPath: ""
  property bool seekSlow: false
  readonly property bool seeking: seekTarget >= 0 && (seekDebounce.running || seekProc.running)

  function clampSeek(secs) {
    var s = Number(secs)
    if (!isFinite(s) || s < 0) s = 0
    if (duration > 1 && s > duration - 1) s = duration - 1
    else if (duration > 0 && s > duration) s = duration
    return Math.round(s * 100) / 100
  }

  function clearSeek() {
    seekDebounce.stop()
    seekSlowTimer.stop()
    seekTarget = -1
    seekQueued = false
    seekHoldUntil = 0
    seekPath = ""
    seekSlow = false
  }

  function dispatchSeek() {
    if (seekTarget < 0 || !seekQueued) return
    if (seekProc.running) return
    seekQueued = false
    var target = seekTarget
    seekProc.forPath = seekPath
    seekProc.forTarget = target
    seekProc.command = ["cliamp", "remote", "call", "player.seek", "--params", JSON.stringify({ position: target })]
    seekProc.running = true
    seekSlowTimer.restart()
  }

  function takeSeekResult(raw, forPath) {
    if (forPath !== "" && currentPath !== "" && forPath !== currentPath) return
    if (seekQueued || seekDebounce.running) return
    try {
      var r = cleanJson(JSON.parse(String(raw || "")))
      var st = r && r.state && typeof r.state === "object" ? r.state : r
      if (st && st.player && typeof st.player === "object" && isFinite(Number(st.player.position))) {
        position = Number(st.player.position)
        positionAt = Date.now()
        if (isFinite(Number(st.player.duration)) && Number(st.player.duration) > 0) duration = Number(st.player.duration)
        updateLyric()
        updateChapter()
      }
    } catch (e) {}
  }

  Timer {
    id: seekDebounce
    interval: 280
    onTriggered: root.dispatchSeek()
  }
  Timer {
    id: seekSlowTimer
    interval: 250
    onTriggered: if (seekProc.running) root.seekSlow = true
  }
  Process {
    id: seekProc
    property string forPath: ""
    property real forTarget: -1
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.takeSeekResult(text, seekProc.forPath) }
    onExited: function(code) {
      seekSlowTimer.stop()
      root.seekSlow = false
      var stale = forPath !== "" && root.currentPath !== "" && forPath !== root.currentPath
      if (stale) {
        if (!root.seekQueued && !seekDebounce.running) root.clearSeek()
        return
      }
      if (root.seekQueued) {
        if (!seekDebounce.running) root.dispatchSeek()
        return
      }
      if (seekDebounce.running) return
      root.seekTarget = -1
      if (code === 0) {
        root.seekHoldUntil = Date.now() + 400
      } else {
        root.seekHoldUntil = 0
        root.refreshStatus()
      }
    }
  }

  // Jump to an absolute point in the song (a clicked lyric line, chapter, or scrub).
  function seekTo(secs, debounceMs) {
    if (!canSeekTrack) return
    var target = clampSeek(secs)
    seekTarget = target
    seekPath = currentPath
    seekQueued = true
    position = target
    positionAt = Date.now()
    updateLyric()
    updateChapter()
    var delay = Number(debounceMs) || 0
    if (delay > 0) {
      seekDebounce.interval = delay
      seekDebounce.restart()
    } else {
      seekDebounce.stop()
      dispatchSeek()
    }
  }

  function seekBy(secs) {
    if (!canSeekTrack) return
    if (duration > 0) {
      var base = seekTarget >= 0 ? seekTarget : estimatedPosition()
      seekTo(base + secs, 280)
      return
    }
    Quickshell.execDetached(["cliamp", "seek", "--", String(secs)])
    refreshSoon.restart()
  }
  function toggleShuffle() {
    shuffle = !shuffle
    cliamp(["shuffle"])
  }

  // When a key opened a sheet (0 when none is held) and which sheet, for
  // telling a peek from a tap: ? opens the keys sheet, L the lyrics.
  property real sheetPeekAt: 0
  property string sheetPeekSheet: ""
  readonly property int keysPeekMs: 350

  // Open a sheet from its key; pressed again while open, it closes.
  function pressSheetKey(sheet) {
    var open = sheet === "keys" ? keysOpen : sheet === "chapters" ? chaptersOpen : lyricsOpen
    if (sheet === "lyrics" && !open && lyrics.length === 0) return
    if (sheet === "chapters" && !open && chapters.length === 0) return
    if (sheet === "keys") keysOpen = !open
    else if (sheet === "chapters") chaptersOpen = !open
    else lyricsOpen = !open
    sheetPeekAt = open ? 0 : Date.now()
    sheetPeekSheet = open ? "" : sheet
  }

  // Whether a key event is the key that opened the peeked sheet. Shift may
  // come up first, so ? can come back as /.
  function isPeekKey(e) {
    if (sheetPeekSheet === "keys")
      return e.key === Qt.Key_Question || e.key === Qt.Key_Slash || e.text === "?" || e.text === "/"
    return (sheetPeekSheet === "lyrics" || sheetPeekSheet === "chapters") && e.key === Qt.Key_L
  }

  // A held key auto-repeats (here from 250 ms, sooner than keysPeekMs) as
  // release + press pairs, and those releases are not always marked as
  // repeats. So a release only counts once no press of the same key follows
  // it within peekReleaseCheck's interval.
  property real peekReleasedAt: 0
  function handleKeyRelease(e) {
    if (e.isAutoRepeat || sheetPeekAt === 0 || !isPeekKey(e)) return
    peekReleasedAt = Date.now()
    peekReleaseCheck.restart()
    e.accepted = true
  }
  Timer {
    id: peekReleaseCheck
    interval: 40
    onTriggered: {
      if (root.sheetPeekAt === 0) return
      if (root.peekReleasedAt - root.sheetPeekAt >= root.keysPeekMs) {
        if (root.sheetPeekSheet === "keys") root.keysOpen = false
        else if (root.sheetPeekSheet === "chapters") root.chaptersOpen = false
        else root.lyricsOpen = false
      }
      root.sheetPeekAt = 0
    }
  }

  function handleKey(e) {
    var k = e.key
    var shift = (e.modifiers & Qt.ShiftModifier) !== 0
    var ctrl = (e.modifiers & Qt.ControlModifier) !== 0
    var alt = (e.modifiers & Qt.AltModifier) !== 0
    e.accepted = true

    // The peek key pressed again just after its release: that was key repeat,
    // and the key is still held.
    if (peekReleaseCheck.running && isPeekKey(e)) { peekReleaseCheck.stop(); return }

    // Source switcher popover & inline source manager.
    if (sourcePopoverOpen) {
      if (sourcesEditing) {
        var count = sources.length
        var arrow = k === Qt.Key_Down || k === Qt.Key_Right ? 1 : k === Qt.Key_Up || k === Qt.Key_Left ? -1 : 0
        if (k === Qt.Key_Escape || (ctrl && k === Qt.Key_E)) { if (!e.isAutoRepeat) doneEditingSources() }
        else if (count === 0) return
        else if (shift && arrow !== 0) { if (sourceEditCursor >= 0) moveSource(sourceEditCursor, sourceEditCursor + arrow) }
        else if (k === Qt.Key_Down || k === Qt.Key_Right || (k === Qt.Key_Tab && !shift)) sourceEditCursor = (sourceEditCursor + 1) % count
        else if (k === Qt.Key_Up || k === Qt.Key_Left || k === Qt.Key_Backtab || k === Qt.Key_Tab)
          sourceEditCursor = (Math.max(sourceEditCursor, 0) - 1 + count) % count
        else if ((k === Qt.Key_Space || k === Qt.Key_Return || k === Qt.Key_Enter) && sourceEditCursor >= 0 && sourceEditCursor < count) {
          if (!e.isAutoRepeat) toggleHidden(sources[sourceEditCursor].key)
        }
        return
      }
      var scount = shownSources.length
      if (k === Qt.Key_Escape || (ctrl && k === Qt.Key_P)) { if (!e.isAutoRepeat) closeSourcePopover() }
      else if (ctrl && k === Qt.Key_E) { if (!e.isAutoRepeat) openSourcePopover(true) }
      else if (k >= Qt.Key_1 && k <= Qt.Key_9 && !ctrl && !shift) { if (!e.isAutoRepeat) pickSourceNumber(k - Qt.Key_0) }
      else if (scount === 0) return
      else if (k === Qt.Key_Down || (k === Qt.Key_Tab && !shift)) sourcePopoverCursor = (sourcePopoverCursor + 1) % scount
      else if (k === Qt.Key_Up || k === Qt.Key_Backtab || k === Qt.Key_Tab)
        sourcePopoverCursor = (Math.max(sourcePopoverCursor, 0) - 1 + scount) % scount
      else if ((k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) && sourcePopoverCursor >= 0 && sourcePopoverCursor < scount) {
        if (!e.isAutoRepeat) {
          pendingSourceNumber = 0
          userPickedSource = true
          pickedSource = shownSources[sourcePopoverCursor].key
          closeSourcePopover()
        }
      }
      return
    }
    if (ctrl && k === Qt.Key_P) { if (!e.isAutoRepeat) openSourcePopover(false); return }
    if (ctrl && k === Qt.Key_E && listsOpen && listsTab === "playlists") { if (!e.isAutoRepeat) openSourcePopover(true); return }

    if (k === Qt.Key_Escape) {
      if (keysOpen) keysOpen = false
      else if (lyricsOpen) lyricsOpen = false
      else if (chaptersOpen) chaptersOpen = false
      else if (flipped) flipped = false
      else {
        goBack()
        if (searchMode && !browseAlbum && !browseArtist && searchCursor < 0) searchField.forceActiveFocus()
      }
      return
    }

    // Ctrl+S: subscribe to the podcast that's open or picked, or star the
    // picked station in the Stations tab, or the one playing.
    if (ctrl && k === Qt.Key_S) {
      var row = listsOpen && listsTab === "playlists" && !openPlaylist && !searchMode && listCursor >= 0 ? visiblePlaylists[listCursor] : null
      if (openShowFeed !== "") { if (!e.isAutoRepeat) toggleSubscribe(openShowFeed); return }
      var sr = searchMode && !browseAlbum && !browseArtist && searchCursor >= 0 ? searchRows[searchCursor] : null
      if (sr && sr.kind === "song" && sr.item && sr.item.live) { if (!e.isAutoRepeat) toggleSearchStation(sr.item); return }
      if (row && row.provider === "radio" && row.fav !== undefined) { if (!e.isAutoRepeat) toggleStation(row); return }
      if (!listsOpen && canFavPlaying) { if (!e.isAutoRepeat) toggleStation(); return }
      return   // nothing to save here: not shuffle
    }

    // ? taps the sheet open and shut. Held past keysPeekMs, it is a peek:
    // the sheet closes again when ? is let go (see handleKeyRelease). Key
    // repeat while held is ignored.
    if (!searchMode && (k === Qt.Key_Question || e.text === "?")) {
      if (e.isAutoRepeat) return
      pressSheetKey("keys")
      return
    }

    // 1-9: jump directly to source N (Alt+1-9 when typing in the omnibar).
    if (k >= Qt.Key_1 && k <= Qt.Key_9 && !ctrl && !shift && (alt || !searchMode)) {
      if (!e.isAutoRepeat) pickSourceNumber(k - Qt.Key_0)
      return
    }

    // Unified browse/search results navigation when searchMode is active.
    if (searchMode) {
      if (k === Qt.Key_Tab || k === Qt.Key_Backtab) {
        if (!e.isAutoRepeat) cycleSource(shownSources, pickedSource, k === Qt.Key_Backtab || shift ? -1 : 1)
        return
      }
      if ((k === Qt.Key_F && ctrl) || (k === Qt.Key_Slash && !ctrl)) {
        searchCursor = -1
        var targetField = browseIsPodcast ? browseEpSearchField : searchField
        targetField.forceActiveFocus()
        targetField.selectAll()
        return
      }
      if (k === Qt.Key_Down) searchCursor = stepSearchCursor(1)
      else if (k === Qt.Key_Up) {
        searchCursor = stepSearchCursor(-1)
        if (searchCursor < 0) (browseIsPodcast ? browseEpSearchField : searchField).forceActiveFocus()
      }
      else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
        if (e.isAutoRepeat) return
        if (shift) queueSearchRow(searchCursor)
        else activateSearchRow(searchCursor)
      }
      else if (k === Qt.Key_Backspace || (e.text && e.text.length === 1 && e.text >= " " && !ctrl)) {
        // Typing goes straight back to the active search bar.
        searchCursor = -1
        var f = browseIsPodcast ? browseEpSearchField : searchField
        f.forceActiveFocus()
        if (k === Qt.Key_Backspace) f.remove(f.cursorPosition - 1, f.cursorPosition)
        else f.insert(f.cursorPosition, e.text)
      }
      else e.accepted = false
      return
    }

    // In the queue & browse library sheet the arrows pick rows instead of
    // changing the volume; keys not handled here still work as usual.
    if (listsOpen) {
      var rows = activeListLength()
      var inQueue = listsTab === "queue"
      // Tab goes from the queue to browse, then through the sources.
      if (k === Qt.Key_Tab || k === Qt.Key_Backtab) {
        if (e.isAutoRepeat) return
        if (inQueue) listsTab = "playlists"
        else cycleSource(shownSources, pickedSource, k === Qt.Key_Backtab || shift ? -1 : 1)
        return
      }
      if (k === Qt.Key_Up || k === Qt.Key_Down) {
        var step = k === Qt.Key_Down ? 1 : -1
        if (shift && inQueue) { if (listCursor >= 0) moveQueueRow(listCursor, step); return }
        if (step < 0 && !inQueue && listCursor <= 0) {
          if (!openPlaylist) {
            listCursor = -1
            searchField.forceActiveFocus()
            return
          }
          if (showOpen) {
            listCursor = -1
            epSearchField.forceActiveFocus()
            return
          }
        }
        if (rows === 0) return
        var head = !inQueue && !openPlaylist && !podLatestView && filterQuery === "" ? podHead : 0
        if (listCursor < 0) listCursor = inQueue ? Math.max(0, Math.min(rows - 1, currentQueueRow())) : 0
        else if (head > 0 && (listCursor < head || (listCursor === head && step < 0))) listCursor = stepPodHead(listCursor, step, rows)
        else listCursor = Math.max(0, Math.min(rows - 1, listCursor + step))
        return
      }
      // Along a row of the podcast grid.
      if ((k === Qt.Key_Left || k === Qt.Key_Right) && !shift && !inQueue && !openPlaylist && !podLatestView && filterQuery === ""
          && listCursor >= podGridStart && listCursor < podHead) {
        listCursor = Math.max(podGridStart, Math.min(podHead - 1, listCursor + (k === Qt.Key_Right ? 1 : -1)))
        return
      }
      if (k === Qt.Key_Return || k === Qt.Key_Enter) {
        if (e.isAutoRepeat) return
        // Shift+Enter on a playlist's track or latest episode: to the queue instead.
        if (!shift) activateListRow(listCursor)
        else if (!inQueue && openPlaylist && listCursor >= 0 && listCursor < plShown.length) addToQueue(plShown[listCursor])
        else if (podLatestView && listCursor >= 1 && listCursor - 1 < latestShown.length) addToQueue(latestShown[listCursor - 1])
        return
      }
      if (inQueue && k === Qt.Key_Delete) { if (listCursor >= 0 && !e.isAutoRepeat) removeQueueRow(listCursor); return }
      if (k === Qt.Key_Backspace && !inQueue) {
        if (openPlaylist) { openPlaylist = null; return }
        if (podShowsOpen) { podShowsOpen = false; return }
      }
      // M: the picked episode played or not; Shift+M: it and all older ones played.
      if (k === Qt.Key_M && !ctrl && !inQueue && (showOpen || podLatestView)) {
        var ep = showOpen && listCursor >= 0 && listCursor < plShown.length ? plShown[listCursor]
          : podLatestView && listCursor >= 1 && listCursor - 1 < latestShown.length ? latestShown[listCursor - 1] : null
        if (!e.isAutoRepeat && ep) {
          if (shift || e.text === "M") markOlderPlayed(ep)
          else toggleEpisode(ep)
        }
        return
      }
      // Ctrl+O in the Shows tab: import an OPML export.
      if (ctrl && k === Qt.Key_O && !inQueue && pickedSource === "podcast") { if (!e.isAutoRepeat) startImport(); return }
      // / or Ctrl+F in browse focuses the omnibar (or episode search inside a show).
      if (!inQueue && ((k === Qt.Key_Slash && !ctrl) || (k === Qt.Key_F && ctrl))) {
        if (!openPlaylist) {
          listCursor = -1
          searchField.forceActiveFocus()
          searchField.selectAll()
          return
        }
        if (showOpen) {
          listCursor = -1
          epSearchField.forceActiveFocus()
          epSearchField.selectAll()
          return
        }
      }
    }

    if (chaptersOpen && chapters.length > 0) {
      if (k === Qt.Key_Up || k === Qt.Key_Down) {
        var cstart = chapterCursor >= 0 ? chapterCursor : Math.max(0, chapterIndex)
        chapterCursor = chapterCursor < 0 ? cstart
          : Math.max(0, Math.min(chapters.length - 1, cstart + (k === Qt.Key_Down ? 1 : -1)))
        return
      }
      if (k === Qt.Key_Return || k === Qt.Key_Enter) {
        if (e.isAutoRepeat) return
        var pick = chapterCursor >= 0 ? chapterCursor : chapterIndex
        if (pick >= 0 && pick < chapters.length) {
          seekTo(chapters[pick].start)
          chaptersOpen = false
        }
        return
      }
    }

    if (flipped && backState === "ready") {
      if (k === Qt.Key_Up || k === Qt.Key_Down) {
        var start = backCursor >= 0 ? backCursor : Math.max(0, trackList.currentIndex)
        backCursor = backCursor < 0 ? start
          : Math.max(0, Math.min(backTracks.length - 1, start + (k === Qt.Key_Down ? 1 : -1)))
        return
      }
      if (k === Qt.Key_Return || k === Qt.Key_Enter) {
        if (e.isAutoRepeat) return
        if (!shift) playBackRow(backCursor >= 0 ? backCursor : trackList.currentIndex)
        else if (backCursor >= 0 && backCursor < backTracks.length) addToQueue(backTracks[backCursor])
        return
      }
    }

    // Tab on the player: the next source's playlists, stations or shows
    // (Shift+Tab the previous one); Tab goes on through them from there.
    if (k === Qt.Key_Tab || k === Qt.Key_Backtab) {
      if (e.isAutoRepeat) return
      cycleSource(shownSources, pickedSource, k === Qt.Key_Backtab || shift ? -1 : 1)
      listsTab = "playlists"
      listsOpen = true
      return
    }

    // Toggles and one-shot actions act once per press: a held key's repeats
    // would flip them back and forth (or open cliamp again and again). Seek,
    // volume and next/previous still repeat.
    // Ctrl+F is search; no other Ctrl combination means its plain key.
    if (ctrl && k !== Qt.Key_F) { e.accepted = false; return }

    var once = [Qt.Key_Space, Qt.Key_S, Qt.Key_R, Qt.Key_F, Qt.Key_L,
                Qt.Key_O, Qt.Key_A, Qt.Key_B, Qt.Key_Slash, Qt.Key_Q, Qt.Key_Y, Qt.Key_C, Qt.Key_T]
    if (e.isAutoRepeat && once.indexOf(k) !== -1) return

    if (k === Qt.Key_Space) { if (player && player.canTogglePlaying) player.togglePlaying() }
    else if (k === Qt.Key_Left) { if (shift) { if (hasChapters) prevChapter(); else if (player) player.previous() } else seekBy(-5) }
    else if (k === Qt.Key_Right) { if (shift) { if (hasChapters) nextChapter(); else if (player) player.next() } else seekBy(5) }
    else if (k === Qt.Key_N) { if (hasChapters) nextChapter(); else if (player) player.next() }
    else if (k === Qt.Key_P) { if (hasChapters) prevChapter(); else if (player) player.previous() }
    else if (k === Qt.Key_Up) setVolumePct(Math.round(volumePct) + 5)
    else if (k === Qt.Key_Down) setVolumePct(Math.round(volumePct) - 5)
    else if (k === Qt.Key_S) toggleShuffle()
    else if (k === Qt.Key_R) cliamp(["repeat"])
    else if (k === Qt.Key_F && ctrl) openSearch()
    else if (k === Qt.Key_F) toggleFlip()
    else if (k === Qt.Key_Slash) openSearch()
    else if (k === Qt.Key_A) { if (artistBrowsable) searchArtist(primaryArtist(artist)) }
    else if (k === Qt.Key_B) searchAlbum()
    else if (k === Qt.Key_L) pressSheetKey(hasChapters ? "chapters" : "lyrics")
    else if (k === Qt.Key_Q) openLists("queue")
    else if (k === Qt.Key_Y) openLists("playlists")
    else if (k === Qt.Key_O) openCliamp()
    else if (k === Qt.Key_C) toggleColorMode()
    else if (k === Qt.Key_T) toggleBarLyrics()
    else e.accepted = false
  }

  function loadBack() {
    if (backKey === albumKey && backState !== "error" && backState !== "none") return
    backKey = albumKey
    backTracks = []
    if (!canFlip) { backState = "none"; flipped = false; return }
    // A podcast episode names its feed: the show's episodes, straight away.
    if (playingSource === "podcast") { backState = "loading"; fetchAlbum(podcastFeed, "podcast"); return }
    if (!album) { backState = "error"; return }
    backState = "loading"
    albumSearch.forKey = albumKey
    albumSearch.command = ["cliamp", "remote", "call", "provider.search", "--params",
      JSON.stringify({ provider: "spotify", query: (album + " " + artist).slice(0, 200), limit: 10 })]
    rerun(albumSearch)
  }
  // What's playing changed source (a station after an album, say): the old
  // back no longer applies.
  onPlayingSourceChanged: if (popupOpen) { backKey = ""; loadBack() }

  // Start a lookup again with new arguments. If it was still running, the run
  // cut short reports before the new one starts (no output, exit 15) and
  // would pass for the new request: `skip` has its handlers ignore that.
  function rerun(proc) {
    proc.skip = proc.running
    proc.running = false
    proc.running = true
  }

  // A call's result. cliamp prints it as it is, and nothing (its error goes
  // to stderr) when the call fails. bin/cliamp-call prints a long list a
  // page a line: the pages are put back together into one list.
  function jobResult(raw) {
    var text = String(raw || "").trim()
    if (text === "") return null
    var pages = []
    try { pages.push(JSON.parse(text)) } catch (e) {
      var lines = text.split("\n")
      for (var i = 0; i < lines.length; i++) {
        if (lines[i].trim() === "") continue
        try { pages.push(JSON.parse(lines[i])) } catch (e2) { break }
      }
    }
    var r = pages.length > 0 ? pages[0] : null
    if (!r || typeof r !== "object" || Array.isArray(r)) return null
    for (var p = 1; p < pages.length; p++) {
      if (!Array.isArray(r.items) || !pages[p] || !Array.isArray(pages[p].items)) break
      r.items = r.items.concat(pages[p].items)
    }
    return root.cleanJson(r)
  }

  function pickAlbum(raw) {
    if (albumSearch.forKey !== albumKey) return
    var r = jobResult(raw)
    var list = r && Array.isArray(r.items) ? r.items : []
    var want = album.toLowerCase(), byName = ""
    for (var i = 0; i < list.length; i++) {
      var t = list[i], meta = t && t.provider_meta
      if (!validAlbumMeta(meta)) continue
      if (artUrl && t.album_art_url === artUrl) { fetchAlbum(meta.albumID, "spotify"); return }
      if (!byName && String(t.album || t.title || "").toLowerCase() === want) byName = meta.albumID
    }
    if (byName) fetchAlbum(byName, "spotify")
    else backState = "error"
  }

  property string backAlbumId: ""

  // Slow-motion factor for the flip (turn and lift). 1 is normal speed.
  readonly property real flipSlowmo: 1

  function fetchAlbum(id, provider) {
    backAlbumId = id
    backProvider = provider
    albumFetch.forKey = albumKey
    albumFetch.command = ["cliamp", "remote", "call", "provider.album_tracks", "--params",
      JSON.stringify({ provider: provider, album: id, limit: 100 })]
    rerun(albumFetch)
  }

  // A track from cliamp, kept to the fields shown and handed back to it:
  // Spotify ids, stream and episode URLs, and local files all pass; strings
  // are capped, and the provider's own notes (a station's country, an
  // episode's feed) ride along so cliamp can play it again.
  function cleanTrack(t) {
    if (!t || typeof t.path !== "string" || t.path.length > 2048 || t.path === "" || /[\u0000-\u001f\u007f]/.test(t.path)) return null
    var meta = null
    if (t.provider_meta && typeof t.provider_meta === "object") {
      meta = {}
      for (var k in t.provider_meta) {
        if (typeof t.provider_meta[k] === "string" && k.length <= 64) meta[k] = t.provider_meta[k].slice(0, 1024)
      }
    }
    var out = {
      title: String(t.title || "").slice(0, 200),
      artist: String(t.artist || "").slice(0, 200),
      album: String(t.album || "").slice(0, 200),
      genre: String(t.genre || "").slice(0, 200),
      path: t.path,
      album_art_url: typeof t.album_art_url === "string" ? t.album_art_url.slice(0, 512) : "",
      year: Number(t.year) || 0,
      track_number: Number(t.track_number) || 0,
      // (duration_secs and realtime: what older caches have)
      duration: Number(t.duration) || Number(t.duration_secs) || 0,
      stream: t.stream === true,
      live: t.live === true || t.realtime === true
    }
    if (meta) out.provider_meta = meta
    return out
  }

  // A radio station's country and bitrate, for its row in a list.
  function stationNote(t) {
    var m = t && t.provider_meta
    if (!m) return ""
    var bits = []
    if (m["radio.country"]) bits.push(String(m["radio.country"]).replace(/^The /, ""))
    if (m["radio.bitrate"] && m["radio.bitrate"] !== "0") bits.push(m["radio.bitrate"] + "k")
    if (bits.length === 0 && t.genre) bits.push(t.genre.split(",")[0])
    return bits.join(" · ")
  }

  function takeAlbum(raw) {
    if (albumFetch.forKey !== albumKey) return
    var r = jobResult(raw)
    var list = r && Array.isArray(r.items) ? r.items : []
    var out = []
    for (var i = 0; i < list.length && out.length < 100; i++) {
      var t = cleanTrack(list[i])
      if (t) out.push(t)
    }
    backTracks = out
    backState = out.length > 0 ? "ready" : "error"
  }

  // ---- play, or add to the queue ------------------------------------------
  //
  // Three separate things, as in most players:
  //  - a track picked inside an album or a playlist plays that list from
  //    there: the list replaces the queue;
  //  - a song picked on its own (search results) plays right away, and what
  //    was playing carries on after it;
  //  - adding to the queue never changes what's playing.
  //
  // What cliamp gives to build them with: queue.add with play appends a
  // track to the end of its list and plays it there (so picks pile up, and
  // the list ends after them); with next it appends it marked to play next
  // (play_next, in the order added), and after those cliamp goes back to
  // where it was.
  // So a song played on its own is queued in front and skipped to. Songs
  // queued here are tagged, and taken out of the list once they've played;
  // cliamp would keep them at the end, where they'd come round again.

  // Every action looks at the queue first: what is waiting to play next, and
  // whether the queue already is the album asked for. fn gets
  // { tracks, index, rev }, or null when cliamp didn't answer.
  property var queueAsks: []
  function withQueue(fn) {
    queueAsks = queueAsks.concat([{ fn: fn, at: Date.now() }])
    if (!queueAsk.running) queueAsk.running = true
  }
  function answerQueueAsks(raw) {
    var q = null
    var r = jobResult(raw)
    if (r && Array.isArray(r.items)) {
      var idx = Number(r.index)
      q = { tracks: r.items, index: r.items.length === 0 ? -1 : (isFinite(idx) ? idx : 0), rev: Number(r.revision) }
    }
    var asks = queueAsks
    queueAsks = []
    // An ask left over from a request that never came back is dropped: its
    // click was long ago.
    for (var i = 0; i < asks.length; i++) if (Date.now() - asks[i].at < 5000) asks[i].fn(q)
  }
  Process {
    id: queueAsk
    command: [root.callScript, "--pages", "5000", "queue.list"]
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.answerQueueAsks(text) }
  }

  // Run cliamp operations ([name, params]) one after another, stopping at
  // the first that fails. An operation may carry other params to try when
  // its own fail ([name, params, otherwise]).
  function runOps(ops) {
    var args = ["sh", "-c",
      'while [ $# -ge 3 ]; do cliamp remote call "$1" --params "$2" >/dev/null 2>&1'
      + ' || { [ -n "$3" ] && cliamp remote call "$1" --params "$3" >/dev/null 2>&1; } || exit 1; shift 3; done', "sh"]
    for (var i = 0; i < ops.length; i++)
      args.push(ops[i][0], JSON.stringify(ops[i][1] || {}), ops[i][2] ? JSON.stringify(ops[i][2]) : "")
    Quickshell.execDetached(args)
  }
  // Load a playlist or an album as the queue and play it from track `at`;
  // from its first track if the list cliamp loads is shorter than the one
  // shown (it changed in between).
  function loadOp(what, at) {
    var from = {}
    for (var k in what) from[k] = what[k]
    from.index = Math.max(0, at)
    return ["queue.load", from, what]
  }
  function afterPlay() {
    refreshSoon.restart()
    queueRefreshSoon.restart()
    queueRefresh.restart()
  }

  // A track as cliamp takes it back: without its place in the list.
  function bareTrack(t) {
    var o = {}
    for (var k in t) if (k !== "index" && k !== "play_next") o[k] = t[k]
    return o
  }
  // The mark on songs queued here, kept in the track's own details.
  readonly property string queuedTag: "guiamp.queued"
  function taggedTrack(t) {
    var o = bareTrack(t), m = {}
    if (o.provider_meta && typeof o.provider_meta === "object") for (var k in o.provider_meta) m[k] = o.provider_meta[k]
    m[queuedTag] = "1"
    o.provider_meta = m
    return o
  }
  function queuedHere(t) {
    return !!t && !!t.provider_meta && typeof t.provider_meta === "object" && t.provider_meta[queuedTag] === "1"
  }
  // The songs waiting to play next, in their order, with their places.
  function pendingOf(q) {
    var out = []
    if (q) for (var i = 0; i < q.tracks.length; i++) {
      var t = q.tracks[i]
      if (t && t.play_next > 0) out.push({ at: i, track: t })
    }
    out.sort(function(a, b) { return a.track.play_next - b.track.play_next })
    return out
  }
  // Queue them again, after something replaced the list.
  function requeueOps(pending) {
    return pending.map(function(p) { return ["queue.add", { tracks: [root.bareTrack(p.track)], next: true }] })
  }
  // Take tracks out of the list, last first so the places hold. Only if the
  // list is still the one that was read: two bars on two monitors must not
  // both remove "track 7".
  function removeOps(places, rev) {
    var sorted = places.slice().sort(function(a, b) { return b - a })
    return sorted.map(function(at, n) {
      return ["queue.remove", n === 0 && isFinite(rev) ? { index: at, if_revision: rev } : { index: at }]
    })
  }

  // Whether the queue already is this album, with the track at its place
  // (songs added to the queue may follow it).
  function queueHoldsAlbum(q, tracks, index, t) {
    var n = tracks ? tracks.length : 0
    if (!q || n === 0 || q.tracks.length < n || index >= n) return false
    var at = function(i) { return q.tracks[i] ? q.tracks[i].path : undefined }
    return at(0) === tracks[0].path && at(n - 1) === tracks[n - 1].path && at(index) === t.path
  }

  // Play track `index` of an album as the album: the album replaces the
  // queue and plays from the chosen track, so skipping carries on through
  // the album.
  // When the queue already is this album, the track is just jumped to.
  // A podcast episode plays on its own: running on into the show's older
  // episodes isn't wanted.
  function playFromAlbum(albumId, t, index, provider, tracks) {
    provider = provider || "spotify"
    var asAlbum = provider !== "podcast" && typeof albumId === "string" && albumId !== "" && albumId.length <= 1024 && index >= 0
    if (!asAlbum) { playOnly(t); return }
    withQueue(function(q) {
      if (root.queueHoldsAlbum(q, tracks, index, t)) root.runOps([["queue.play", { index: index }]])
      else root.runOps([root.loadOp({ provider: provider, album: albumId }, index)]
        .concat(root.requeueOps(root.pendingOf(q))))
      root.afterPlay()
    })
  }

  // After a play: the queue tab, and the sweep below.
  Timer { id: queueRefresh; interval: 2000; onTriggered: root.sweepQueue() }

  // Play one thing as the whole queue: an episode or a station. Songs
  // waiting to play next are kept.
  function playOnly(t) {
    if (!t) return
    withQueue(function(q) {
      root.runOps([["queue.clear", {}], ["queue.add", { tracks: [t], play: true }]].concat(root.requeueOps(root.pendingOf(q))))
      root.afterPlay()
    })
  }

  // Play a song now, without giving up what was playing: it goes to the
  // front of the songs waiting and is skipped to; afterwards cliamp carries
  // on where it was, and the song leaves the queue (see sweepQueue).
  function playNow(t) {
    if (!queueable(t)) { playOnly(t); return }
    withQueue(function(q) {
      if (!q || q.tracks.length === 0) {
        // Nothing loaded: the song is the queue.
        root.runOps([["queue.clear", {}], ["queue.add", { tracks: [t], play: true }]])
      } else {
        // The songs already waiting step out and line up again behind it.
        var pending = root.pendingOf(q)
        root.runOps(root.removeOps(pending.map(function(p) { return p.at }), q.rev)
          .concat([["queue.add", { tracks: [root.taggedTrack(t)], next: true }]])
          .concat(root.requeueOps(pending))
          .concat([["player.next", {}]]))
      }
      root.afterPlay()
    })
  }

  // Add a track to the queue: cliamp plays it after the current track (in
  // the order added, when there are several), then carries on where it was.
  // Stations and episodes are played, not queued.
  function queueable(t) {
    return !!t && typeof t.path === "string" && t.path !== "" && !t.live && !t.stream && episodeKey(t) === ""
  }
  property string queuedPath: ""   // the track just added: its row shows a check for a moment
  Timer { id: queuedFade; interval: 1800; onTriggered: root.queuedPath = "" }
  function addToQueue(t) {
    if (!queueable(t)) return
    runOps([["queue.add", { tracks: [taggedTrack(t)], next: true }]])
    queuedPath = t.path
    queuedFade.restart()
    queueRefreshSoon.restart()
  }

  // Songs queued here leave the list once they've played: any that carries
  // the tag, isn't waiting any more and isn't the one playing.
  function sweepQueue() {
    withQueue(function(q) {
      if (!q || !isFinite(q.rev)) return
      var played = []
      for (var i = 0; i < q.tracks.length; i++) {
        var t = q.tracks[i]
        if (root.queuedHere(t) && !(t.play_next > 0) && i !== q.index) played.push(i)
      }
      if (played.length === 0) return
      root.runOps(root.removeOps(played, q.rev))
      queueRefreshSoon.restart()
    })
  }
  Timer { id: sweepSoon; interval: 1200; onTriggered: root.sweepQueue() }

  onAlbumKeyChanged: if (flipped || popupOpen) loadBack()

  Process {
    id: albumSearch
    property bool skip: false
    property string forKey: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: if (!albumSearch.skip) root.pickAlbum(text) }
    onExited: function(code) { if (albumSearch.skip) { albumSearch.skip = false; return } if (code !== 0 && root.backState === "loading") root.backState = "error" }
  }
  Process {
    id: albumFetch
    property bool skip: false
    property string forKey: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: if (!albumFetch.skip) root.takeAlbum(text) }
    onExited: function(code) { if (albumFetch.skip) { albumFetch.skip = false; return } if (code !== 0 && root.backState === "loading") root.backState = "error" }
  }
  // ---- search --------------------------------------------------------------
  //
  // Search through cliamp, on the source picked above the results (Tab
  // switches). One request returns albums first, then songs. Songs play like
  // the back cover's tracks; an album opens its tracklist first. Radio
  // results are stations, which play at once; podcast results are shows,
  // which open to their episodes. Artist pages are Spotify's.

  // Unified search mode: active whenever the omnibar has a query on a
  // searchable source, or an album/artist page is open.
  readonly property bool searchMode: listsOpen && listsTab === "playlists"
    && (!!browseAlbum || !!browseArtist || (currentSourceSearchable && searchQuery.trim() !== ""))
  readonly property bool searchOpen: searchMode
  property string searchQuery: ""
  property var searchSongs: []
  property var searchAlbums: []
  property string searchState: "idle"   // idle, loading, ready, error
  property var browseAlbum: null
  property var browseTracks: []
  property string browseState: "idle"
  property var searchArtists: []
  property var browseArtist: null
  property var artistSongs: []
  property var artistAlbums: []
  property string artistState: "idle"

  // ---- recent searches -----------------------------------------------------
  // Shown under the empty search box, each source with its own. A query
  // counts once something from its results is used (played, or an album or
  // artist opened), so half-typed queries never land here. Kept in
  // ~/.local/state/jok.guiamp as [{ q, s }] (plain strings, from
  // before sources, are Spotify's).
  readonly property string stateDir: (Quickshell.env("XDG_STATE_HOME") || (Quickshell.env("HOME") + "/.local/state")) + "/jok.guiamp"
  readonly property int recentMax: 8
  property var recentSearches: []   // every source's, newest first
  readonly property var shownRecents: recentSearches.filter(function(r) { return r.s === root.searchSource }).slice(0, recentMax)
  readonly property bool showRecents: listsOpen && listsTab === "playlists" && !openPlaylist
    && !browseAlbum && !browseArtist && currentSourceSearchable
    && searchQuery.trim() === "" && searchField.activeFocus && shownRecents.length > 0
  readonly property var recentRows: shownRecents.map(function(r) { return { kind: "recent", item: r.q } })

  FileView {
    id: recentFile
    path: root.stateDir + "/recent-searches.json"
    printErrors: false
    onLoaded: {
      try {
        var list = JSON.parse(text())
        if (!Array.isArray(list)) return
        var out = []
        for (var i = 0; i < list.length && out.length < 40; i++) {
          var r = list[i]
          if (typeof r === "string") r = { q: r, s: "spotify" }
          if (r && typeof r.q === "string" && r.q.trim() !== "" && typeof r.s === "string" && /^[a-z0-9_-]{1,32}$/.test(r.s))
            out.push({ q: r.q.slice(0, 200), s: r.s })
        }
        root.recentSearches = out
      } catch (e) {}
    }
  }

  function setRecents(list) {
    recentSearches = list
    Quickshell.execDetached(["sh", "-c", 'mkdir -p "$1" && printf "%s" "$2" > "$1/recent-searches.json"',
      "sh", stateDir, JSON.stringify(list)])
  }
  function rememberSearch(q) {
    q = String(q || "").trim().slice(0, 200)
    if (q.length < 2) return
    var s = searchSource, next = [{ q: q, s: s }], kept = 1
    for (var i = 0; i < recentSearches.length && next.length < 40; i++) {
      var r = recentSearches[i]
      if (r.s === s && r.q.toLowerCase() === q.toLowerCase()) continue
      if (r.s === s && kept >= recentMax) continue
      if (r.s === s) kept++
      next.push(r)
    }
    setRecents(next)
  }
  // Forget the i-th of the recent searches shown (this source's).
  function forgetSearch(i) {
    if (i < 0 || i >= shownRecents.length) return
    var gone = shownRecents[i]
    setRecents(recentSearches.filter(function(r) { return !(r.s === gone.s && r.q === gone.q) }))
    if (searchCursor >= shownRecents.length) searchCursor = shownRecents.length - 1
  }
  function clearRecents() {
    var s = searchSource
    setRecents(recentSearches.filter(function(r) { return r.s !== s }))
  }
  // A recent search goes back in the box and runs again.
  function useRecent(q) {
    searchCursor = -1
    searchField.text = q
    searchField.forceActiveFocus()
    searchField.cursorPosition = searchField.text.length
  }

  // The first credited artist ("A, B" -> "A").
  function primaryArtist(a) { return String(a || "").split(", ")[0].trim() }

  readonly property var artistRows: {
    if (!browseArtist) return []
    var rows = [{ kind: "artisthead", label: browseArtist.name }]
    if (artistSongs.length > 0) {
      rows.push({ kind: "header", label: "Popular" })
      for (var i = 0; i < artistSongs.length; i++) rows.push({ kind: "song", item: artistSongs[i] })
    }
    if (artistAlbums.length > 0) {
      rows.push({ kind: "header", label: "Albums" })
      for (var k = 0; k < artistAlbums.length; k++) rows.push({ kind: "album", item: artistAlbums[k] })
    }
    return rows
  }

  readonly property var searchRows: {
    var rows = []
    if (searchArtists.length > 0) {
      rows.push({ kind: "header", label: "Artist" })
      for (var a = 0; a < searchArtists.length; a++) rows.push({ kind: "artist", item: searchArtists[a] })
    }
    if (searchSongs.length > 0) {
      rows.push({ kind: "header", label: searchSongs[0].live ? "Stations" : searchSource === "podcast" ? "Episodes" : "Songs" })
      for (var i = 0; i < searchSongs.length; i++) rows.push({ kind: "song", item: searchSongs[i] })
    }
    if (searchAlbums.length > 0) {
      rows.push({ kind: "header", label: searchSource === "podcast" ? "Shows" : "Albums" })
      for (var k = 0; k < searchAlbums.length; k++) rows.push({ kind: "album", item: searchAlbums[k] })
    }
    return rows
  }

  // Each source's wording in the omnibar and under it.
  readonly property string searchPlaceholder: !currentSourceSearchable ? "Filter " + sourceName(pickedSource)
    : searchSource === "spotify" ? "Search Spotify"
    : searchSource === "radio" ? "Search radio stations"
    : searchSource === "podcast" ? "Search podcasts"
    : searchSource === "local" ? "Search your music"
    : "Search " + sourceName(searchSource)
  readonly property string searchHint: searchSource === "radio" ? "Find stations by name, genre or country"
    : searchSource === "podcast" ? "Find shows by name or topic"
    : searchSource === "spotify" ? "Search artists, songs and albums"
    : "Search " + sourceName(searchSource)

  // The playing track's artist and album can be opened in search when its
  // source has pages for them: Spotify's artists and albums, a podcast's show.
  readonly property bool hasSpotify: { var sp = findSource("spotify"); return sp !== null && !sp.setup }
  readonly property bool artistBrowsable: artist !== "" && hasSpotify && (playingSource === "spotify" || playingSource === "")
  readonly property bool albumBrowsable: album !== ""
    && (playingSource === "podcast" || (hasSpotify && (playingSource === "spotify" || playingSource === "")))

  // After starting a track, episode, station, or playlist, back to the player.
  function showPlayer() {
    openCheckDue = false
    listsOpen = false
    escCatcher.forceActiveFocus()
    // The next cover change comes from this pick: flip to it.
    pendingCoverFlip = true
    coverFlipExpiry.restart()
  }

  // After a song is picked from search, back to the player.
  function finishSearch() {
    rememberSearch(searchQuery)
    closeSearch()
    showPlayer()
  }

  // ---- cover swap flip ------------------------------------------------------
  //
  // The cover the dropdown shows. It follows coverSource, except after a pick
  // from search: then it holds the old cover until the new one is saved
  // locally, and the sleeve flips from one to the other.
  property string shownCover: ""
  property string nextCover: ""
  property bool pendingCoverFlip: false

  onCoverSourceChanged: {
    if (pendingCoverFlip && popupOpen && shownCover !== "") {
      // Wait for the saved copy, so the new face is never blank mid-turn.
      if (coverSource.indexOf("file://") === 0 && coverSource !== shownCover) {
        nextCover = coverSource
        coverFlip.restart()
      }
    } else {
      shownCover = coverSource
    }
  }

  Timer {
    id: coverFlipExpiry
    interval: 15000
    onTriggered: {
      root.pendingCoverFlip = false
      if (!coverFlip.running) root.shownCover = root.coverSource
    }
  }

  // Open search on the playing album's tracklist. Uses the album the back
  // cover already found; until then, a search for the album and artist.
  // If the album isn't found yet, the search for it shows meanwhile and the
  // album opens once the lookup finishes.
  property bool pendingAlbumOpen: false

  function searchAlbum() {
    if (!albumBrowsable) return
    // A podcast episode: its show's episodes, found by the episode's feed.
    if (playingSource === "podcast") {
      if (podcastFeed === "") return
      pendingSourceNumber = 0
      userPickedSource = true
      pickedSource = "podcast"
      openSearch()
      searchField.text = album.slice(0, 200)
      var show = { id: podcastFeed, title: album, artist: artist, art: /^https:\/\//.test(artUrl) ? artUrl : "", year: 0, provider: "podcast" }
      Qt.callLater(function() { root.openBrowse(show) })
      return
    }
    pendingSourceNumber = 0
    userPickedSource = true
    pickedSource = "spotify"
    openSearch()
    searchField.text = (album + " " + primaryArtist(artist)).slice(0, 200)
    if (backAlbumId !== "" && backKey === albumKey && backState === "ready") {
      Qt.callLater(openPlayingAlbum)
    } else {
      pendingAlbumOpen = true
      loadBack()
    }
  }
  function openPlayingAlbum() {
    pendingAlbumOpen = false
    openBrowse({ id: backAlbumId, title: album, artist: artist, art: artUrl, year: year, provider: backProvider })
  }
  onBackStateChanged: {
    if (!pendingAlbumOpen) return
    if (backState === "ready" && searchOpen) openPlayingAlbum()
    else if (backState === "error" || !searchOpen) pendingAlbumOpen = false
  }

  // Open search on an artist's page, with their name in the search box so
  // backing out lands on results for them.
  function searchArtist(name) {
    if (!name) return
    pendingSourceNumber = 0
    userPickedSource = true
    pickedSource = "spotify"
    openSearch()
    searchField.text = name
    Qt.callLater(function() { root.openArtist({ name: name }) })
  }

  function openSearch() {
    lyricsOpen = false
    chaptersOpen = false
    keysOpen = false
    flipped = false
    closeSourcePopover()
    openPlaylist = null
    browseAlbum = null
    browseArtist = null
    listsTab = "playlists"
    listsOpen = true
    searchField.text = ""
    Qt.callLater(function() {
      searchField.forceActiveFocus()
      searchField.selectAll()
    })
  }
  function closeSearch() {
    if (searchField.text !== "") searchField.text = ""
    searchQuery = ""
    searchSongs = []
    searchAlbums = []
    searchArtists = []
    searchState = "idle"
    searchCursor = -1
    pendingAlbumOpen = false
    browseAlbum = null
    browseArtist = null
  }
  // Esc: out of an album, then an artist, then clear query, then close sheet, then dropdown.
  function goBack() {
    if (sourcePopoverOpen) {
      if (sourcesEditing) { sourcesEditing = false; return }
      closeSourcePopover()
      return
    }
    if (browseAlbum) {
      if (browseIsPodcast && browseEpSearchText !== "") {
        browseEpSearchText = ""
        browseEpSearchField.text = ""
        searchCursor = -1
        return
      }
      browseAlbum = null; searchCursor = -1
    }
    else if (browseArtist) { browseArtist = null; searchCursor = -1 }
    else if (listsOpen && listsTab === "playlists" && searchQuery.trim() !== "") {
      closeSearch()
      escCatcher.forceActiveFocus()
    }
    else if (listsOpen && listsTab === "playlists" && openPlaylist) {
      if (showOpen && epSearchText !== "") {
        epSearchText = ""
        epSearchField.text = ""
        listCursor = -1
        return
      }
      openPlaylist = null
    }
    else if (listsOpen && listsTab === "playlists" && podShowsOpen) {
      podShowsOpen = false
    }
    else if (listsOpen) {
      listsOpen = false
    }
    else close()
  }

  onSearchQueryChanged: searchDebounce.restart()

  Timer {
    id: searchDebounce
    interval: 200
    onTriggered: root.runSearch()
  }

  // In-memory LRU cache for recent (source, query) search results (5 min TTL).
  property var searchCache: ({})
  property var searchCacheOrder: []
  readonly property int searchCacheMax: 24
  readonly property int searchCacheTtlMs: 5 * 60 * 1000
  function searchCacheKey(src, q) { return src + "\u0000" + q.toLowerCase() }
  function putSearchCache(src, q, songs, albums, artists) {
    var key = searchCacheKey(src, q)
    var m = searchCache, ord = searchCacheOrder.filter(function(k) { return k !== key })
    m[key] = { songs: songs, albums: albums, artists: artists, at: Date.now() }
    ord.push(key)
    while (ord.length > searchCacheMax) {
      var evict = ord.shift()
      delete m[evict]
    }
    searchCache = m
    searchCacheOrder = ord
  }

  function runSearch() {
    if (!currentSourceSearchable) {
      searchSongs = []
      searchAlbums = []
      searchArtists = []
      searchState = "idle"
      return
    }
    var q = searchQuery.trim().slice(0, 200)
    if (q.length < 2) {
      searchSongs = []
      searchAlbums = []
      searchArtists = []
      searchState = "idle"
      return
    }
    var ss = findSource(searchSource)
    if (ss && ss.setup) {
      searchSongs = []
      searchAlbums = []
      searchArtists = []
      searchState = "error"
      return
    }
    var cached = searchCache[searchCacheKey(searchSource, q)]
    if (cached && Date.now() - cached.at < searchCacheTtlMs) {
      searchSongs = cached.songs
      searchAlbums = cached.albums
      searchArtists = cached.artists
      searchState = "ready"
      return
    }
    searchState = "loading"
    searchProc.forQuery = q
    searchProc.forSource = searchSource
    searchProc.command = ["cliamp", "remote", "call", "provider.search", "--params",
      JSON.stringify({ provider: searchSource, query: q, limit: searchSource === "spotify" ? 100 : 40 })]
    rerun(searchProc)
  }
  // Another source picked: the results so far are the old one's.
  onSearchSourceChanged: {
    searchSongs = []
    searchAlbums = []
    searchArtists = []
    searchState = "idle"
    browseAlbum = null
    browseArtist = null
    searchCursor = -1
    if (listsOpen && listsTab === "playlists" && currentSourceSearchable && searchQuery.trim().length >= 2) runSearch()
  }

  function albumEntry(t, meta, provider) {
    return {
      id: meta.albumID,
      title: String(t.title || t.album || "").slice(0, 200),
      artist: String(t.artist || "").slice(0, 200),
      art: typeof t.album_art_url === "string" && /^https:\/\//.test(t.album_art_url) ? t.album_art_url.slice(0, 512) : "",
      year: Number(t.year) || 0,
      provider: provider || "spotify"
    }
  }
  // Spotify album ids, podcast feed URLs and the like.
  function validAlbumMeta(meta) {
    return meta && meta.kind === "album" && typeof meta.albumID === "string"
      && meta.albumID.length > 0 && meta.albumID.length <= 1024 && /^\S+$/.test(meta.albumID)
  }

  function takeSearch(raw, forQuery, forSource) {
    if (forQuery !== searchQuery.trim().slice(0, 200) || forSource !== searchSource) return
    var r = jobResult(raw)
    if (!r) { searchState = "error"; return }
    clearSignIn(forSource)
    var list = Array.isArray(r.items) ? r.items : []
    var songs = [], albums = [], artists = [], seen = {}
    // Stations are what radio search is for: show more of them.
    // Spotify's results also carry albums and an artist; the others are all tracks.
    var maxSongs = forSource === "spotify" ? 8 : 25
    for (var i = 0; i < list.length; i++) {
      var t = list[i], meta = t && t.provider_meta
      var who = primaryArtist(t && t.artist).slice(0, 200)
      // Only the top artist: the first one the results credit. Artist pages
      // are built from Spotify's search, so only there.
      if (forSource === "spotify" && who && !seen[who.toLowerCase()] && artists.length < 1) {
        seen[who.toLowerCase()] = true
        artists.push({ name: who })
      }
      if (meta && meta.kind === "album") {
        if (albums.length < 8 && validAlbumMeta(meta)) albums.push(albumEntry(t, meta, forSource))
      } else if (songs.length < maxSongs) {
        var c = cleanTrack(t)
        if (c) songs.push(c)
      }
    }
    searchSongs = songs
    searchAlbums = albums
    searchArtists = artists
    searchState = "ready"
    putSearchCache(forSource, forQuery, songs, albums, artists)
  }

  function openArtist(a) {
    if (searchOpen) rememberSearch(searchQuery)
    browseAlbum = null
    browseArtist = a
    artistSongs = []
    artistAlbums = []
    artistState = "loading"
    artistProc.forName = a.name
    artistProc.command = ["cliamp", "remote", "call", "provider.search", "--params",
      JSON.stringify({ provider: "spotify", query: a.name.slice(0, 200), limit: 100 })]
    rerun(artistProc)
  }

  function takeArtist(raw, forName) {
    if (!browseArtist || browseArtist.name !== forName) return
    var r = jobResult(raw)
    if (!r) { artistState = "error"; return }
    var list = Array.isArray(r.items) ? r.items : []
    var want = forName.toLowerCase(), songs = [], albums = [], titles = {}
    for (var i = 0; i < list.length; i++) {
      var t = list[i], meta = t && t.provider_meta
      if (primaryArtist(t && t.artist).toLowerCase() !== want) continue
      if (validAlbumMeta(meta)) {
        var e = albumEntry(t, meta, "spotify"), key = e.title.toLowerCase()
        if (!titles[key]) { titles[key] = true; albums.push(e) }
      } else if (!meta && songs.length < 5) {
        var c = cleanTrack(t)
        if (c) songs.push(c)
      }
    }
    albums.sort(function(x, y) { return y.year - x.year })
    artistSongs = songs
    artistAlbums = albums
    artistState = songs.length + albums.length > 0 ? "ready" : "error"
  }

  function openBrowse(a) {
    if (searchOpen) rememberSearch(searchQuery)
    browseAlbum = a
    var ckey = trackCacheKey(a.provider || "spotify", a.id, true)
    var cached = tracklistCache[ckey]
    if (cached && cached.tracks && cached.tracks.length > 0) {
      browseTracks = cached.tracks
      browseTotal = cached.total
      browseLoaded = cached.loaded
      browseState = "ready"
      if (Date.now() - cached.at < tracklistTtlMs) return
    } else {
      browseTracks = []
      browseTotal = 0
      browseLoaded = 0
      browseState = "loading"
    }
    browseProc.forId = a.id
    browseProc.command = ["cliamp", "remote", "call", "provider.album_tracks", "--params",
      JSON.stringify({ provider: a.provider || "spotify", album: a.id, offset: 0, limit: a.provider === "podcast" ? 200 : 100 })]
    rerun(browseProc)
  }
  // A show's older episodes, as its page is scrolled to the end (or searched).
  readonly property bool browseIsPodcast: !!browseAlbum && browseAlbum.provider === "podcast"
  property string browseEpSearchText: ""
  readonly property string browseEpQuery: browseIsPodcast ? browseEpSearchText.trim().toLowerCase() : ""
  readonly property var browseShown: {
    if (!browseIsPodcast || browseEpQuery === "") return browseTracks
    var q = browseEpQuery
    return browseTracks.filter(function(t) { return root.episodeMatches(t, q) })
  }
  onBrowseAlbumChanged: {
    browseEpSearchText = ""
    if (browseEpSearchField.text !== "") browseEpSearchField.text = ""
  }
  onBrowseEpQueryChanged: {
    searchCursor = -1
    if (browseEpQuery !== "") loadMoreBrowse()
  }
  property int browseTotal: 0
  property int browseLoaded: 0
  function loadMoreBrowse() {
    if (!browseAlbum || browseAlbum.provider !== "podcast" || browseState !== "ready" || browseLoaded >= browseTotal || browseMoreProc.running) return
    if (browseEpQuery !== "" && browseLoaded >= 5000) return
    browseMoreProc.forId = browseAlbum.id
    browseMoreProc.command = ["cliamp", "remote", "call", "provider.album_tracks", "--params",
      JSON.stringify({ provider: "podcast", album: browseAlbum.id, offset: browseLoaded, limit: 200 })]
    browseMoreProc.running = true
  }
  function takeMoreBrowse(raw, forId) {
    if (!browseAlbum || browseAlbum.id !== forId) return
    var r = jobResult(raw)
    if (!r || !Array.isArray(r.items) || r.items.length === 0) { browseTotal = browseLoaded; return }
    var all = browseTracks.slice()
    for (var i = 0; i < r.items.length; i++) {
      var t = cleanTrack(r.items[i])
      if (t) all.push(t)
    }
    browseLoaded += r.items.length
    keepScroll(browseList, function() { root.browseTracks = all })
    if (browseEpQuery !== "" && browseLoaded < browseTotal && browseLoaded < 5000) Qt.callLater(loadMoreBrowse)
  }
  Process {
    id: browseMoreProc
    property string forId: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: root.takeMoreBrowse(text, browseMoreProc.forId) }
  }

  function takeBrowse(raw, forId) {
    if (!browseAlbum || browseAlbum.id !== forId) return
    var r = jobResult(raw)
    var list = r && Array.isArray(r.items) ? r.items : []
    var out = []
    for (var i = 0; i < list.length && out.length < 200; i++) {
      var t = cleanTrack(list[i])
      if (t) out.push(t)
    }
    browseLoaded = list.length
    browseTotal = Math.max(list.length, Number(r && r.total) || 0)
    if (browseState === "ready") keepScroll(browseList, function() { root.browseTracks = out })
    else browseTracks = out
    browseState = out.length > 0 ? "ready" : (browseState === "ready" ? "ready" : "error")
    if (out.length > 0) putTrackCache(trackCacheKey(browseAlbum.provider || "spotify", browseAlbum.id, true), out, browseTotal, browseLoaded)
    if (browseEpQuery !== "" && browseLoaded < browseTotal) Qt.callLater(loadMoreBrowse)
  }

  Process {
    id: searchProc
    property bool skip: false
    property string forQuery: ""
    property string forSource: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: if (!searchProc.skip) root.takeSearch(text, searchProc.forQuery, searchProc.forSource) }
    stderr: StdioCollector { waitForEnd: true; onStreamFinished: if (!searchProc.skip && /sign-in required/i.test(text)) root.noteSignIn(searchProc.forSource) }
    onExited: function(code) { if (searchProc.skip) { searchProc.skip = false; return } if (code !== 0 && root.searchState === "loading") root.searchState = "error" }
  }
  Process {
    id: artistProc
    property bool skip: false
    property string forName: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: if (!artistProc.skip) root.takeArtist(text, artistProc.forName) }
    onExited: function(code) { if (artistProc.skip) { artistProc.skip = false; return } if (code !== 0 && root.artistState === "loading") root.artistState = "error" }
  }
  Process {
    id: browseProc
    property bool skip: false
    property string forId: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: if (!browseProc.skip) root.takeBrowse(text, browseProc.forId) }
    onExited: function(code) { if (browseProc.skip) { browseProc.skip = false; return } if (code !== 0 && root.browseState === "loading") root.browseState = "error" }
  }

  // ---- visualizer ----------------------------------------------------------
  //
  // cliamp streams its spectrum as one JSON line per frame. The stream only
  // runs while music is playing and the bar is horizontal.

  readonly property int visBars: 6
  // rampMode switches the bars from the spectrum to their faded resting
  // state (2/5 height, invisible). It
  // flips one tick after playback stops, once the slower easing is in
  // place, so the bars glide from their last frame instead of snapping.
  property bool rampMode: true
  property int barAnimMs: 60
  // True while the bars rise from rest into the first spectrum frame;
  // later frames wait so they don't cut the glide short.
  property bool settling: false
  property var bands: []
  readonly property bool visWanted: isPlaying && (showLabel || popupOpen)

  // Heavily smoothed low-end energy (0..1) for the cover's ambient halo and
  // radio wave rings. Clamped and damped so it breathes softly rather than strobing.
  readonly property real bassLevel: {
    var n = bands.length
    if (rampMode || n === 0) return 0
    var end = Math.max(1, Math.min(4, Math.ceil(n * 0.2)))
    var sum = 0
    for (var k = 0; k < end; k++) sum += Math.max(0, Number(bands[k]) || 0)
    return Math.min(1, Math.sqrt(sum / end) * 1.1)
  }
  property real smoothBass: (isPlaying && popupOpen && !Style.reduceMotion) ? bassLevel : 0
  Behavior on smoothBass {
    NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic }
  }

  function parseFrame(line) {
    var f
    try { f = JSON.parse(String(line)) } catch (e) { return }
    if (!f || !Array.isArray(f.bands)) return
    var next = f.bands.slice(0, 32)
    if (String(next) !== String(bands)) bandsMovedAt = Date.now()
    if (settling) return
    bands = next
    if (rampMode && visWanted) {
      // First frame after play: fade in and rise into it.
      settling = true
      rampMode = false
      settleTimer.restart()
    }
  }

  // Level 0..1 for bar i, averaging the bands it covers.
  function barLevel(i) {
    var n = bands.length
    if (rampMode || n === 0) return 0
    var a = Math.floor(i * n / visBars), b = Math.max(a + 1, Math.floor((i + 1) * n / visBars))
    var sum = 0
    for (var k = a; k < b; k++) sum += Math.max(0, Number(bands[k]) || 0)
    return Math.min(1, Math.sqrt(sum / (b - a)) * 1.15)
  }

  onVisWantedChanged: {
    visProc.running = visWanted
    if (visWanted) {
      bandsMovedAt = Date.now()
      // Stay at rest until the first frame arrives (see parseFrame).
      barAnimMs = 240
    } else {
      settleTimer.stop()
      settling = false
      barAnimMs = 240
      visFade.restart()
      Qt.callLater(function() {
        root.rampMode = true
        root.bands = []
      })
    }
  }

  // The bars keep their place in the bar while they fade out.
  Timer { id: visFade; interval: Style.duration(330) }

  // Long enough for the staggered glide to finish: 240 ms plus 5 x 15 ms.
  Timer {
    id: settleTimer
    interval: Style.duration(330)
    onTriggered: {
      root.settling = false
      root.barAnimMs = 60
    }
  }

  Process {
    id: visProc
    command: ["cliamp", "visstream", "--fps", "20"]
    stdout: SplitParser { onRead: function(line) { root.parseFrame(line) } }
  }

  // Bring the stream back if cliamp restarts underneath it.
  Timer {
    interval: 3000
    repeat: true
    running: root.visWanted
    onTriggered: if (!visProc.running) visProc.running = true
  }

  // cliamp works out the bands only while its own screen shows the player:
  // on a browse page (where it starts) they stand still whatever plays. When
  // they have for a few seconds, put that screen back on the player.
  property real bandsMovedAt: 0
  Timer {
    interval: 5000
    repeat: true
    running: root.visWanted && root.background
    onTriggered: if (Date.now() - root.bandsMovedAt > 4000 && !viewFix.running) viewFix.running = true
  }
  Process {
    id: viewFix
    command: [root.sessionScript, "player-view"]
  }

  // ---- bar label ---------------------------------------------------------

  property real maxLabelWidth: setting("maxWidth", 220)
  // Bar lyrics: while a song plays, its current line takes the title's place
  // in the bar. T in the dropdown (or the button on the lyrics sheet) switches
  // between that and titles only, and the choice is kept in
  // <stateDir>/bar-lyrics; "lyrics": false on the widget's shell.json entry
  // sets where it starts.
  property bool barLyrics: String(setting("lyrics", true)) !== "false"
  function toggleBarLyrics() {
    barLyrics = !barLyrics
    Quickshell.execDetached(["sh", "-c", 'mkdir -p "$1" && printf "%s" "$2" > "$1/bar-lyrics"', "sh", stateDir, barLyrics ? "on" : "off"])
    barLyricsOn()
  }
  // Just turned on: this song's lyrics, and the room for them.
  function barLyricsOn() {
    if (!barLyrics) return
    wantLyrics()
    if (lyrics.length > 0) roomTimer.restart()
  }
  FileView {
    id: barLyricsFile
    path: root.stateDir + "/bar-lyrics"
    printErrors: false
    // Each monitor's bar has its own copy of the widget: they follow the file.
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      var v = String(text()).trim()
      if ((v === "on" || v === "off") && root.barLyrics !== (v === "on")) {
        root.barLyrics = v === "on"
        root.barLyricsOn()
      }
    }
  }
  // Bar text: right-click on the widget hides the title (or lyric) text and
  // shows it again; the note and visualizer stay. Kept in <stateDir>/bar-text
  // so every monitor's bar follows it.
  property bool barTextOn: true
  function toggleBarText() {
    barTextOn = !barTextOn
    Quickshell.execDetached(["sh", "-c", 'mkdir -p "$1" && printf "%s" "$2" > "$1/bar-text"', "sh", stateDir, barTextOn ? "on" : "off"])
    if (barTextOn) barLyricsOn()
  }
  FileView {
    id: barTextFile
    path: root.stateDir + "/bar-text"
    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      var v = String(text()).trim()
      if ((v === "on" || v === "off") && root.barTextOn !== (v === "on")) {
        root.barTextOn = v === "on"
        root.barLyricsOn()
      }
    }
  }
  // Room for lyrics: while they run, the label grows past maxWidth to fit the
  // song's longest line, as far as the bar has free space: the gap between
  // this widget and the nearest other thing on the side it grows toward. The
  // bar doesn't say how big that is, so it is measured, once per song.
  property real lyricWant: 0    // the song's longest line, as drawn
  property real lyricAllow: 0   // how far past maxWidth there is room for
  readonly property real lyricLabelWidth: Math.max(maxLabelWidth, Math.min(lyricWant, maxLabelWidth + lyricAllow))
  FontMetrics {
    id: barLyricMetrics
    font.family: root.bar ? root.bar.fontFamily : Style.font.family
    font.pixelSize: Style.font.body
    font.italic: true
  }
  onLyricsChanged: {
    var w = 0
    for (var i = 0; i < lyrics.length; i++) w = Math.max(w, barLyricMetrics.advanceWidth(lyrics[i].text))
    lyricWant = Math.ceil(w) + 2
    lyricAllow = 0
    // Measured once the label has settled at its normal width.
    if (lyrics.length > 0 && barLyrics) roomTimer.restart()
  }
  Timer { id: roomTimer; interval: 400; onTriggered: root.measureRoom() }
  // Neighbours come and go (an update icon, the tray): look again now and then.
  Timer { interval: 5000; repeat: true; running: root.barLyricsLive; onTriggered: root.measureRoom() }
  // Folded down to the note there is no label to measure from: the last
  // measure stands, and it is taken again once the label is back and settled.
  onShowLabelChanged: if (showLabel && lyrics.length > 0 && barLyrics) roomTimer.restart()
  function measureRoom() {
    if (!showLabel) return
    var room = 0
    try {
      var win = root.Window.contentItem
      if (win && !vertical) {
        var mine = [], it = root, centered = false
        while (it) {
          mine.push(it)
          // The bar's centered box re-centers as it grows, toward both sides.
          if (it.region === "center") centered = true
          it = it.parent
        }
        if (centered) { lyricAllow = 0; return }
        var at = root.mapToItem(win, 0, 0)
        var left = at.x, right = at.x + root.width, top = at.y, bottom = at.y + root.height
        var growLeft = fixedEdge === "end"
        var edge = growLeft ? 0 : win.width
        var stack = [win], seen = 0
        while (stack.length > 0 && seen < 5000) {
          var n = stack.pop()
          var kids = n.children
          for (var i = 0; i < kids.length; i++) {
            var k = kids[i]
            seen++
            if (!k || !k.visible || k === root) continue
            stack.push(k)
            // Whole-bar backgrounds and our own parents aren't in the way.
            if (mine.indexOf(k) >= 0 || !(k.width > 0) || !(k.height > 0) || k.width > win.width * 0.6) continue
            var p = k.mapToItem(win, 0, 0)
            if (p.y >= bottom || p.y + k.height <= top) continue
            if (!growLeft && p.x >= right - 1) edge = Math.min(edge, p.x)
            if (growLeft && p.x + k.width <= left + 1) edge = Math.max(edge, p.x + k.width)
          }
        }
        // Keep a gap, and count from the label's normal lyric width.
        room = (growLeft ? left - edge : edge - right) - Style.space(24) + (clipBox.width - maxLabelWidth)
      }
    } catch (e) { room = 0 }
    lyricAllow = Math.max(0, Math.floor(room))
  }

  // A song's synced lyrics are running: the label holds its width meanwhile.
  readonly property bool barLyricsLive: barLyrics && barTextOn && !vertical && isPlaying && lyrics.length > 0 && (!isLive || liveSongStart >= 0)
  readonly property bool barTextIsLyric: barLyrics && isPlaying && barLineIdx >= 0 && barLineIdx < lyrics.length
  // What the bar names: the track — for a podcast the episode title, which
  // scrolls when it runs long (the show is in the tooltip and the player).
  readonly property string barTitle: title
  readonly property string barText: barTextIsLyric ? lyrics[barLineIdx].text : barTitle
  // Changes with every line, even one that repeats the last.
  readonly property string barKey: barTextIsLyric ? "l" + barLineIdx : "t" + barTitle

  // One line of the bar label (see clipBox).
  component BarSlot: Text {
    id: slot
    property bool front: false
    property bool isLyric: false
    property real boxWidth: 0
    readonly property bool needsScroll: implicitWidth > boxWidth + 0.5
    verticalAlignment: Text.AlignVCenter
    textFormat: Text.PlainText
    color: root.bar ? root.bar.barForeground : "white"
    font.family: root.bar ? root.bar.fontFamily : Style.font.family
    // The bar's own font, size and weight, like the clock beside it; a lyric
    // line is set apart in italics.
    font.pixelSize: Style.font.body
    font.italic: isLyric

    readonly property bool marqueeRunning: marqueeAnim.running

    // Long titles scroll, but only while playing and on screen, since
    // each frame redraws the bar.
    NumberAnimation on x {
      id: marqueeAnim
      running: root.barTextOn && slot.front && !slot.isLyric && slot.needsScroll && root.isPlaying && root.visible && !root.popupOpen && !Style.reduceMotion
      onRunningChanged: if (!running && slot.front) slot.x = 0
      loops: Animation.Infinite
      duration: Math.max(6000, slot.implicitWidth * 25)
      from: slot.boxWidth
      to: -slot.implicitWidth
      easing.type: Easing.Linear
    }

    // A lyric line too long for the bar pans once to its end, in the time
    // it has before the next.
    SequentialAnimation {
      id: panAnim
      PauseAnimation { duration: 700 }
      NumberAnimation { id: panMove; target: slot; property: "x"; easing.type: Easing.InOutSine }
    }
    function pan(ms) {
      panAnim.stop()
      if (!needsScroll || Style.reduceMotion || !root.barTextOn) return
      panMove.to = boxWidth - implicitWidth
      panMove.duration = Math.max(500, Math.min(ms, 12000) - 1200)
      panAnim.start()
    }
    function stopPan() { panAnim.stop() }
  }
  readonly property real padX: Style.space(8)

  implicitWidth: showLabel ? row.implicitWidth + padX * 2 : barSize
  implicitHeight: barSize

  Behavior on implicitWidth {
    NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic }
  }

  Row {
    id: row
    anchors.centerIn: parent
    spacing: Style.space(6)
    // The text slides over as the visualizer comes and goes.
    move: Transition { NumberAnimation { properties: "x"; duration: Style.duration(160); easing.type: Easing.OutCubic } }

    Text {
      id: glyph
      textFormat: Text.PlainText
      anchors.verticalCenter: parent.verticalCenter
      text: "󰎈"
      color: root.bar ? root.bar.barForeground : "white"
      opacity: root.isPlaying || !root.hasTrack ? 1 : 0.6
      font.family: root.bar ? root.bar.fontFamily : Style.font.family
      font.pixelSize: Style.font.body
    }

    // Live visualizer, between the note and the text. It takes no room once
    // its bars have faded out (paused), so the title sits by the note.
    Item {
      visible: root.showLabel && (!root.rampMode || root.settling || visFade.running)
      anchors.verticalCenter: parent.verticalCenter
      width: visRow.implicitWidth
      height: Math.round(glyph.height * 0.8)

      Row {
        id: visRow
        anchors.bottom: parent.bottom
        spacing: Math.max(1, Style.space(1.5))

        Repeater {
          model: root.visBars

          Rectangle {
            required property int index
            anchors.bottom: parent.bottom
            width: Math.max(2, Style.space(2.5))
            // Playing: the spectrum. Otherwise the bars sink to 2/5 height
            // and fade out.
            height: !root.rampMode
              ? Math.max(2, Math.round(visRow.parent.height * root.barLevel(index)))
              : Math.max(2, Math.round(visRow.parent.height * 0.4))
            radius: width / 2
            // Always the bar's own text color, never the album's.
            color: root.bar ? root.bar.barForeground : "white"
            opacity: !root.rampMode ? 0.95 : 0
            Behavior on opacity { NumberAnimation { duration: Style.duration(root.barAnimMs); easing.type: Easing.OutCubic } }
            // Fast while following the music; on pause, a short left-to-right
            // stagger into the faded resting state.
            Behavior on height {
              SequentialAnimation {
                PauseAnimation { duration: root.barAnimMs > 60 ? Style.duration(index * 15) : 0 }
                NumberAnimation { duration: Style.duration(root.barAnimMs); easing.type: Easing.OutCubic }
              }
            }
          }
        }
      }
    }

    Item {
      id: clipBox
      visible: root.showLabel && root.barTextOn
      // While a song's lyrics run in the bar the width holds still, so the
      // bar doesn't shift with every line.
      width: root.barLyricsLive ? root.lyricLabelWidth : Math.min(root.maxLabelWidth, front.implicitWidth)
      height: glyph.height
      clip: true
      anchors.verticalCenter: parent.verticalCenter

      // The title, or with bar lyrics the song's current line. A new one
      // drops in from above as the old one falls out below.
      property bool aFront: true
      readonly property Item front: aFront ? slotA : slotB
      readonly property string key: root.barKey
      // Soft edge fade when text overflows left and/or right, instead of hard
      // clipping. Continuous marquee scroll keeps both edges faded so characters
      // glide in and out smoothly; static/panning text ramps each edge's fade
      // proportionally to its overhang so characters never snap.
      readonly property real fadePx: Math.min(width * 0.25, Style.space(22))
      readonly property real fadeFrac: fadePx / Math.max(1, width)
      readonly property real fadeLeftAmt: !front.needsScroll ? 0
        : front.marqueeRunning ? 1
        : Math.max(0, Math.min(1, -front.x / Math.max(1, fadePx)))
      readonly property real fadeRightAmt: !front.needsScroll ? 0
        : front.marqueeRunning ? 1
        : Math.max(0, Math.min(1, (front.x + front.implicitWidth - width) / Math.max(1, fadePx)))
      readonly property bool needsFade: fadeLeftAmt > 0.001 || fadeRightAmt > 0.001

      // Once every binding has caught up (barText may not have yet), and
      // once for several changes at the same moment.
      onKeyChanged: Qt.callLater(swap)
      Component.onCompleted: {
        slotA.text = root.barText
        slotA.isLyric = root.barTextIsLyric
      }

      function swap() {
        var incoming = aFront ? slotB : slotA
        var outgoing = aFront ? slotA : slotB
        barOut.stop()
        barIn.stop()
        incoming.stopPan()
        incoming.text = root.barText
        incoming.isLyric = root.barTextIsLyric
        incoming.x = 0
        aFront = !aFront
        if (Style.reduceMotion) {
          outgoing.opacity = 0
          incoming.y = 0
          incoming.opacity = 1
        } else {
          incoming.y = -height
          incoming.opacity = 0
          barOut.target = outgoing
          barIn.target = incoming
          barOut.start()
          barIn.start()
        }
        if (incoming.isLyric) incoming.pan(root.barLineLeft * 1000)
      }

      Item {
        id: slotLayer
        anchors.fill: parent
        clip: true
        layer.enabled: clipBox.needsFade
        layer.smooth: true
        layer.effect: MultiEffect {
          maskEnabled: true
          maskSource: clipMask
          maskThresholdMin: 0.5
          maskSpreadAtMin: 1.0
        }
        BarSlot { id: slotA; front: clipBox.aFront; boxWidth: clipBox.width; height: clipBox.height }
        BarSlot { id: slotB; front: !clipBox.aFront; boxWidth: clipBox.width; height: clipBox.height; opacity: 0 }
      }

      Rectangle {
        id: clipMask
        anchors.fill: parent
        layer.enabled: true
        visible: false
        gradient: Gradient {
          orientation: Gradient.Horizontal
          GradientStop { position: 0.0; color: Qt.rgba(1, 1, 1, 1 - clipBox.fadeLeftAmt) }
          GradientStop { position: clipBox.fadeFrac; color: "white" }
          GradientStop { position: 1.0 - clipBox.fadeFrac; color: "white" }
          GradientStop { position: 1.0; color: Qt.rgba(1, 1, 1, 1 - clipBox.fadeRightAmt) }
        }
      }

      ParallelAnimation {
        id: barOut
        property Item target: null
        NumberAnimation { target: barOut.target; property: "y"; to: clipBox.height; duration: 240; easing.type: Easing.InQuad }
        NumberAnimation { target: barOut.target; property: "opacity"; to: 0; duration: 240; easing.type: Easing.InQuad }
      }
      SequentialAnimation {
        id: barIn
        property Item target: null
        PauseAnimation { duration: 90 }
        ParallelAnimation {
          NumberAnimation { target: barIn.target; property: "y"; to: 0; duration: 380; easing.type: Easing.OutBack; easing.overshoot: 2.2 }
          NumberAnimation { target: barIn.target; property: "opacity"; to: 1; duration: 200; easing.type: Easing.OutCubic }
        }
      }
    }

  }

  function tooltip() {
    if (!root.hasTrack) return "cliamp"
    var line = root.title + (root.artist ? " — " + root.artist : "")
    var from = root.album || root.station
    if (from) line += "\n" + from
    // Where it's playing from, when that isn't plain Spotify.
    if (root.playingSource !== "" && root.playingSource !== "spotify")
      line += "\n" + root.sourceIcon(root.playingSource) + " " + root.sourceName(root.playingSource) + (root.isLive ? " · Live" : "")
    return line
  }

  MouseArea {
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton

    onClicked: function(mouse) {
      if (mouse.button === Qt.LeftButton) {
        if (root.bar) root.bar.hideTooltip(root)
        root.popupOpen = !root.popupOpen
      } else if (mouse.button === Qt.RightButton) {
        // The title (or lyric) text comes and goes; note and visualizer stay.
        root.toggleBarText()
        if (root.bar && !root.popupOpen) root.bar.showTooltip(root, root.barTextOn ? "Text in the bar: on" : "Text in the bar: off")
      } else if (!root.player) {
        root.openCliamp()
      } else if (root.player.canGoNext) {
        root.player.next()
      }
    }
    // One wheel notch (120) is 5%. Touchpads send smaller deltas, which add
    // up until they make a whole step.
    property real wheelAccum: 0
    onWheel: function(wheel) {
      if (!root.player) return
      wheelAccum += wheel.angleDelta.y
      var steps = wheelAccum > 0 ? Math.floor(wheelAccum / 120) : Math.ceil(wheelAccum / 120)
      if (steps === 0) return
      wheelAccum -= steps * 120
      root.setVolumePct(Math.round(root.volumePct) + steps * 5)
      if (root.bar && !root.popupOpen) root.bar.showTooltip(root, "cliamp volume " + Math.round(root.volumePct) + "%")
    }
    // Read the current volume on hover, so a scroll starts from the real level.
    onEntered: {
      root.refreshStatus()
      if (root.bar && !root.popupOpen) root.bar.showTooltip(root, root.tooltip())
    }
    onExited: if (root.bar) root.bar.hideTooltip(root)
  }

  // ---- album-art theme ---------------------------------------------------
  //
  // The cover is downloaded once per track into ~/.cache/jok.guiamp (https
  // only, 10 MB and 15 s at most, JPEG, PNG, WebP or GIF, saved at 640 px at
  // most, newest 50 kept) so its colors can be read.

  readonly property string cacheDir: (Quickshell.env("XDG_CACHE_HOME") || (Quickshell.env("HOME") + "/.cache")) + "/jok.guiamp"
  property string artFile: ""
  property string artFileUrl: ""   // the cover URL artFile was saved from
  // What the dropdown shows: the downloaded copy once it's saved for this
  // track, the online cover until then.
  readonly property string coverSource: artFile !== "" && artFileUrl === artUrl ? "file://" + artFile : artUrl

  onArtUrlChanged: fetchArt()
  Component.onCompleted: { fetchArt(); refreshStatus(); loadSources(); recentFile.reload(); myStationsFile.reload(); colorFile.reload(); barLyricsFile.reload(); barTextFile.reload(); progressFile.reload(); podFile.reload(); keysAnswerFile.reload(); hiddenFile.reload(); sourceOrderFile.reload(); sourcesCacheFile.reload(); playlistsCacheFile.reload(); latestCacheFile.reload(); podSubsFile.reload() }

  function fetchArt() {
    var url = String(artUrl || "")
    if (!/^https:\/\/[A-Za-z0-9.-]+\/[^\s"'`$\\]*$/.test(url) || url.length > 512) {
      // No cover: a download still under way belongs to the last track.
      artFetch.skip = artFetch.running
      artFetch.running = false
      artFile = ""
      return
    }
    var file = cacheDir + "/" + Qt.md5(url) + ".img"
    artFetch.target = file
    artFetch.forUrl = url
    artFetch.command = ["sh", "-c",
      'p="$2.$$.part"; mkdir -p "$1" && { [ -s "$2" ] || { curl -fsSL --proto =https --max-time 15 --max-filesize 10000000 -o "$p" "$3" && '
      + '{ ! command -v file >/dev/null 2>&1 || case "$(file -b --mime-type "$p")" in image/jpeg|image/png|image/webp|image/gif) true ;; *) false ;; esac; } && '
      + '{ { command -v magick >/dev/null 2>&1 && magick "$p[0]" -resize "640x640>" "$p.jpg" 2>/dev/null && mv "$p.jpg" "$2"; } || mv "$p" "$2"; }; }; }; '
      + 'rm -f "$p" "$p.jpg"; [ -s "$2" ] || exit 1; '
      + '(cd "$1" && ls -1t | tail -n +51 | xargs -r rm -f); '
      + 'command -v magick >/dev/null 2>&1 && magick "$2[0]" -resize 96x96! +dither -colors 24 -format %c histogram:info:- 2>/dev/null; exit 0',
      "sh", cacheDir, file, url]
    artColors = []
    rerun(artFetch)
  }

  Process {
    id: artFetch
    property bool skip: false
    property string target: ""
    property string forUrl: ""
    stdout: StdioCollector { waitForEnd: true; onStreamFinished: if (!artFetch.skip) root.parseHistogram(text, artFetch.target) }
    onExited: function(code) {
      if (skip) { skip = false; return }
      root.artFile = code === 0 ? target : ""
      root.artFileUrl = code === 0 ? forUrl : ""
      if (code !== 0 && root.pendingCoverFlip) {
        root.pendingCoverFlip = false
        if (!coverFlip.running) root.shownCover = root.coverSource
      }
    }
  }

  // The cover's colors with how much of it each covers, from ImageMagick.
  // Its sampler keeps small color areas apart (pale yellow lettering next to
  // a pink face) where ColorQuantizer, which splits the image into equal
  // buckets, spends most of them on a black background and blends the rest.
  property var artColors: []   // [{ c: color, n: pixel count }]

  function parseHistogram(text, forFile) {
    if (forFile !== artFetch.target) return
    var out = [], lines = String(text || "").split("\n")
    for (var i = 0; i < lines.length && out.length < 64; i++) {
      var m = /^\s*(\d+):.*?#([0-9A-Fa-f]{6})\b/.exec(lines[i])
      if (m) out.push({ c: Qt.color("#" + m[2]), n: Number(m[1]) })
    }
    artColors = out
  }

  // Colors to theme from: ImageMagick's when available, else ColorQuantizer's.
  readonly property var swatches: {
    if (artColors.length > 0) return artColors.map(function(x) { return x.c })
    return quantizer.colors || []
  }

  ColorQuantizer {
    id: quantizer
    source: root.artFile !== "" ? "file://" + root.artFile : ""
    depth: 5
    rescaleSize: 64
  }

  function isWarm(h) { return h >= 0.02 && h <= 0.16 }
  // Browns, tans, skin and sepia: warm hues that are dark or dull. They make
  // poor accents and turn backgrounds brown.
  function isMuddy(c) {
    return isWarm(c.hslHue) && (c.hslSaturation < 0.5 || (c.hslLightness < 0.45 && c.hslSaturation < 0.75))
  }
  // How good a color is as an accent: saturated, mid-light, not muddy, with
  // a slight preference for cooler colors over bright warm ones.
  function accentScore(c) {
    if (!c || c.hslHue < 0 || c.hslSaturation < 0.15 || c.hslLightness < 0.18 || c.hslLightness > 0.9) return 0
    var v = c.hslSaturation * (1 - Math.abs(c.hslLightness - 0.55) * 1.6)
    if (isMuddy(c)) v *= 0.3
    else if (c.hslHue <= 0.16 || c.hslHue >= 0.97) v *= 0.85
    return v
  }
  function distinctFrom(a, b) {
    if (hueGap(a.hslHue, b.hslHue) >= 0.11) return true
    return Math.abs(a.hslLightness - b.hslLightness) >= 0.22 && Math.abs(a.hslSaturation - b.hslSaturation) >= 0.3
  }
  function hueGap(a, b) {
    var d = Math.abs(a - b)
    return Math.min(d, 1 - d)
  }

  // How much of the cover is about this color (1 when areas aren't known).
  function coverShare(c) {
    if (artColors.length === 0) return 1
    var near = 0, total = 0
    for (var i = 0; i < artColors.length; i++) {
      var o = artColors[i]
      total += o.n
      if (o.c.hslHue >= 0 && hueGap(o.c.hslHue, c.hslHue) <= 0.05
          && Math.abs(o.c.hslLightness - c.hslLightness) <= 0.2) near += o.n
    }
    return total > 0 ? near / total : 1
  }

  // Two accents from the cover: the best-scoring color, and the best one
  // whose hue is clearly different (about 40 degrees or more).
  readonly property var palette: {
    var cs = swatches
    var picks = []
    for (var i = 0; i < cs.length; i++) if (accentScore(cs[i]) >= 0.08) picks.push(cs[i])
    if (picks.length === 0) return null
    picks.sort(function(x, y) { return accentScore(y) - accentScore(x) })
    var first = picks[0], second = null, third = null
    for (var k = 1; k < picks.length; k++) {
      if (hueGap(picks[k].hslHue, first.hslHue) >= 0.11) { second = picks[k]; break }
    }
    // A third accent: different in hue from both, or clearly paler or deeper
    // than them (light pink next to red, say). It has to be a real part of
    // the cover: where two colors meet, the resized image has a fringe of
    // their blend (purple between red and blue), which is no color of the
    // cover's. Without one the third accent is a neutral grey.
    for (var m = 1; m < picks.length; m++) {
      var c = picks[m]
      if (c === second || isMuddy(c) || coverShare(c) < 0.02) continue
      if (distinctFrom(c, first) && (!second || distinctFrom(c, second))) { third = c; break }
    }
    return {
      h1: first.hslHue, s1: first.hslSaturation, l1: first.hslLightness, muddy1: isMuddy(first),
      h2: second ? second.hslHue : first.hslHue,
      s2: second ? second.hslSaturation : first.hslSaturation,
      l2: second ? second.hslLightness : first.hslLightness,
      distinct: second !== null && !isMuddy(second),
      h3: third ? third.hslHue : -1, s3: third ? third.hslSaturation : 0, l3: third ? third.hslLightness : 0
    }
  }
  // Black-and-white covers: no usable hue, so the theme is grey, following
  // the cover's own darks and lights instead of the Omarchy theme.
  // Share of the cover's sampled colors that are grey. The sampler splits
  // the image into equal-sized buckets, so this tracks how much of the cover
  // has no color.
  // How colorful a color looks. HSL saturation alone calls near-black
  // pixels with a faint cast "fully saturated"; chroma doesn't.
  function chroma(c) { return c.hslSaturation * (1 - Math.abs(2 * c.hslLightness - 1)) }
  readonly property real greyShare: {
    // By area when pixel counts are known.
    if (artColors.length > 0) {
      var g = 0, total = 0
      for (var k = 0; k < artColors.length; k++) {
        total += artColors[k].n
        if (chroma(artColors[k].c) < 0.08) g += artColors[k].n
      }
      return total > 0 ? g / total : 0
    }
    var cs = quantizer.colors || [], grey = 0
    for (var i = 0; i < cs.length; i++) if (cs[i] && chroma(cs[i]) < 0.08) grey++
    return cs.length > 0 ? grey / cs.length : 0
  }
  // On a mostly black-and-white cover, the most colorful bucket. Small
  // color areas get averaged with their surroundings when sampled, so only
  // its hue is kept and shown at full strength.
  readonly property var spotColor: spotColors.length > 0 ? spotColors[0] : null
  readonly property var spotColor2: spotColors.length > 1 ? spotColors[1] : null
  // On a mostly black-and-white cover, its colorful areas, best first: how
  // colorful each is, weighted by how much of the cover it covers when that
  // is known. The second has a clearly different hue (pink next to yellow).
  readonly property var spotColors: {
    var cand = []
    var list = artColors.length > 0 ? artColors : (quantizer.colors || []).map(function(c) { return { c: c, n: 1 } })
    for (var i = 0; i < list.length; i++) {
      var c = list[i].c
      if (!c || c.hslHue < 0 || c.hslLightness < 0.15 || c.hslLightness > 0.9 || chroma(c) < 0.12) continue
      cand.push({ c: c, score: chroma(c) * Math.sqrt(list[i].n) })
    }
    cand.sort(function(x, y) { return y.score - x.score })
    var out = []
    for (var k = 0; k < cand.length && out.length < 2; k++) {
      if (out.length === 0 || hueGap(cand[k].c.hslHue, out[0].hslHue) >= 0.08) out.push(cand[k].c)
    }
    return out
  }
  readonly property bool spotCover: greyShare >= 0.7 && spotColor !== null
  readonly property var mono: {
    if (!byAlbum || artFile === "" || (palette !== null && greyShare < 0.7)) return null
    var cs = swatches
    var ls = []
    for (var i = 0; i < cs.length; i++) if (cs[i]) ls.push(cs[i])
    if (ls.length === 0) return null
    ls.sort(function(a, b) { return a.hslLightness - b.hslLightness })
    var lo = ls[0], md = ls[Math.floor(ls.length / 2)], hi = ls[ls.length - 1]
    // Keep the tint of the light and mid tones (cream, ivory, bone...);
    // a truly neutral cover has none and stays white.
    function tint(c) { return c.hslHue < 0 ? { h: 0, s: 0 } : { h: c.hslHue, s: Math.min(c.hslSaturation, 0.45) } }
    return {
      dark: lo.hslLightness, mid: md.hslLightness, light: hi.hslLightness,
      lightTint: tint(hi), midTint: tint(md)
    }
  }
  readonly property bool themed: byAlbum && artFile !== "" && (palette !== null || mono !== null)

  // Colors by album or by theme: the dropdown (and the bar's visualizer) take
  // their colors from the cover, or with "theme" from the Omarchy theme alone.
  // C or the footer's palette button switches, and the choice is kept in
  // <stateDir>/colors. "colors": "theme" on the widget's shell.json entry
  // sets where it starts.
  property string colorMode: String(setting("colors", "album")) === "theme" ? "theme" : "album"
  readonly property bool byAlbum: colorMode !== "theme"
  function toggleColorMode() {
    colorMode = byAlbum ? "theme" : "album"
    Quickshell.execDetached(["sh", "-c", 'mkdir -p "$1" && printf "%s" "$2" > "$1/colors"', "sh", stateDir, colorMode])
  }
  FileView {
    id: colorFile
    path: root.stateDir + "/colors"
    printErrors: false
    watchChanges: true
    onFileChanged: reload()
    onLoaded: {
      var v = String(text()).trim()
      if (v === "theme" || v === "album") root.colorMode = v
    }
  }
  function clamp01(v, lo, hi) { return Math.max(lo, Math.min(v, hi)) }
  function clampSat(v, lo, hi) { return Math.max(lo, Math.min(v, hi)) }
  // An accent that stays true to the cover: its own saturation with only a
  // slight lift (muted art stays muted), and its own lightness, moved only
  // as far as needed to read on the dark background (see ink() for the light one).
  function trueAccent(h, sat, light) {
    return Qt.hsla(h, Math.max(0.2, Math.min(sat * 1.15, 0.85)),
      Math.max(isWarm(h) ? 0.66 : 0.62, Math.min(light, 0.82)), 1)
  }
  // Background tint follows how colorful the cover is.
  function bgSat(h, sat, cap) { return isWarm(h) ? Math.min(0.12, sat * 0.3) : Math.min(cap, sat * 0.6) }

  // The dark set (see the theme* colors below for which set shows).
  // Backgrounds stay dark and only lightly tinted; warm hues least of all,
  // so they read as near-black rather than brown.
  readonly property color darkTop: mono ? Qt.hsla(0, 0, clamp01(mono.dark * 0.6 + 0.10, 0.08, 0.22), 1)
    : themed ? Qt.hsla(palette.h1, bgSat(palette.h1, palette.s1, 0.35), 0.16, 1) : plainBg
  readonly property color darkMid: mono ? Qt.hsla(0, 0, clamp01(mono.dark * 0.5 + 0.06, 0.06, 0.16), 1)
    : themed ? Qt.hsla(palette.h1, bgSat(palette.h1, palette.s1, 0.25), 0.11, 1) : plainBg
  readonly property color darkBottom: mono ? Qt.hsla(0, 0, clamp01(mono.dark * 0.4 + 0.04, 0.04, 0.12), 1)
    : themed ? Qt.hsla(palette.h2, bgSat(palette.h2, palette.s2, 0.32), 0.09, 1) : plainBg
  // With no art (or colors by theme): the theme's popup color as it is, flat,
  // so the dropdown matches the shell's other bar dropdowns.
  readonly property color plainBg: {
    var c = Commons.Color.popups.background
    return Qt.rgba(c.r, c.g, c.b, 1)
  }
  // With no cover, on the dark set: the theme's own popup text and accent.
  // Only ones too dark to read there are replaced (a light popup text on a
  // theme whose popups are dark anyway shouldn't happen, but themes vary).
  readonly property color darkPlainFg: {
    var t = Commons.Color.popups.text
    return t.hslLightness >= 0.6 ? t : Qt.hsla(0, 0, 0.93, 1)
  }
  readonly property color darkPlainAccent: {
    var a = Commons.Color.accent
    return a.hslLightness >= 0.35 ? a : Qt.hsla(Math.max(0, a.hslHue), a.hslSaturation, 0.66, 1)
  }
  // A cover that is all sepia gets a soft champagne accent instead of tan.
  readonly property color darkAccent: mono ? Qt.hsla(mono.lightTint.h, mono.lightTint.s, clamp01(mono.light, 0.78, 0.92), 1)
    : !themed ? darkPlainAccent
    : palette.muddy1 ? Qt.hsla(palette.h1, 0.35, 0.80, 1)
    : trueAccent(palette.h1, palette.s1, palette.l1)
  readonly property color darkAccent2: mono ? Qt.hsla(mono.midTint.h, mono.midTint.s, clamp01(mono.mid + 0.3, 0.6, 0.85), 1)
    : !themed ? darkPlainAccent
    : palette.distinct ? trueAccent(palette.h2, palette.s2, Math.max(palette.l2, 0.68))
    : Qt.hsla((palette.h1 + 0.06) % 1, palette.muddy1 ? 0.18 : clampSat(palette.s1 * 0.8, 0.15, 0.7), palette.muddy1 ? 0.88 : 0.82, 1)
  // Third accent, for the volume bar. Pale picks stay pastel. A cover with
  // no third color gets a neutral grey (light here, dark on the light set)
  // rather than a guess.
  readonly property color darkAccent3: mono && spotCover && spotColor2
    ? trueAccent(spotColor2.hslHue, spotColor2.hslSaturation, Math.max(spotColor2.hslLightness, 0.6))
    : !mono && themed && palette.h3 >= 0
    ? (palette.s3 < 0.5
        ? Qt.hsla(palette.h3, clampSat(palette.s3 * 1.6, 0.35, 0.6), clamp01(palette.l3 + 0.08, 0.74, 0.84), 1)
        : trueAccent(palette.h3, palette.s3, Math.max(palette.l3, 0.7)))
    : !mono && themed ? Qt.hsla(0, 0, 0.78, 1)
    : darkAccent2

  // The playbar's color: the spot color on mostly black-and-white covers,
  // otherwise the main accent.
  // Kept true to the cover: a pale spot stays pale.
  readonly property color darkSpot: mono && spotCover
    ? trueAccent(spotColor.hslHue, spotColor.hslSaturation, Math.max(spotColor.hslLightness, 0.6))
    : darkAccent
  readonly property color darkFg: mono ? Qt.hsla(0, 0, 0.93, 1)
    : themed ? Qt.hsla(palette.h1, 0.12, 0.93, 1) : darkPlainFg

  // ---- the colors the dropdown uses ---------------------------------------
  //
  // The dropdown follows the theme. On a dark theme it is the dark set above.
  // On a light theme it goes light: the same tints on paper, dark text, and
  // the accents deepened to read there. With no cover it is the theme's own
  // popup colors.
  readonly property bool lightUi: Commons.Color.popups.background.hslLightness > 0.55
  function paper(c, l) {
    if (!themed) return Commons.Color.popups.background
    return Qt.hsla(Math.max(0, c.hslHue), Math.min(0.6, c.hslSaturation * 1.6), l, 1)
  }
  function ink(c) { return c.hslLightness <= 0.42 ? c : Qt.hsla(Math.max(0, c.hslHue), c.hslSaturation, 0.42, 1) }
  // Text and accent that owe nothing to the cover.
  readonly property color plainFg: {
    if (!lightUi) return darkPlainFg
    var t = Commons.Color.popups.text
    return t.hslLightness <= 0.45 ? t : Qt.hsla(0, 0, 0.15, 1)
  }
  readonly property color plainAccent: {
    if (!lightUi) return darkPlainAccent
    var a = Commons.Color.accent
    return a.hslLightness <= 0.6 ? a : ink(a)
  }
  readonly property color themeTop: lightUi ? paper(darkTop, 0.955) : darkTop
  readonly property color themeMid: lightUi ? paper(darkMid, 0.93) : darkMid
  readonly property color themeBottom: lightUi ? paper(darkBottom, 0.90) : darkBottom
  readonly property color themeAccent: !lightUi ? darkAccent : themed ? ink(darkAccent) : plainAccent
  readonly property color themeAccent2: !lightUi ? darkAccent2 : themed ? ink(darkAccent2) : plainAccent
  readonly property color themeAccent3: !lightUi ? darkAccent3 : themed ? ink(darkAccent3) : plainAccent
  readonly property color themeSpot: !lightUi ? darkSpot : themed ? ink(darkSpot) : plainAccent
  readonly property color themeFg: !lightUi ? darkFg : !themed ? plainFg
    : Qt.hsla(Math.max(0, darkFg.hslHue), darkFg.hslSaturation > 0.02 ? 0.3 : 0, 0.14, 1)

  // ---- dropdown ----------------------------------------------------------

  component Label: Text {
    textFormat: Text.PlainText
    color: root.themeFg
    Behavior on color { ColorAnimation { duration: Style.duration(250) } }
    font.family: root.bar ? root.bar.fontFamily : Style.font.family
    elide: Text.ElideRight
  }

  // A single-line label that elides normally and smoothly scrolls in a loop
  // when selected and wider than its box.
  component ScrollLabel: Item {
    id: sl
    property string text: ""
    property color color: root.themeFg
    property alias font: idle.font
    property bool active: false
    readonly property real gap: Style.space(36)
    readonly property real span: lead.implicitWidth + gap
    readonly property bool needsScroll: sl.width > 0 && lead.implicitWidth > sl.width + 0.5
    readonly property bool wantsScroll: active && needsScroll && visible && root.popupOpen && !Style.reduceMotion
    property bool scrolling: false
    property real offset: 0

    implicitWidth: lead.implicitWidth
    implicitHeight: idle.implicitHeight
    clip: true

    onWantsScrollChanged: {
      if (wantsScroll) dwell.restart()
      else stopScroll()
    }
    onSpanChanged: {
      if (scrolling && wantsScroll) {
        marquee.stop()
        offset = 0
        marquee.restart()
      }
    }
    onTextChanged: {
      if (scrolling || dwell.running) {
        stopScroll()
        if (wantsScroll) dwell.restart()
      }
    }
    Component.onCompleted: if (wantsScroll) dwell.restart()
    Component.onDestruction: stopScroll()

    function stopScroll() {
      dwell.stop()
      marquee.stop()
      scrolling = false
      offset = 0
    }

    Timer {
      id: dwell
      interval: 400
      onTriggered: {
        if (sl.wantsScroll) {
          sl.offset = 0
          sl.scrolling = true
          marquee.restart()
        }
      }
    }

    SequentialAnimation {
      id: marquee
      loops: Animation.Infinite
      NumberAnimation {
        target: sl
        property: "offset"
        from: 0
        to: sl.span
        duration: Math.max(1500, Math.round(sl.span * 22))
        easing.type: Easing.Linear
      }
      ScriptAction { script: sl.offset = 0 }
      PauseAnimation { duration: 900 }
    }

    Label {
      id: idle
      width: sl.width
      anchors.verticalCenter: parent.verticalCenter
      visible: !sl.scrolling
      text: sl.text
      color: sl.color
    }

    Row {
      id: strip
      LayoutMirroring.enabled: false
      anchors.verticalCenter: parent.verticalCenter
      visible: sl.scrolling
      x: -sl.offset
      spacing: sl.gap

      Label {
        id: lead
        elide: Text.ElideNone
        text: sl.text
        font: idle.font
        color: sl.color
      }
      Label {
        elide: Text.ElideNone
        text: sl.text
        font: idle.font
        color: sl.color
      }
    }
  }

  component LyricText: Label {
    horizontalAlignment: Text.AlignHCenter
    verticalAlignment: Text.AlignVCenter
    wrapMode: Text.WordWrap
    maximumLineCount: 2
    font.pixelSize: Style.font.body
    font.italic: true
    // Lyrics are never colored: always the plain text color.
    color: root.themeFg
  }

  // The main view's lyric line slides in a two-line slot, but the text keeps
  // its own height: a fixed height makes Text drop a second line that doesn't
  // fit to the pixel, so long lines were cut to one. maximumLineCount limits it.
  component LyricSlot: Item {
    property alias text: slotText.text
    LyricText {
      id: slotText
      width: parent.width
      anchors.verticalCenter: parent.verticalCenter
    }
  }

  // One key on the cheatsheet.
  component KeyCap: Rectangle {
    property alias text: capText.text
    height: capText.implicitHeight + Style.space(2)
    width: Math.max(height, capText.implicitWidth + Style.space(7))
    radius: Style.space(3)
    color: Qt.rgba(root.themeFg.r, root.themeFg.g, root.themeFg.b, 0.08)
    border.width: 1
    border.color: Qt.rgba(root.themeFg.r, root.themeFg.g, root.themeFg.b, 0.22)

    Label {
      id: capText
      anchors.centerIn: parent
      font.pixelSize: Style.font.caption
      font.bold: true
    }
  }

  // The source picker: one chip per source, the picked one with its name,
  // the rest just their icon (named in their tooltip) so any number fit.
  // The shell's Button takes its hover and selected colors from the theme's
  // [controls] tokens: the theme's own text color, which suits the theme's
  // popups but not a cover's colors. The dropdown's buttons take theirs
  // from its own text color instead, at the theme's strengths.
  component DropButton: Button {
    property bool lit: false   // selected, in the dropdown's colors
    foreground: root.themeFg
    accent: root.themeAccent
    color: hot ? root.fgFill(Style.hoverFillAlpha) : lit ? root.fgFill(Style.selectedFillAlpha) : background
  }
  function fgFill(alpha) { return Qt.rgba(themeFg.r, themeFg.g, themeFg.b, alpha) }

  // Tiny 3-bar live equalizer for the playing track in tracklists and the queue.
  component MiniEq: Item {
    id: eq
    property color barColor: root.themeAccent
    property real barHeight: Style.space(10)
    implicitWidth: Style.space(10)
    implicitHeight: barHeight

    Row {
      anchors.centerIn: parent
      spacing: Math.max(1, Math.round(Style.space(1.5)))
      Repeater {
        model: 3
        Item {
          required property int index
          width: Math.max(2, Math.round(Style.space(2)))
          height: eq.barHeight
          Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            radius: width / 2
            color: eq.barColor
            readonly property real lvl: (root.isPlaying && !Style.reduceMotion)
              ? root.barLevel(index * 2)
              : (index === 1 ? 0.65 : 0.35)
            height: Math.max(Math.max(2, Math.round(eq.barHeight * 0.22)), Math.round(eq.barHeight * (0.24 + lvl * 0.76)))
            Behavior on height {
              NumberAnimation { duration: Style.duration(root.barAnimMs); easing.type: Easing.OutCubic }
            }
          }
        }
      }
    }
  }

  // What to do about a source that isn't ready: set up or sign in to
  // Spotify right here, or sign in to another service from cliamp.
  component SetupCard: Column {
    id: card
    property string source: ""
    readonly property string need: root.setupNeed(source)
    readonly property bool spotify: source === "spotify"
    readonly property string phase: spotify ? root.setupState : ""
    readonly property bool shown: need !== "" || (spotify && phase !== "" && phase !== "done")
    visible: shown
    spacing: Style.space(8)

    Label {
      width: card.width
      horizontalAlignment: Text.AlignHCenter
      wrapMode: Text.WordWrap
      elide: Text.ElideNone
      font.pixelSize: Style.font.bodySmall
      text: !card.spotify ? "cliamp isn't signed in to " + root.sourceName(card.source) + ".\nChoose it in cliamp and press Enter to sign in."
        : card.phase === "working" ? "Getting cliamp ready…"
        : card.phase === "waiting" ? "Finish signing in on the Spotify page that opened in your browser."
        : card.phase === "manual" ? "Spotify is turned on in cliamp. To sign in, restart cliamp, choose Spotify there and press Enter."
        : card.phase === "failed" ? "That didn't work. Try again, or sign in from cliamp."
        : card.need === "add" ? "Spotify isn't set up yet.\nIt needs a Spotify Premium account."
        : "cliamp isn't signed in to Spotify."
    }
    DropButton {
      anchors.horizontalCenter: parent.horizontalCenter
      visible: card.phase !== "working"
      bordered: true
      fontSize: Style.font.bodySmall
      text: !card.spotify || card.phase === "manual" ? "Open cliamp"
        : card.phase === "waiting" ? "Open the page again"
        : card.phase === "failed" ? "Try again"
        : card.need === "add" ? "Set up Spotify" : "Sign in to Spotify"
      onClicked: {
        if (!card.spotify || card.phase === "manual") root.openCliamp()
        else if (card.phase === "waiting") root.openSignInPage()
        else root.startSpotifySetup()
      }
    }
    Label {
      width: card.width
      horizontalAlignment: Text.AlignHCenter
      wrapMode: Text.WordWrap
      elide: Text.ElideNone
      visible: card.spotify && (card.phase === "" || card.phase === "failed")
      font.pixelSize: Style.font.caption
      opacity: 0.6
      text: "This restarts cliamp: the music stops and the queue is cleared."
    }
  }

  // Floating source switcher & inline source manager, anchored below the
  // browse header pill. In switch mode it lists every visible source with
  // its full name, shortcut number and playing indicator; in manage mode
  // (Ctrl+E or "Manage sources") it lets you hide/show and reorder sources.
  component SourcePopover: Item {
    id: spop
    property bool open: false
    property real shown: open ? 1 : 0
    Behavior on shown {
      NumberAnimation {
        duration: Style.duration(spop.open ? 160 : 120)
        easing.type: Easing.OutCubic
      }
    }
    visible: shown > 0

    // Dim scrim over the browse content behind the popover; clicking it closes.
    Rectangle {
      anchors.fill: parent
      radius: Style.space(4)
      color: Qt.rgba(root.themeBottom.r, root.themeBottom.g, root.themeBottom.b, 0.65)
      opacity: spop.shown
      MouseArea {
        anchors.fill: parent
        onClicked: root.closeSourcePopover()
      }
    }

    // The popover card itself, growing from top-left under the header pill.
    Rectangle {
      id: spopCard
      anchors.left: parent.left
      anchors.right: parent.right
      anchors.top: parent.top
      height: Math.min(parent.height - Style.space(6), spopCol.implicitHeight + Style.space(12))
      radius: Style.space(6)
      color: root.themeTop
      border.width: 1
      border.color: Qt.rgba(root.themeAccent.r, root.themeAccent.g, root.themeAccent.b, 0.35)
      opacity: spop.shown
      scale: 0.96 + 0.04 * spop.shown
      transformOrigin: Item.TopLeft
      clip: true

      // Swallow clicks inside the card so they don't hit the scrim.
      MouseArea { anchors.fill: parent }

      Column {
        id: spopCol
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Style.space(6)
        spacing: Style.space(4)

        // Manage-mode header bar
        Item {
          width: parent.width
          height: visible ? Math.max(manageTitle.implicitHeight, manageDone.implicitHeight) : 0
          visible: root.sourcesEditing

          Label {
            id: manageTitle
            anchors.left: parent.left
            anchors.leftMargin: Style.space(4)
            anchors.verticalCenter: parent.verticalCenter
            text: "Manage sources"
            font.pixelSize: Style.font.caption
            font.bold: true
            font.capitalization: Font.AllUppercase
            font.letterSpacing: 1.2
            color: root.themed ? root.themeAccent2 : root.themeFg
            opacity: 0.85
          }
          DropButton {
            id: manageDone
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            iconText: String.fromCodePoint(0xF012C)
            text: "Done"
            tooltipText: "Done (Esc)"
            fontSize: Style.font.caption
            iconSize: Style.font.bodySmall
            horizontalPadding: Style.space(6)
            verticalPadding: Style.space(2)
            bordered: true
            lit: true
            onClicked: root.doneEditingSources()
          }
        }

        // Source list (scrollable when many sources exist)
        Flickable {
          id: spopFlick
          width: parent.width
          height: Math.min(spopListCol.implicitHeight, spop.height - Style.space(76))
          contentHeight: spopListCol.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          interactive: contentHeight > height

          Column {
            id: spopListCol
            width: spopFlick.width
            spacing: Style.space(2)

            // ---- Switch mode: visible sources ----
            Repeater {
              model: !root.sourcesEditing ? root.shownSources : []

              Item {
                id: srow
                required property var modelData
                required property int index
                readonly property bool isCurrent: modelData.key === root.pickedSource
                readonly property bool isPlaying: modelData.key === root.playingSource && root.hasTrack
                readonly property bool picked: root.sourcePopoverCursor === index
                readonly property int num: index < 9 ? index + 1 : 0
                width: spopListCol.width
                height: Style.space(28)

                HoverHandler { id: srowHover }
                Rectangle {
                  anchors.fill: parent
                  radius: Style.space(4)
                  color: root.themeAccent
                  opacity: srow.picked ? 0.22 : srow.isCurrent ? 0.14 : (srowHover.hovered ? 0.10 : 0)
                }

                Label {
                  id: srowIcon
                  anchors.left: parent.left
                  anchors.leftMargin: Style.space(8)
                  anchors.verticalCenter: parent.verticalCenter
                  text: root.sourceIcon(srow.modelData.key)
                  font.pixelSize: Style.font.body
                  color: srow.isCurrent ? root.themeAccent : root.themeFg
                }

                Label {
                  anchors.left: srowIcon.right
                  anchors.leftMargin: Style.space(8)
                  anchors.right: srowRight.left
                  anchors.rightMargin: Style.space(6)
                  anchors.verticalCenter: parent.verticalCenter
                  text: srow.modelData.name
                  font.pixelSize: Style.font.bodySmall
                  font.bold: srow.isCurrent
                  color: srow.isCurrent ? root.themeAccent : root.themeFg
                }

                Row {
                  id: srowRight
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(8)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(6)

                  Label {
                    visible: srow.isPlaying
                    anchors.verticalCenter: parent.verticalCenter
                    text: "●"
                    font.pixelSize: Style.font.caption
                    color: root.themeAccent
                  }
                  Label {
                    visible: srow.num > 0
                    anchors.verticalCenter: parent.verticalCenter
                    text: String(srow.num)
                    font.pixelSize: Style.font.caption
                    opacity: 0.45
                  }
                }

                MouseArea {
                  anchors.fill: parent
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    root.pendingSourceNumber = 0
                    root.userPickedSource = true
                    root.pickedSource = srow.modelData.key
                    root.closeSourcePopover()
                  }
                }
              }
            }

            // ---- Manage mode: all sources (hide/show + reorder) ----
            Repeater {
              model: root.sourcesEditing ? root.sources : []

              Item {
                id: erow
                required property var modelData
                required property int index
                readonly property bool off: root.isHidden(modelData.key)
                readonly property bool picked: root.sourceEditCursor === index
                width: spopListCol.width
                height: Style.space(28)

                HoverHandler { id: erowHover }
                Rectangle {
                  anchors.fill: parent
                  radius: Style.space(4)
                  color: root.themeAccent
                  opacity: erow.picked ? 0.22 : (erowHover.hovered ? 0.10 : 0)
                }

                // Toggle visibility
                MouseArea {
                  anchors.left: parent.left
                  anchors.right: erowMove.left
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  cursorShape: Qt.PointingHandCursor
                  onClicked: {
                    root.sourceEditCursor = erow.index
                    root.toggleHidden(erow.modelData.key)
                  }
                }

                Label {
                  id: erowEye
                  anchors.left: parent.left
                  anchors.leftMargin: Style.space(8)
                  anchors.verticalCenter: parent.verticalCenter
                  text: String.fromCodePoint(erow.off ? 0xF0209 : 0xF0208)
                  font.pixelSize: Style.font.bodySmall
                  color: erow.off ? root.themeFg : root.themeAccent
                  opacity: erow.off ? 0.35 : 0.9
                }

                Label {
                  id: erowIcon
                  anchors.left: erowEye.right
                  anchors.leftMargin: Style.space(8)
                  anchors.verticalCenter: parent.verticalCenter
                  text: root.sourceIcon(erow.modelData.key)
                  font.pixelSize: Style.font.body
                  opacity: erow.off ? 0.4 : 1
                }

                Label {
                  anchors.left: erowIcon.right
                  anchors.leftMargin: Style.space(6)
                  anchors.right: erowMove.left
                  anchors.rightMargin: Style.space(4)
                  anchors.verticalCenter: parent.verticalCenter
                  text: erow.modelData.name
                  font.pixelSize: Style.font.bodySmall
                  opacity: erow.off ? 0.4 : 1
                }

                // Reorder up / down
                Row {
                  id: erowMove
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(4)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(2)

                  DropButton {
                    iconText: "󰁝"
                    iconSize: Style.font.bodySmall
                    horizontalPadding: Style.space(4)
                    verticalPadding: Style.space(2)
                    tooltipText: "Move up (Shift+↑)"
                    enabled: erow.index > 0
                    opacity: enabled ? 0.75 : 0.2
                    onClicked: root.moveSource(erow.index, erow.index - 1)
                  }
                  DropButton {
                    iconText: "󰁅"
                    iconSize: Style.font.bodySmall
                    horizontalPadding: Style.space(4)
                    verticalPadding: Style.space(2)
                    tooltipText: "Move down (Shift+↓)"
                    enabled: erow.index < root.sources.length - 1
                    opacity: enabled ? 0.75 : 0.2
                    onClicked: root.moveSource(erow.index, erow.index + 1)
                  }
                }
              }
            }
          }
        }

        // Divider + Manage footer (in switch mode)
        Rectangle {
          width: parent.width
          height: 1
          visible: !root.sourcesEditing
          color: Qt.rgba(root.themeFg.r, root.themeFg.g, root.themeFg.b, 0.12)
        }

        Item {
          width: parent.width
          height: Style.space(26)
          visible: !root.sourcesEditing

          HoverHandler { id: manageFootHover }
          Rectangle {
            anchors.fill: parent
            radius: Style.space(4)
            color: root.themeAccent
            opacity: manageFootHover.hovered ? 0.12 : 0
          }
          Label {
            id: manageFootIcon
            anchors.left: parent.left
            anchors.leftMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            text: String.fromCodePoint(0xF062E)
            font.pixelSize: Style.font.bodySmall
            opacity: 0.7
          }
          Label {
            anchors.left: manageFootIcon.right
            anchors.leftMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            text: "Manage sources"
            font.pixelSize: Style.font.caption
            opacity: 0.75
          }
          Label {
            anchors.right: parent.right
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            text: "Ctrl+E"
            font.pixelSize: Style.font.caption
            opacity: 0.4
          }
          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: root.openSourcePopover(true)
          }
        }

        Label {
          width: parent.width
          visible: root.sourcesEditing
          horizontalAlignment: Text.AlignHCenter
          font.pixelSize: Style.font.caption
          opacity: 0.55
          text: "Click to hide · ↑↓ or Shift+↑↓ to reorder"
        }
      }
    }
  }

  // Subscribe to (or unsubscribe from) the podcast whose page is open.
  component SubscribeButton: DropButton {
    property string feed: ""
    readonly property bool isOn: root.isSubscribed(feed)
    visible: feed !== ""
    iconText: String.fromCodePoint(isOn ? 0xF012C : 0xF0415)
    text: isOn ? "Subscribed" : "Subscribe"
    tooltipText: (isOn ? "Unsubscribe" : "Subscribe") + " (Ctrl+S)"
    fontSize: Style.font.caption
    iconSize: Style.font.body
    horizontalPadding: Style.space(7)
    verticalPadding: Style.space(2)
    bordered: true
    lit: isOn
    foreground: root.themeFg
    accent: root.themeAccent
    onClicked: root.toggleSubscribe(feed)
  }

  // The same, icon only, for a show's row in a list (search results, Shows).
  component SubToggle: DropButton {
    property string feed: ""
    readonly property bool isOn: root.isSubscribed(feed)
    visible: feed !== ""
    iconText: String.fromCodePoint(isOn ? 0xF012C : 0xF0415)
    tooltipText: isOn ? "Subscribed: click to unsubscribe" : "Subscribe"
    iconSize: Style.font.body
    horizontalPadding: Style.space(4)
    verticalPadding: Style.space(2)
    lit: isOn
    opacity: isOn || hot ? 1 : 0.6
    foreground: root.themeFg
    accent: root.themeAccent
    onClicked: root.toggleSubscribe(feed)
  }

  // A radio station's favorite star (filled when it is one).
  component StarToggle: DropButton {
    property bool isOn: false
    iconText: String.fromCodePoint(isOn ? 0xF04CE : 0xF04D2)
    tooltipText: isOn ? "Favorite: click to remove (Ctrl+S)" : "Add to favorites (Ctrl+S)"
    iconSize: Style.font.body
    horizontalPadding: Style.space(4)
    verticalPadding: Style.space(2)
    lit: isOn
    opacity: isOn || hot ? 1 : 0.6
    foreground: root.themeFg
    accent: root.themeAccent
  }

  // Add a track to the queue without playing it (Shift+Enter on its row).
  // It turns into a check for a moment once the track is in.
  component QueueAdd: DropButton {
    property var track: null
    readonly property bool done: !!track && root.queuedPath !== "" && root.queuedPath === track.path
    iconText: String.fromCodePoint(done ? 0xF012C : 0xF0412)
    tooltipText: "Add to queue (Shift+Enter)"
    iconSize: Style.font.body
    horizontalPadding: Style.space(4)
    verticalPadding: Style.space(1)
    lit: done
    opacity: done || hot ? 1 : 0.6
    foreground: root.themeFg
    accent: root.themeAccent
    onClicked: root.addToQueue(track)
  }

  // A track in the queue or a playlist: number (▶ when playing), title and
  // artist, and the length. In the queue, hovering (or the keyboard row)
  // swaps the length for move up / move down / remove; in a playlist, for
  // add to queue.
  component SheetTrackRow: Item {
    id: str
    property var track: ({})
    property string number: ""
    property string note: ""        // goes before the artist ("Up next")
    property bool current: false
    property bool cursor: false
    property bool queueTools: false
    property bool canMove: true       // with queueTools: move up / down as well as remove
    property bool queueAdd: false
    property real numWidth: Style.space(22)
    // With a cover: it takes the number's place, the row is a little taller
    // for it, and an episode's date moves in front of its show's name.
    property bool showArt: false
    property string art: ""
    signal activated()
    signal removeRequested()
    signal moveRequested(int by)
    height: Math.max(strCol.implicitHeight, showArt ? strArt.height : 0) + Style.space(8)
    // A podcast episode: its date for a number, and whether it's been heard.
    readonly property bool isEpisode: root.episodeKey(track) !== ""
    readonly property string epState: isEpisode ? root.episodeState(track) : ""

    HoverHandler { id: strHover }

    Rectangle {
      anchors.fill: parent
      radius: Style.space(4)
      color: root.themeAccent
      opacity: str.cursor ? 0.22 : (str.current ? 0.16 : (strHover.hovered ? 0.08 : 0))
    }
    Item {
      id: strNum
      anchors.left: parent.left
      anchors.leftMargin: Style.space(4)
      anchors.verticalCenter: parent.verticalCenter
      width: str.numWidth
      height: Style.space(14)
      visible: !str.showArt

      Label {
        anchors.fill: parent
        verticalAlignment: Text.AlignVCenter
        visible: !(str.current && root.isPlaying)
        text: str.current ? "❚❚" : str.isEpisode ? root.episodeDay(str.track) : str.number
        font.pixelSize: Style.font.caption
        color: str.current ? root.themeAccent : root.themeFg
        opacity: str.current ? 1 : str.epState === "played" ? 0.3 : 0.5
      }
      MiniEq {
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        visible: str.current && root.isPlaying
        barColor: root.themeAccent
      }
    }
    Rectangle {
      id: strArt
      anchors.left: parent.left
      anchors.leftMargin: Style.space(4)
      anchors.verticalCenter: parent.verticalCenter
      visible: str.showArt
      width: Style.space(38)
      height: width
      color: root.fgFill(0.08)
      opacity: str.epState === "played" && !str.current ? 0.45 : 1

      Label {
        anchors.centerIn: parent
        visible: strArtImage.status !== Image.Ready
        text: root.sourceIcon("podcast")
        font.pixelSize: Math.round(parent.width * 0.45)
        opacity: 0.3
      }
      SizedImage {
        id: strArtImage
        anchors.fill: parent
        crop: true
        url: str.showArt ? str.art : ""
      }
      // Subtle 1px inner hairline on list art thumbnails.
      Rectangle {
        anchors.fill: parent
        color: "transparent"
        border.width: 1
        border.color: root.lightUi ? Qt.rgba(0, 0, 0, 0.10) : Qt.rgba(1, 1, 1, 0.12)
      }
      // The one playing.
      Rectangle {
        anchors.fill: parent
        visible: str.current
        color: Qt.rgba(0, 0, 0, 0.55)
        Label {
          anchors.centerIn: parent
          visible: !root.isPlaying
          text: "❚❚"
          font.pixelSize: Style.font.body
          color: "white"
        }
        MiniEq {
          anchors.centerIn: parent
          visible: root.isPlaying
          barColor: "white"
          barHeight: Style.space(13)
        }
      }
    }
    Column {
      id: strCol
      anchors.left: str.showArt ? strArt.right : strNum.right
      anchors.leftMargin: str.showArt ? Style.space(8) : 0
      anchors.right: strTail.left
      anchors.rightMargin: Style.space(6)
      anchors.verticalCenter: parent.verticalCenter
      opacity: str.epState === "played" && !str.current ? 0.45 : 1
      ScrollLabel {
        width: parent.width
        text: str.track.title || ""
        active: str.cursor || strHover.hovered
        font.pixelSize: Style.font.bodySmall
        font.bold: str.current
        color: str.current ? root.themeAccent : root.themeFg
      }
      Label {
        width: parent.width
        visible: text !== ""
        text: [str.showArt && str.isEpisode ? root.episodeDay(str.track) : "", str.note, str.track.artist || root.stationNote(str.track)]
          .filter(function(x) { return !!x }).join(" · ")
        font.pixelSize: Style.font.caption
        opacity: 0.55
      }
    }
    MouseArea {
      anchors.fill: parent
      cursorShape: Qt.PointingHandCursor
      onClicked: str.activated()
    }
    Row {
      id: strTail
      anchors.right: parent.right
      anchors.rightMargin: Style.space(4)
      anchors.verticalCenter: parent.verticalCenter
      spacing: Style.space(2)
      readonly property bool tools: str.queueTools && (strHover.hovered || str.cursor)
      readonly property bool adding: str.queueAdd && root.queueable(str.track) && (strHover.hovered || str.cursor || strAdd.done)

      QueueAdd {
        id: strAdd
        visible: strTail.adding
        anchors.verticalCenter: parent.verticalCenter
        track: str.track
      }
      Label {
        visible: !strTail.tools && !strTail.adding
        anchors.verticalCenter: parent.verticalCenter
        // An episode under way says what's left of it.
        text: str.epState === "started" ? root.episodeLeft(str.track)
          : str.track.duration > 0 ? root.clock(str.track.duration) : ""
        font.pixelSize: Style.font.caption
        color: str.epState === "started" ? root.themeAccent : root.themeFg
        opacity: str.epState === "started" ? 0.9 : str.epState === "played" ? 0.3 : 0.5
      }
      // Played (a check) or not: click to change it.
      Label {
        id: epMark
        visible: str.isEpisode && (str.epState === "played" || strHover.hovered || str.cursor)
        anchors.verticalCenter: parent.verticalCenter
        width: Style.space(18)
        horizontalAlignment: Text.AlignHCenter
        text: String.fromCodePoint(str.epState === "played" ? 0xF05E0 : 0xF0766)
        font.pixelSize: Style.font.body
        opacity: epMarkMouse.containsMouse ? 1 : str.epState === "played" ? 0.5 : 0.6
        MouseArea {
          id: epMarkMouse
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: root.toggleEpisode(str.track)
        }
      }
      Repeater {
        model: !strTail.tools ? [] : !str.canMove ? [{ icon: "󰅖", by: 0, tip: "Remove" }]
          : [{ icon: "󰁝", by: -1, tip: "Move up" }, { icon: "󰁅", by: 1, tip: "Move down" }, { icon: "󰅖", by: 0, tip: "Remove" }]
        Label {
          id: tool
          required property var modelData
          anchors.verticalCenter: parent.verticalCenter
          width: Style.space(18)
          horizontalAlignment: Text.AlignHCenter
          text: modelData.icon
          font.pixelSize: Style.font.body
          opacity: toolMouse.containsMouse ? 1 : 0.6
          MouseArea {
            id: toolMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: tool.modelData.by === 0 ? str.removeRequested() : str.moveRequested(tool.modelData.by)
          }
        }
      }
    }
  }

  // A KeyboardPanel rather than a PopupCard, so the search field can take
  // typing and Esc works.
  // The dropdown anchors to this fixed-width strip at the widget's left
  // edge, not the widget itself, whose width follows the song title. That
  // way it stays in one place from track to track.
  Item {
    id: popupAnchor
    x: 0
    width: Style.space(160)
    height: root.height
  }

  KeyboardPanel {
    id: popup
    anchorItem: popupAnchor
    bar: root.bar
    owner: root
    open: root.popupOpen
    focusTarget: escCatcher
    contentWidth: popup.fittedContentWidth(Style.space(300))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)
    // Always a bright accent: the cover's, or the theme's when there is no
    // art. A popups border set in shell.toml (often a neutral gray) would
    // otherwise win over both; its width still applies.
    borderSpec: ({
      color: root.themeAccent,
      widths: Border.surfaceSpec("popups", "border", root.themeAccent, Math.max(1, Style.space(2))).widths,
      gradient: ({ colors: [], angle: 0, enabled: false })
    })

    // Takes the keyboard whenever the search box doesn't (see handleKey).
    Item {
      id: escCatcher
      focus: true
      Keys.onPressed: function(event) { root.handleKey(event) }
      Keys.onReleased: function(event) { root.handleKeyRelease(event) }
    }

    // Album-tinted background, drawn under the content and out to the card's
    // border. With no cover colors it is the theme's popup color as a flat
    // fill (a one-color gradient renders a shade off), like the other dropdowns.
    Rectangle {
      id: cardBackdrop
      anchors.fill: parent
      anchors.margins: -popup.padding
      radius: Math.max(0, Style.cornerRadius - Style.space(2))
      clip: true
      color: root.themeTop
      Behavior on color { ColorAnimation { duration: Style.duration(250) } }
      gradient: root.themed ? coverGradient : null
      Gradient {
        id: coverGradient
        GradientStop { position: 0.0; color: root.themeTop; Behavior on color { ColorAnimation { duration: Style.duration(250) } } }
        GradientStop { position: 0.55; color: root.themeMid; Behavior on color { ColorAnimation { duration: Style.duration(250) } } }
        GradientStop { position: 1.0; color: root.themeBottom; Behavior on color { ColorAnimation { duration: Style.duration(250) } } }
      }

      // Soft blurred wash of the album art itself, blended over the gradient
      // for organic color blooms instead of flat horizontal bands.
      Image {
        id: backdropArt
        anchors.fill: parent
        fillMode: Image.PreserveAspectCrop
        source: root.popupOpen && root.themed && root.artUrl !== "" ? root.shownCover : ""
        sourceSize.width: 96
        sourceSize.height: 96
        asynchronous: true
        cache: true
        visible: false
      }
      Rectangle {
        id: backdropMask
        anchors.fill: parent
        radius: cardBackdrop.radius
        color: "white"
        layer.enabled: true
        visible: false
      }
      MultiEffect {
        anchors.fill: parent
        source: backdropArt
        autoPaddingEnabled: false
        blurEnabled: true
        blur: 1.0
        blurMax: 64
        maskEnabled: true
        maskSource: backdropMask
        saturation: root.lightUi ? 0.12 : 0.28
        brightness: root.lightUi ? 0.15 : -0.18
        opacity: (root.themed && root.artUrl !== "" && backdropArt.status === Image.Ready)
          ? (root.lightUi ? 0.14 : 0.24) : 0
        visible: opacity > 0.005
        Behavior on opacity { NumberAnimation { duration: Style.duration(350); easing.type: Easing.OutCubic } }
      }
    }

    Column {
      id: column
      anchors.fill: parent
      spacing: Style.space(10)

      // Album (heaviest weight) with the year under it, centered above the
      // cover, and the search button in the top right corner.
      Item {
        width: parent.width
        height: Math.max(albumHeader.implicitHeight, searchButton.implicitHeight)
        opacity: 1 - root.sheetShown
        enabled: !root.lyricsOpen && !root.chaptersOpen && !root.keysOpen && !root.listsOpen

      // The playing station's star, across from the search button.
      StarToggle {
        anchors.left: parent.left
        anchors.top: parent.top
        visible: root.canFavPlaying
        isOn: root.isFavStation(root.currentPath)
        iconSize: Math.round(Style.font.icon * 1.2)
        horizontalPadding: Style.spacing.controlPaddingX
        verticalPadding: Style.spacing.controlPaddingY
        onClicked: root.toggleStation()
      }

      DropButton {
        id: searchButton
        anchors.right: parent.right
        anchors.top: parent.top
        iconText: "󰍉"
        iconSize: Math.round(Style.font.icon * 1.2)
        tooltipText: "Browse & search (/)"
        foreground: root.themeFg
        accent: root.themeAccent
        onClicked: root.openSearch()
      }

      Column {
        id: albumHeader
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: searchButton.width + Style.space(4)
        anchors.rightMargin: searchButton.width + Style.space(4)
        spacing: Style.space(1)
        // A radio station has no album: its name goes here instead.
        visible: root.album !== "" || root.station !== ""

        // The album name: click to open the album (or a podcast's show) in search.
        Item {
          width: parent.width
          height: albumName.implicitHeight

          Label {
            id: albumName
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(implicitWidth, parent.width)
            text: root.album !== "" ? root.album : root.station
            color: root.plainFg   // plain, not tinted by the cover
            font.pixelSize: Style.font.subtitle
            font.weight: Font.Black
            font.underline: albumMouse.containsMouse && root.albumBrowsable
          }
          MouseArea {
            id: albumMouse
            anchors.fill: albumName
            hoverEnabled: true
            cursorShape: root.albumBrowsable ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: root.searchAlbum()
          }
        }
        Label {
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          visible: text !== ""
          text: root.year > 0 ? String(root.year) : root.isLive ? "Live radio" : ""
          color: root.plainFg   // plain, not tinted by the cover
          font.pixelSize: Style.font.body
          font.weight: Font.Normal
          opacity: 0.7
        }
      }
      }

      // Everything below the header. While search is open the player is
      // hidden (but keeps its size, so the dropdown doesn't resize) and the
      // search panel fills the whole area.
      Item {
        width: parent.width
        height: bodyCol.implicitHeight

      Column {
        id: bodyCol
        width: parent.width
        spacing: Style.space(10)
        opacity: 1 - root.sheetShown
        enabled: !root.lyricsOpen && !root.chaptersOpen && !root.keysOpen && !root.listsOpen

      // Cover. Click it to flip the sleeve over to the back: the album's
      // tracklist. Click the back (outside a track) to flip it again.
      Item {
        id: sleeveStage
        width: parent.width
        height: width
        // Drawn above the rows below, so the lifted sleeve isn't covered.
        z: 1

        // Bass-reactive ambient halo behind the sleeve: warm and heavily
        // smoothed so it breathes with the music rather than strobing.
        Rectangle {
          id: haloSource
          anchors.centerIn: parent
          width: parent.width * 0.94
          height: parent.height * 0.94
          radius: Style.spacing.labelGap * 2
          color: root.themed ? root.themeAccent : root.themeSpot
          visible: false
        }
        MultiEffect {
          anchors.fill: haloSource
          source: haloSource
          blurEnabled: true
          blur: 1.0
          blurMax: 56
          scale: sleeveBreath.scale * sleeve.scale * (1.02 + root.smoothBass * 0.07)
          opacity: {
            if (!root.hasTrack || root.flipped) return 0
            var base = root.lightUi ? 0.14 : (root.themed ? 0.24 : 0.16)
            var lift = (sleeve.scale - 1.0) * 1.4
            var bass = root.smoothBass * (root.lightUi ? 0.12 : 0.22)
            return Math.min(0.55, (root.isPlaying ? base + bass : base * 0.45) + lift)
          }
          visible: opacity > 0.005
          Behavior on opacity { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }
        }

        // Dynamic elevation shadow: softens and drops further as the sleeve
        // lifts during a 3D flip, and tightens when paused.
        Rectangle {
          id: shadowSource
          anchors.centerIn: parent
          width: parent.width
          height: parent.height
          radius: Style.spacing.labelGap
          color: "#000000"
          visible: false
        }
        MultiEffect {
          anchors.fill: shadowSource
          source: shadowSource
          shadowEnabled: true
          shadowColor: Qt.rgba(0, 0, 0, root.lightUi ? 0.22 : 0.52)
          shadowHorizontalOffset: 0
          shadowVerticalOffset: Style.space(6) + Math.max(0, sleeve.scale - 1.0) * Style.space(120)
          shadowBlur: Math.min(1.0, (root.isPlaying ? 0.55 : 0.35) + Math.max(0, sleeve.scale - 1.0) * 4.5)
          scale: sleeveBreath.scale * sleeve.scale * 0.98
          opacity: root.hasTrack ? 1 : 0.5
          Behavior on shadowBlur { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }
        }

      // Play/pause sleeve breath: settles gently to 0.96 when paused and
      // pops back to 1.0 when playing (stays full size while flipped).
      Item {
        id: sleeveBreath
        anchors.fill: parent
        scale: (!root.hasTrack || root.isPlaying || root.flipped || Style.reduceMotion) ? 1.0 : 0.96
        Behavior on scale {
          NumberAnimation { duration: Style.duration(260); easing.type: Easing.OutCubic }
        }

      Flipable {
        id: sleeve
        anchors.fill: parent

        // Lifted while it turns: up to 108% over the first half, set back
        // down over the second, timed to the 560 ms flip.
        scale: 1
        Connections {
          target: root
          function onFlippedChanged() { liftAnim.restart() }
        }
        SequentialAnimation {
          id: liftAnim
          NumberAnimation {
            target: sleeve; property: "scale"; to: 1.08
            duration: Style.duration(230 * root.flipSlowmo); easing.type: Easing.OutCubic
          }
          NumberAnimation {
            target: sleeve; property: "scale"; to: 1
            duration: Style.duration(330 * root.flipSlowmo); easing.type: Easing.OutBack; easing.overshoot: 1.2
          }
        }

        // Old cover turns away edge-on while lifting; the new one swings in
        // from the other side and settles, like the back-cover flip.
        SequentialAnimation {
          id: coverFlip
          ParallelAnimation {
            NumberAnimation {
              target: swapRot; property: "angle"; from: 0; to: 90
              duration: Style.duration(220 * root.flipSlowmo); easing.type: Easing.InCubic
            }
            NumberAnimation {
              target: sleeve; property: "scale"; to: 1.08
              duration: Style.duration(220 * root.flipSlowmo); easing.type: Easing.OutCubic
            }
          }
          ScriptAction { script: root.shownCover = root.nextCover }
          ParallelAnimation {
            NumberAnimation {
              target: swapRot; property: "angle"; from: -90; to: 0
              duration: Style.duration(380 * root.flipSlowmo); easing.type: Easing.OutBack; easing.overshoot: 1.15
            }
            NumberAnimation {
              target: sleeve; property: "scale"; to: 1
              duration: Style.duration(330 * root.flipSlowmo); easing.type: Easing.OutBack; easing.overshoot: 1.2
            }
          }
          ScriptAction {
            script: {
              root.pendingCoverFlip = false
              // A cover that changed again mid-flip.
              if (root.shownCover !== root.coverSource && root.coverSource.indexOf("file://") === 0) root.shownCover = root.coverSource
            }
          }
        }

        front: Rectangle {
          id: sleeveFront
          anchors.fill: parent
          radius: Style.spacing.labelGap
          clip: true
          color: Qt.rgba(root.plainFg.r, root.plainFg.g, root.plainFg.b, Style.normalFillAlpha)

          property real tiltX: 0
          property real tiltY: 0
          readonly property bool tiltActive: frontMouse.containsMouse && !root.flipped && !coverFlip.running && !liftAnim.running && !Style.reduceMotion

          // Turns for the cover swap (see coverFlip) plus subtle 3D pointer tilt.
          transform: [
            Rotation {
              id: swapRot
              origin.x: sleeve.width / 2
              origin.y: sleeve.height / 2
              axis { x: 0; y: 1; z: 0 }
              angle: 0
            },
            Rotation {
              origin.x: sleeve.width / 2
              origin.y: sleeve.height / 2
              axis { x: 0; y: 1; z: 0 }
              angle: sleeveFront.tiltActive ? sleeveFront.tiltX * 3.5 : 0
              Behavior on angle { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
            },
            Rotation {
              origin.x: sleeve.width / 2
              origin.y: sleeve.height / 2
              axis { x: 1; y: 0; z: 0 }
              angle: sleeveFront.tiltActive ? -sleeveFront.tiltY * 3.5 : 0
              Behavior on angle { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
            }
          ]

          SizedImage {
            anchors.fill: parent
            crop: true
            url: root.popupOpen ? root.shownCover : ""
            visible: root.artUrl !== ""
          }

          // No cover (live radio, cliamp channels, or empty): atmospheric
          // audio-reactive radio-wave rings, subtle spectrum strip, and icon.
          Item {
            anchors.fill: parent
            visible: root.artUrl === ""

            // Soft radial accent glow behind the icon.
            Rectangle {
              id: radioGlow
              anchors.centerIn: parent
              width: parent.width * (0.58 + root.smoothBass * 0.16)
              height: width
              radius: width / 2
              color: root.themeAccent
              visible: false
            }
            MultiEffect {
              anchors.fill: radioGlow
              source: radioGlow
              blurEnabled: true
              blur: 1.0
              blurMax: 56
              opacity: root.isPlaying ? (0.16 + root.smoothBass * 0.18) : 0.08
              Behavior on opacity { NumberAnimation { duration: Style.duration(220); easing.type: Easing.OutCubic } }
            }

            // Concentric audio-reactive wave rings.
            Repeater {
              model: 3
              Rectangle {
                required property int index
                anchors.centerIn: parent
                readonly property real lvl: (root.isPlaying && !Style.reduceMotion) ? root.barLevel(index * 2) : 0
                readonly property real baseFrac: 0.44 + index * 0.19
                width: parent.width * (baseFrac + lvl * (0.06 + index * 0.02))
                height: width
                radius: width / 2
                color: "transparent"
                border.width: Math.max(1, Style.space(1.5))
                border.color: root.themeAccent
                opacity: root.isPlaying
                  ? Math.max(0.06, (0.28 - index * 0.06) + lvl * 0.28)
                  : (0.12 - index * 0.03)
                Behavior on width { NumberAnimation { duration: Style.duration(root.barAnimMs + 30); easing.type: Easing.OutCubic } }
                Behavior on opacity { NumberAnimation { duration: Style.duration(root.barAnimMs + 30); easing.type: Easing.OutCubic } }
              }
            }

            // Center source icon, gently pulsing with bass when playing.
            Label {
              anchors.centerIn: parent
              text: root.playingSource !== "" ? root.sourceIcon(root.playingSource) : "󰎈"
              font.pixelSize: Math.max(Style.font.displayLarge, Math.round(Math.min(parent.width, parent.height) * 0.34))
              color: root.isPlaying ? root.themeFg : root.plainFg
              opacity: root.isPlaying ? 0.85 : 0.42
              scale: 1.0 + root.smoothBass * 0.05
              Behavior on opacity { NumberAnimation { duration: Style.duration(220) } }
            }

            // Subtle audio-reactive spectrum strip along the bottom edge.
            Row {
              anchors.horizontalCenter: parent.horizontalCenter
              anchors.bottom: parent.bottom
              anchors.bottomMargin: Style.space(14)
              spacing: Style.space(4)
              opacity: root.isPlaying ? 0.65 : 0.18
              Behavior on opacity { NumberAnimation { duration: Style.duration(240) } }

              Repeater {
                model: 9
                Item {
                  required property int index
                  width: Math.max(3, Style.space(4))
                  height: Style.space(22)
                  Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    radius: width / 2
                    color: root.themeAccent
                    // Symmetric distribution across the 6 averaged spectrum buckets.
                    readonly property int bucket: Math.min(root.visBars - 1, Math.abs(index - 4))
                    readonly property real lvl: (root.isPlaying && !Style.reduceMotion) ? root.barLevel(bucket) : 0
                    height: Math.max(Style.space(3), Math.round(parent.height * (0.14 + lvl * 0.86)))
                    Behavior on height { NumberAnimation { duration: Style.duration(root.barAnimMs); easing.type: Easing.OutCubic } }
                  }
                }
              }
            }
          }

          // Specular diagonal sheen that glides across the sleeve on hover.
          Rectangle {
            width: parent.width * 1.5
            height: parent.height * 0.42
            x: (parent.width - width) / 2 + sleeveFront.tiltX * parent.width * 0.16
            y: (parent.height - height) / 2 + sleeveFront.tiltY * parent.height * 0.16
            rotation: -28
            opacity: sleeveFront.tiltActive ? 1 : 0
            visible: opacity > 0.005
            Behavior on opacity { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
            Behavior on x { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
            Behavior on y { NumberAnimation { duration: Style.duration(180); easing.type: Easing.OutCubic } }
            gradient: Gradient {
              GradientStop { position: 0.0; color: "transparent" }
              GradientStop { position: 0.5; color: Qt.rgba(1, 1, 1, root.lightUi ? 0.18 : 0.11) }
              GradientStop { position: 1.0; color: "transparent" }
            }
          }

          // Subtle 1px inner hairline border so dark covers separate cleanly
          // from dark backgrounds.
          Rectangle {
            anchors.fill: parent
            radius: parent.radius
            color: "transparent"
            border.width: 1
            border.color: root.lightUi ? Qt.rgba(0, 0, 0, 0.10) : Qt.rgba(1, 1, 1, 0.13)
          }

          MouseArea {
            id: frontMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: root.canFlip ? Qt.PointingHandCursor : Qt.ArrowCursor
            enabled: !root.flipped
            onPositionChanged: function(mouse) {
              if (width <= 0 || height <= 0) return
              sleeveFront.tiltX = Math.max(-1, Math.min(1, (mouse.x / width) * 2 - 1))
              sleeveFront.tiltY = Math.max(-1, Math.min(1, (mouse.y / height) * 2 - 1))
            }
            onExited: {
              sleeveFront.tiltX = 0
              sleeveFront.tiltY = 0
            }
            onClicked: if (root.canFlip) root.toggleFlip()
          }
        }

        back: Rectangle {
          anchors.fill: parent
          radius: Style.spacing.labelGap
          clip: true
          border.width: 1
          border.color: Qt.rgba(root.themeAccent.r, root.themeAccent.g, root.themeAccent.b, 0.35)
          gradient: Gradient {
            GradientStop { position: 0.0; color: Qt.lighter(root.themeTop, 1.25) }
            GradientStop { position: 1.0; color: root.themeBottom }
          }

          // Flip back when clicking anywhere that isn't a track.
          MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            enabled: root.flipped
            onClicked: root.toggleFlip()
          }

          Column {
            id: backCol
            anchors.fill: parent
            anchors.margins: Style.space(12)
            spacing: Style.space(6)

            Label {
              width: parent.width
              text: root.artist
              font.pixelSize: Style.font.caption
              font.capitalization: Font.AllUppercase
              font.letterSpacing: 1.5
              opacity: 0.6
            }
            Label {
              width: parent.width
              text: root.album
              font.pixelSize: Style.font.title
              font.bold: true
              color: root.themed ? root.themeAccent2 : root.themeFg
            }
            Rectangle {
              width: parent.width
              height: 1
              color: root.themeFg
              opacity: 0.15
            }

            Item {
              width: parent.width
              height: backCol.height - y - footer.height - backCol.spacing

              Label {
                anchors.centerIn: parent
                visible: root.backState !== "ready"
                text: root.backState === "loading" ? "Loading tracklist…" : "Tracklist unavailable"
                font.pixelSize: Style.font.bodySmall
                opacity: 0.6
              }

              ListView {
                id: trackList
                anchors.fill: parent
                visible: root.backState === "ready"
                clip: true
                model: root.backTracks
                boundsBehavior: Flickable.StopAtBounds
                onCountChanged: { syncCurrent(); positionCurrent() }

                // One highlight for the playing track; it moves to a picked
                // track at once.
                currentIndex: -1
                highlightFollowsCurrentItem: true
                highlightMoveDuration: 0
                highlightMoveVelocity: -1
                highlightResizeDuration: 0
                highlight: Rectangle {
                  radius: Style.space(4)
                  color: Qt.rgba(root.themeAccent.r, root.themeAccent.g, root.themeAccent.b, 0.16)
                }

                function playingIndex() {
                  for (var i = 0; i < root.backTracks.length; i++) {
                    var t = root.backTracks[i]
                    if (t.path === root.currentPath || (root.currentPath === "" && t.title === root.title)) return i
                  }
                  return -1
                }
                function syncCurrent() { currentIndex = playingIndex() }
                function positionCurrent() {
                  var i = playingIndex()
                  if (i >= 0) positionViewAtIndex(i, ListView.Center)
                }

                Connections {
                  target: root
                  function onCurrentPathChanged() { trackList.syncCurrent() }
                  function onTitleChanged() { trackList.syncCurrent() }
                }

                delegate: Item {
                  id: row
                  required property var modelData
                  required property int index
                  readonly property bool current: ListView.isCurrentItem
                  width: trackList.width
                  height: Style.space(22)

                  // Hover only; the playing track's highlight is the list's.
                  Rectangle {
                    anchors.fill: parent
                    radius: Style.space(4)
                    color: root.themeAccent
                    opacity: root.backCursor === row.index ? 0.22 : (!row.current && rowMouse.containsMouse ? 0.08 : 0)
                  }

                  Item {
                    id: num
                    anchors.left: parent.left
                    anchors.leftMargin: Style.space(4)
                    anchors.verticalCenter: parent.verticalCenter
                    width: root.numColumn(root.backTracks, "track_number")
                    height: Style.space(14)

                    Label {
                      anchors.fill: parent
                      verticalAlignment: Text.AlignVCenter
                      visible: !(row.current && root.isPlaying)
                      text: row.current ? "❚❚" : String(row.modelData.track_number || row.index + 1)
                      font.pixelSize: Style.font.caption
                      color: row.current ? root.themeAccent : root.themeFg
                      opacity: row.current ? 1 : 0.5
                    }
                    MiniEq {
                      anchors.left: parent.left
                      anchors.verticalCenter: parent.verticalCenter
                      visible: row.current && root.isPlaying
                      barColor: root.themeAccent
                    }
                  }
                  HoverHandler { id: rowHover }
                  ScrollLabel {
                    anchors.left: num.right
                    anchors.right: rowAdd.visible ? rowAdd.left : dur.left
                    anchors.rightMargin: Style.space(6)
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.modelData.title
                    active: root.backCursor === row.index || rowHover.hovered
                    font.pixelSize: Style.font.bodySmall
                    font.bold: row.current
                    color: row.current ? root.themeAccent : root.themeFg
                  }
                  Label {
                    id: dur
                    anchors.right: parent.right
                    anchors.rightMargin: Style.space(4)
                    anchors.verticalCenter: parent.verticalCenter
                    text: row.modelData.duration > 0 ? root.clock(row.modelData.duration) : ""
                    font.pixelSize: Style.font.caption
                    opacity: rowAdd.visible ? 0 : 0.5
                  }

                  MouseArea {
                    id: rowMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    // Highlight and text switch at once, and the sleeve turns back.
                    onClicked: root.playBackRow(row.index)
                  }
                  // In place of the length while the row is hovered or picked.
                  QueueAdd {
                    id: rowAdd
                    anchors.right: parent.right
                    anchors.rightMargin: Style.space(2)
                    anchors.verticalCenter: parent.verticalCenter
                    track: row.modelData
                    visible: root.queueable(row.modelData) && (rowHover.hovered || root.backCursor === row.index || done)
                  }
                }
              }
            }

            Label {
              id: footer
              width: parent.width
              horizontalAlignment: Text.AlignRight
              text: {
                if (root.backState !== "ready") return ""
                var secs = 0
                for (var i = 0; i < root.backTracks.length; i++) secs += root.backTracks[i].duration
                var n = root.backTracks.length
                if (root.backProvider === "podcast") return n + (n === 1 ? " episode" : " latest episodes")
                return n + (n === 1 ? " track · " : " tracks · ") + Math.round(secs / 60) + " min"
                  + (root.year > 0 ? "  ℗ " + root.year : "")
              }
              font.pixelSize: Style.font.caption
              opacity: 0.5
            }
          }
        }

        transform: Rotation {
          id: flipRotation
          origin.x: sleeve.width / 2
          origin.y: sleeve.height / 2
          axis { x: 0; y: 1; z: 0 }
          angle: root.flipped ? 180 : 0
          // Turns a little past flat and settles back, like a sleeve flipped
          // with a flick of the wrist.
          Behavior on angle {
            NumberAnimation { duration: Style.duration(560 * root.flipSlowmo); easing.type: Easing.OutBack; easing.overshoot: 1.15 }
          }
        }
      }
      }

      }

      // Track info
      Column {
        width: parent.width
        spacing: Style.space(3)

        Label {
          width: parent.width
          text: root.hasTrack ? root.title : "Nothing playing"
          horizontalAlignment: Text.AlignHCenter
          font.pixelSize: Style.font.subtitle
          font.bold: true
        }
        // The artist: click to open their page in search.
        Item {
          width: parent.width
          height: artistLabel.implicitHeight
          visible: root.artist !== ""

          Label {
            id: artistLabel
            anchors.horizontalCenter: parent.horizontalCenter
            width: Math.min(implicitWidth, parent.width)
            text: root.artist
            font.pixelSize: Style.font.bodySmall
            font.underline: artistMouse.containsMouse && root.artistBrowsable
            opacity: artistMouse.containsMouse && root.artistBrowsable ? 1 : 0.8
          }
          MouseArea {
            id: artistMouse
            anchors.fill: artistLabel
            hoverEnabled: true
            enabled: root.artistBrowsable
            cursorShape: Qt.PointingHandCursor
            onClicked: root.searchArtist(root.primaryArtist(root.artist))
          }
        }
      }

      // A live stream has no progress: a pulsing LIVE mark and how long
      // it's been on instead.
      Item {
        width: parent.width
        height: liveRow.implicitHeight + Style.space(6)
        visible: root.hasTrack && root.isLive

        Row {
          id: liveRow
          anchors.centerIn: parent
          spacing: Style.space(6)

          Rectangle {
            id: liveDot
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(7)
            height: width
            radius: width / 2
            color: root.themed ? root.themeSpot : "#e5484d"
            SequentialAnimation on opacity {
              running: root.isPlaying && root.popupOpen && !Style.reduceMotion
              loops: Animation.Infinite
              onRunningChanged: if (!running) liveDot.opacity = 1
              NumberAnimation { to: 0.25; duration: 900; easing.type: Easing.InOutSine }
              NumberAnimation { to: 1; duration: 900; easing.type: Easing.InOutSine }
            }
          }
          Label {
            anchors.verticalCenter: parent.verticalCenter
            text: "Live"
            font.pixelSize: Style.font.caption
            font.bold: true
            font.capitalization: Font.AllUppercase
            font.letterSpacing: 1.5
          }
          Label {
            anchors.verticalCenter: parent.verticalCenter
            visible: root.position >= 1
            text: "· " + root.clock(root.position)
            font.pixelSize: Style.font.caption
            opacity: 0.6
          }
        }
      }

      // Progress
      Column {
        width: parent.width
        spacing: Style.space(2)
        visible: root.hasTrack && root.duration > 0 && !root.isLive

        Item {
          id: progressWrap
          width: parent.width
          height: progressSlider.implicitHeight
          z: progressSlider.dragging ? 2 : 0

          // Soft ambient glow behind the active progress fill.
          Item {
            id: progressGlowBox
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.leftMargin: progressSlider.knobSize / 2
            width: Math.max(0, (parent.width - progressSlider.knobSize) * progressSlider.progress)
            height: progressSlider.trackHeight + Style.space(4)
            visible: false
            Rectangle {
              anchors.fill: parent
              radius: height / 2
              color: root.themeSpot
            }
          }
          MultiEffect {
            anchors.fill: progressGlowBox
            source: progressGlowBox
            blurEnabled: true
            blur: 1.0
            blurMax: 24
            opacity: progressSlider.dragging ? 0.75 : (progressSlider._hot ? 0.55 : (root.lightUi ? 0.22 : 0.38))
            visible: progressGlowBox.width > 1
            Behavior on opacity { NumberAnimation { duration: Style.duration(150); easing.type: Easing.OutCubic } }
          }

          PanelSlider {
            id: progressSlider
            anchors.fill: parent
            bar: root.bar
            minimum: 0
            maximum: Math.max(1, root.duration)
            step: 1
            value: root.position
            trackColor: root.fgFill(Style.selectedFillAlpha)
            fillColor: root.themeSpot
            knobColor: root.themeFg
            enabled: root.canSeekTrack
            onReleased: function(v) { root.seekTo(v) }
          }

          // Chapter boundary ticks along the progress track.
          Repeater {
            model: root.hasChapters && root.duration > 0 ? root.chapters : []
            delegate: Rectangle {
              required property var modelData
              readonly property real frac: root.duration > 0 ? modelData.start / root.duration : 0
              visible: frac > 0.005 && frac < 0.995
              x: progressSlider.trackX(frac) - width / 2
              anchors.verticalCenter: parent.verticalCenter
              width: Math.max(2, Math.round(Style.space(2)))
              height: progressSlider.trackHeight + Style.space(2)
              radius: 1
              color: root.themeBottom
              opacity: 0.72
            }
          }

          // Floating timestamp (and chapter title) pill above the thumb while scrubbing.
          Rectangle {
            id: scrubPill
            readonly property real thumbX: progressSlider.trackX(progressSlider.progress)
            readonly property int scrubChapterIdx: root.hasChapters ? root.chapterAt(progressSlider.liveValue) : -1
            readonly property string scrubChapter: scrubChapterIdx >= 0 && scrubChapterIdx < root.chapters.length
              ? root.chapters[scrubChapterIdx].title : ""
            x: Math.max(0, Math.min(parent.width - width, thumbX - width / 2))
            y: -height - Style.space(4)
            width: Math.min(parent.width, scrubText.implicitWidth + Style.space(12))
            height: scrubText.implicitHeight + Style.space(4)
            radius: height / 2
            color: root.themeFg
            opacity: progressSlider.dragging ? 1 : 0
            scale: progressSlider.dragging ? 1 : 0.92
            visible: opacity > 0.01
            Behavior on opacity { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
            Behavior on scale { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }

            Label {
              id: scrubText
              anchors.centerIn: parent
              width: Math.min(implicitWidth, parent.width - Style.space(12))
              text: root.clock(progressSlider.liveValue) + (scrubPill.scrubChapter !== "" ? " · " + scrubPill.scrubChapter : "")
              color: root.themeBottom
              font.pixelSize: Style.font.caption
              font.bold: true
            }
          }
        }

        Item {
          width: parent.width
          height: elapsed.implicitHeight
          Row {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(4)
            Label {
              id: elapsed
              anchors.verticalCenter: parent.verticalCenter
              text: root.clock(progressSlider.dragging ? progressSlider.liveValue : root.position)
              font.pixelSize: Style.font.caption
              color: root.seeking ? root.themeAccent : root.themeFg
              opacity: progressSlider.dragging || root.seeking ? 0.95 : 0.6
            }
            Label {
              id: seekSpin
              anchors.verticalCenter: parent.verticalCenter
              visible: root.seekSlow
              text: String.fromCodePoint(0xF0453)
              font.pixelSize: Style.font.caption
              color: root.themeAccent
              opacity: 0.85
              rotation: 0
              NumberAnimation on rotation {
                from: 0
                to: 360
                duration: Style.duration(900)
                loops: Animation.Infinite
                running: root.seekSlow && root.popupOpen && !Style.reduceMotion
                onRunningChanged: if (!running) seekSpin.rotation = 0
              }
            }
          }
          Label {
            anchors.right: parent.right
            text: root.clock(root.duration)
            font.pixelSize: Style.font.caption
            opacity: 0.6
          }
        }
      }

      // Current lyric line. The box always holds two lines, so lyrics that
      // wrap don't resize the dropdown. Two labels take turns: the old line
      // slides up and out while the new one slides up into place.
      Item {
        id: lyricBox
        width: parent.width
        height: Math.ceil(lyricMetrics.lineSpacing * 2)
        // Always there while a track is loaded, so the dropdown keeps its
        // size while lyrics load and on tracks without any.
        visible: root.hasTrack
        clip: true

        // Click for all of the lyrics, or all of the podcast's chapters.
        MouseArea {
          id: lyricBoxMouse
          anchors.fill: parent
          hoverEnabled: true
          enabled: root.lyrics.length > 0 || root.hasChapters
          cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
          onClicked: {
            if (root.hasChapters) root.chaptersOpen = true
            else if (root.lyrics.length > 0) root.lyricsOpen = true
          }
        }

        // Podcast chapter strip: takes the lyric box's place when chapters are
        // available, keeping the dropdown height steady.
        Rectangle {
          anchors.fill: parent
          visible: root.hasChapters
          radius: Style.space(6)
          color: lyricBoxMouse.containsMouse ? root.fgFill(0.11) : root.fgFill(0.05)
          Behavior on color { ColorAnimation { duration: Style.duration(140) } }

          Row {
            anchors.fill: parent
            anchors.leftMargin: Style.space(10)
            anchors.rightMargin: Style.space(10)
            spacing: Style.space(8)

            Label {
              id: chBadge
              anchors.verticalCenter: parent.verticalCenter
              text: root.chapterIndex >= 0 ? (root.chapterIndex + 1) + "/" + root.chapters.length : "Ch"
              font.pixelSize: Style.font.caption
              font.bold: true
              color: root.themed ? root.themeAccent : root.themeFg
              opacity: 0.9
            }

            Label {
              anchors.verticalCenter: parent.verticalCenter
              width: Math.max(0, parent.width - chBadge.width - chChevron.width - parent.spacing * 2)
              text: root.chapterTitle !== "" ? root.chapterTitle : "Chapters"
              font.pixelSize: Style.font.bodySmall
              font.bold: true
              wrapMode: Text.WordWrap
              maximumLineCount: 2
              lineHeight: 1.15
              opacity: 0.9
            }

            Label {
              id: chChevron
              anchors.verticalCenter: parent.verticalCenter
              text: "󰲸"
              font.pixelSize: Style.font.body
              opacity: lyricBoxMouse.containsMouse ? 0.9 : 0.55
              Behavior on opacity { NumberAnimation { duration: Style.duration(140) } }
            }
          }
        }

        readonly property string line: root.lyricLine !== "" ? root.lyricLine : "♪"
        readonly property real shift: Style.space(12)
        property bool aFront: true

        FontMetrics {
          id: lyricMetrics
          font.family: root.bar ? root.bar.fontFamily : Style.font.family
          font.pixelSize: Style.font.body
          font.italic: true
        }

        function swap() {
          var incoming = aFront ? lineB : lineA
          var outgoing = aFront ? lineA : lineB
          lyricOut.stop()
          lyricIn.stop()
          incoming.text = line
          incoming.y = shift
          incoming.opacity = 0
          lyricOut.target = outgoing
          lyricIn.target = incoming
          lyricOut.start()
          lyricIn.start()
          aFront = !aFront
        }

        onLineChanged: swap()
        Component.onCompleted: lineA.text = line

        LyricSlot { id: lineA; visible: !root.hasChapters; width: lyricBox.width; height: lyricBox.height }
        LyricSlot { id: lineB; visible: !root.hasChapters; width: lyricBox.width; height: lyricBox.height; opacity: 0 }

        ParallelAnimation {
          id: lyricOut
          property Item target: null
          NumberAnimation {
            target: lyricOut.target; property: "y"; to: -lyricBox.shift
            duration: Style.duration(110); easing.type: Easing.OutCubic
          }
          NumberAnimation {
            target: lyricOut.target; property: "opacity"; to: 0
            duration: Style.duration(110); easing.type: Easing.OutCubic
          }
        }

        ParallelAnimation {
          id: lyricIn
          property Item target: null
          NumberAnimation {
            target: lyricIn.target; property: "y"; to: 0
            duration: Style.duration(170); easing.type: Easing.OutCubic
          }
          NumberAnimation {
            target: lyricIn.target; property: "opacity"; to: 1
            duration: Style.duration(170); easing.type: Easing.OutCubic
          }
        }
      }

      // Transport
      Row {
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: Style.space(6)
        LayoutMirroring.enabled: false
        LayoutMirroring.childrenInherit: true

        DropButton {
          anchors.verticalCenter: parent.verticalCenter
          iconText: "󰒝"
          iconSize: Math.round(Style.font.icon * 1.2)
          tooltipText: root.shuffle ? "Shuffle on" : "Shuffle off"
          foreground: root.themeFg
          accent: root.themeAccent
          lit: root.shuffle
          opacity: root.shuffle ? 1 : 0.55
          enabled: !!root.player
          onClicked: {
            root.shuffle = !root.shuffle
            root.cliamp(["shuffle"])
          }
        }

        DropButton {
          anchors.verticalCenter: parent.verticalCenter
          iconText: "󰒮"
          iconSize: Math.round(Style.font.icon * 1.2)
          tooltipText: root.hasChapters ? "Previous chapter (P)" : ""
          foreground: root.themeFg
          accent: root.themeAccent
          enabled: root.hasChapters || (!!root.player && root.player.canGoPrevious)
          opacity: enabled ? 1 : 0.4
          onClicked: {
            if (root.hasChapters) root.prevChapter()
            else { root.player.previous(); refreshSoon.restart() }
          }
        }

        // Hero Play/Pause circular pill anchoring the transport row.
        Item {
          id: playHero
          anchors.verticalCenter: parent.verticalCenter
          width: Style.space(42)
          height: width
          readonly property bool canToggle: !!root.player && root.player.canTogglePlaying
          opacity: canToggle ? 1 : 0.4

          Rectangle {
            id: playGlowSrc
            anchors.fill: parent
            radius: width / 2
            color: root.themed ? root.themeAccent : root.themeFg
            visible: false
          }
          MultiEffect {
            anchors.fill: playGlowSrc
            source: playGlowSrc
            blurEnabled: true
            blur: 1.0
            blurMax: 24
            opacity: playMouse.containsMouse && playHero.canToggle ? (root.lightUi ? 0.25 : 0.42) : (root.lightUi ? 0.10 : 0.18)
            Behavior on opacity { NumberAnimation { duration: Style.duration(160); easing.type: Easing.OutCubic } }
          }

          Rectangle {
            anchors.fill: parent
            radius: width / 2
            color: root.themeFg
            scale: !playHero.canToggle ? 1.0 : playMouse.pressed ? 0.92 : playMouse.containsMouse ? 1.06 : 1.0
            Behavior on color { ColorAnimation { duration: Style.duration(250) } }
            Behavior on scale { NumberAnimation { duration: Style.duration(130); easing.type: Easing.OutCubic } }

            Label {
              anchors.centerIn: parent
              // Slight optical centering for the play triangle.
              anchors.horizontalCenterOffset: root.isPlaying ? 0 : Style.space(1)
              text: root.isPlaying ? "󰏤" : "󰐊"
              font.pixelSize: Math.round(Style.font.iconLarge * 1.15)
              color: root.themeBottom
            }
          }

          MouseArea {
            id: playMouse
            anchors.fill: parent
            hoverEnabled: true
            enabled: playHero.canToggle
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: { root.player.togglePlaying(); refreshSoon.restart() }
          }
        }

        DropButton {
          anchors.verticalCenter: parent.verticalCenter
          iconText: "󰒭"
          iconSize: Math.round(Style.font.icon * 1.2)
          tooltipText: root.hasChapters ? "Next chapter (N)" : ""
          foreground: root.themeFg
          accent: root.themeAccent
          enabled: (root.hasChapters && root.chapterIndex + 1 < root.chapters.length)
            || (!!root.player && root.player.canGoNext)
          opacity: enabled ? 1 : 0.4
          onClicked: {
            if (root.hasChapters) root.nextChapter()
            else { root.player.next(); refreshSoon.restart() }
          }
        }

        DropButton {
          anchors.verticalCenter: parent.verticalCenter
          readonly property string mode: root.repeatMode.toLowerCase()
          iconText: mode === "one" ? "󰑘" : "󰑖"
          iconSize: Math.round(Style.font.icon * 1.2)
          tooltipText: "Repeat: " + root.repeatMode
          foreground: root.themeFg
          accent: root.themeAccent
          lit: mode !== "off"
          opacity: mode !== "off" ? 1 : 0.55
          enabled: !!root.player
          onClicked: root.cliamp(["repeat"])
        }
      }

      // Volume (cliamp only; the system volume is left alone)
      Row {
        width: parent.width
        spacing: Style.space(8)
        visible: !!root.player

        Label {
          id: volIcon
          anchors.verticalCenter: parent.verticalCenter
          width: Style.space(18)
          horizontalAlignment: Text.AlignHCenter
          text: root.volumePct <= 0 ? "󰝟" : root.volumePct < 34 ? "󰕿" : root.volumePct < 67 ? "󰖀" : "󰕾"
          font.pixelSize: Style.font.body
          opacity: 0.8
        }

        PanelSlider {
          id: volSlider
          anchors.verticalCenter: parent.verticalCenter
          width: parent.width - volIcon.width - volPct.width - parent.spacing * 2
          bar: root.bar
          minimum: 0
          maximum: 100
          step: 1
          integer: true
          value: root.volumePct
          trackColor: root.fgFill(Style.selectedFillAlpha)
          fillColor: root.themeAccent3
          knobColor: root.themeFg
          onDraggingChanged: root.volumeDragging = dragging
          onMoved: function(v) { root.setVolumePct(v) }
          onReleased: function(v) { root.setVolumePct(v) }
          // Right click returns to cliamp's normal level.
          onRightClicked: root.setVolumePct(100)
        }

        Label {
          id: volPct
          anchors.verticalCenter: parent.verticalCenter
          width: Style.space(38)
          horizontalAlignment: Text.AlignRight
          text: Math.round(volSlider.dragging ? volSlider.liveValue : root.volumePct) + "%"
          font.pixelSize: Style.font.caption
          opacity: 0.6
        }
      }

      PanelSeparator { foreground: root.themeFg }

      // Footer: where it's playing from, its place there, and buttons for
      // the colors, the queue, the keys and cliamp.
      Item {
        width: parent.width
        height: openButton.implicitHeight

        Row {
          anchors.left: parent.left
          anchors.right: colorsButton.left
          anchors.rightMargin: Style.space(4)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(5)
          visible: root.hasTrack

          Label {
            id: sourceGlyph
            anchors.verticalCenter: parent.verticalCenter
            visible: root.playingSource !== ""
            text: root.sourceIcon(root.playingSource)
            font.pixelSize: Style.font.body
            color: root.themed ? root.themeAccent : root.themeFg
          }
          // "Spotify · 8 of 19", "Radio · Live", "Podcasts · Ep. 727". When
          // the row is tight the place stays whole and the name gives way.
          Label {
            id: sourceNameLabel
            anchors.verticalCenter: parent.verticalCenter
            visible: text !== ""
            width: Math.max(0, Math.min(implicitWidth, parent.width
              - (sourceGlyph.visible ? sourceGlyph.width + parent.spacing : 0)
              - (sourcePlaceLabel.visible ? sourcePlaceLabel.width + parent.spacing : 0)))
            text: root.playingSource !== "" ? root.sourceName(root.playingSource) : ""
            font.pixelSize: Style.font.caption
            opacity: 0.6
          }
          Label {
            id: sourcePlaceLabel
            anchors.verticalCenter: parent.verticalCenter
            visible: root.sourceDetail !== ""
            width: Math.min(implicitWidth, parent.width - (sourceGlyph.visible ? sourceGlyph.width + parent.spacing : 0))
            text: (sourceNameLabel.visible ? "· " : "") + root.sourceDetail
            font.pixelSize: Style.font.caption
            opacity: 0.6
          }
        }

        DropButton {
          id: colorsButton
          horizontalPadding: Style.space(6)
          anchors.right: listsButton.left
          anchors.rightMargin: Style.space(2)
          iconText: String.fromCodePoint(0xF03D8)
          tooltipText: root.byAlbum ? "Colors: from the album (C)" : "Colors: from your theme (C)"
          opacity: root.byAlbum ? 1 : 0.6
          foreground: root.themeFg
          accent: root.themeAccent
          onClicked: root.toggleColorMode()
        }

        DropButton {
          id: listsButton
          horizontalPadding: Style.space(6)
          anchors.right: keysButton.left
          anchors.rightMargin: Style.space(2)
          iconText: "󰲸"
          tooltipText: "Queue (Q) · library (Y)"
          foreground: root.themeFg
          accent: root.themeAccent
          onClicked: root.openLists(root.listsOpen ? root.listsTab : "queue")
        }

        DropButton {
          id: keysButton
          horizontalPadding: Style.space(6)
          anchors.right: openButton.left
          anchors.rightMargin: Style.space(2)
          iconText: "󰌌"
          tooltipText: "Keys (?)"
          foreground: root.themeFg
          accent: root.themeAccent
          onClicked: root.keysOpen = !root.keysOpen
        }

        DropButton {
          id: openButton
          horizontalPadding: Style.space(6)
          anchors.right: parent.right
          iconText: "󰏌"
          tooltipText: "Open cliamp"
          foreground: root.themeFg
          accent: root.themeAccent
          onClicked: root.openCliamp()
        }
      }

      // Asked once: the desktop shortcuts (see offerKeys).
      Column {
        width: parent.width
        visible: root.offerKeys
        spacing: Style.space(8)

        PanelSeparator { foreground: root.themeFg }
        Label {
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.WordWrap
          elide: Text.ElideNone
          font.pixelSize: Style.font.bodySmall
          text: root.keysAddState === "working" ? "Adding the shortcuts…"
            : root.keysAddState === "failed" ? "The shortcuts couldn't be added. Run ./setup.sh keys in the plugin's folder to see why."
            : "Add keyboard shortcuts?"
        }
        Label {
          width: parent.width
          horizontalAlignment: Text.AlignHCenter
          wrapMode: Text.WordWrap
          elide: Text.ElideNone
          visible: root.keysAddState === ""
          font.pixelSize: Style.font.caption
          opacity: 0.6
          // Key names stay whole on a line (no-break spaces).
          text: ("Super + Alt + M opens the player from anywhere, Super + Ctrl + Alt + M its search. ".replace(/ \+ /g, "\u00A0+\u00A0")
            + (root.keysTaken.length > 0
              ? root.keysTaken.map(function(t) {
                  return t.keys.replace(/ \+ /g, "\u00A0+\u00A0") + " already does something else" + (t.what ? " (" + t.what + ")" : "")
                }).join(". ") + ". "
              : "")
            + "They go in ~/.config/hypr/bindings.lua, and a backup of it is kept.")
        }
        Row {
          anchors.horizontalCenter: parent.horizontalCenter
          spacing: Style.space(8)
          visible: root.keysAddState !== "working"

          DropButton {
            bordered: true
            fontSize: Style.font.bodySmall
            text: root.keysAddState === "failed" ? "Try again" : root.keysTaken.length > 0 ? "Add anyway" : "Add shortcuts"
            onClicked: root.addKeys()
          }
          DropButton {
            fontSize: Style.font.bodySmall
            text: "Not now"
            onClicked: { root.keysAddState = ""; root.answerKeys("later") }
          }
        }
      }
      }

      }
    }

    // Full lyrics: takes over the whole dropdown, following the song with
    // the current line centered. Click a line to jump there.
    Item {
      id: lyricsClip
      anchors.fill: column
      z: 2
      clip: true
      visible: root.lyricsShown > 0

    Item {
      id: lyricsView
      width: lyricsClip.width
      height: lyricsClip.height
      // Slides up from the bottom to open, back down to close.
      y: (1 - root.lyricsShown) * height

      Item {
        id: lyricsHead
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        height: Math.max(lyricsClose.implicitHeight, lyricsTitle.implicitHeight)

        Column {
          anchors.left: parent.left
          anchors.right: lyricsInBar.left
          anchors.rightMargin: Style.space(6)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(1)

          Label {
            text: "Lyrics"
            font.pixelSize: Style.font.caption
            font.capitalization: Font.AllUppercase
            font.letterSpacing: 1.5
            opacity: 0.6
          }
          Label {
            id: lyricsTitle
            width: parent.width
            text: root.title + (root.artist ? " · " + root.artist : "")
            font.pixelSize: Style.font.body
            font.bold: true
          }
        }

        // Lyrics in the bar, or titles only.
        DropButton {
          id: lyricsInBar
          anchors.right: lyricsClose.left
          anchors.rightMargin: Style.space(2)
          anchors.verticalCenter: parent.verticalCenter
          iconText: String.fromCodePoint(0xF0A16)
          tooltipText: root.barLyrics ? "In the bar too: on (T)" : "In the bar too: off (T)"
          lit: root.barLyrics
          opacity: root.barLyrics ? 1 : 0.6
          foreground: root.themeFg
          accent: root.themeAccent
          onClicked: root.toggleBarLyrics()
        }

        DropButton {
          id: lyricsClose
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          iconText: "󰅖"
          iconSize: Math.round(Style.font.icon * 1.2)
          tooltipText: "Close lyrics"
          foreground: root.themeFg
          accent: root.themeAccent
          onClicked: root.lyricsOpen = false
        }
      }

      // A song that came on without any, while the sheet was open.
      Label {
        anchors.centerIn: lyricsList
        visible: root.lyrics.length === 0
        text: lyricsProc.running ? "Looking for lyrics…" : "No lyrics for this one"
        color: root.themeFg
        opacity: 0.6
      }

      ListView {
        id: lyricsList
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: lyricsHead.bottom
        anchors.topMargin: Style.space(10)
        anchors.bottom: parent.bottom
        clip: true
        spacing: Style.space(8)
        model: root.lyrics
        boundsBehavior: Flickable.StopAtBounds

        header: Item { width: 1; height: lyricsList.height / 2 - Style.space(20) }
        footer: Item { width: 1; height: lyricsList.height / 2 - Style.space(20) }

        // Follows the song, keeping the current line centered. Scrolling
        // with the wheel (or dragging) takes over; after 3 s untouched, and
        // while playing, it glides back to the current line.
        property bool userScrolled: false
        property bool autoMoving: false

        function lineCenterY(i) {
          var it = itemAtIndex(i)
          if (!it) return -1
          var target = it.y + it.height / 2 - height / 2
          return Math.max(originY, Math.min(target, originY + contentHeight - height))
        }
        function recenter(animate) {
          var i = root.lyricIndex
          if (i < 0) return
          var target = lineCenterY(i)
          if (target < 0 || !animate) {
            autoMoving = true
            positionViewAtIndex(i, ListView.Center)
            autoMoving = false
            return
          }
          recenterAnim.stop()
          recenterAnim.to = target
          recenterAnim.start()
        }

        NumberAnimation {
          id: recenterAnim
          target: lyricsList
          property: "contentY"
          duration: Style.duration(350)
          easing.type: Easing.OutCubic
        }

        Timer {
          id: lyricsIdle
          interval: 3000
          onTriggered: {
            if (root.isPlaying) {
              lyricsList.userScrolled = false
              lyricsList.recenter(true)
            }
          }
        }

        onContentYChanged: {
          if (recenterAnim.running || autoMoving || !visible) return
          userScrolled = true
          lyricsIdle.restart()
        }
        onMovementStarted: { recenterAnim.stop(); userScrolled = true; lyricsIdle.restart() }
        onMovementEnded: lyricsIdle.restart()

        Connections {
          target: root
          function onLyricIndexChanged() { if (!lyricsList.userScrolled && lyricsList.visible) lyricsList.recenter(true) }
          function onIsPlayingChanged() {
            if (root.isPlaying && lyricsList.userScrolled && !lyricsIdle.running) lyricsIdle.restart()
          }
        }

        onVisibleChanged: if (visible) {
          userScrolled = false
          recenter(false)
        }

        delegate: Item {
          id: lline
          required property var modelData
          required property int index
          readonly property bool current: index === root.lyricIndex
          width: lyricsList.width
          height: ltext.implicitHeight

          Label {
            id: ltext
            width: parent.width
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.WordWrap
            elide: Text.ElideNone
            text: lline.modelData.text
            font.pixelSize: lline.current ? Style.font.title : Style.font.body
            font.bold: lline.current
            color: root.themeFg   // never colored; the current line is larger and bold
            opacity: lline.current ? 1 : (lline.index < root.lyricIndex ? 0.4 : 0.7)
            Behavior on opacity { NumberAnimation { duration: Style.duration(200) } }
          }

          MouseArea {
            anchors.fill: parent
            enabled: !root.isLive   // a live stream can't seek
            cursorShape: Qt.PointingHandCursor
            onClicked: root.seekTo(lline.modelData.start)
          }
        }
      }
    }

    }

    // Podcast chapters: takes over the whole dropdown, highlighting the active
    // chapter with its progress. Click a chapter (or press Enter) to jump there.
    Item {
      id: chaptersClip
      anchors.fill: column
      z: 2
      clip: true
      visible: root.chaptersShown > 0

      Item {
        id: chaptersView
        width: chaptersClip.width
        height: chaptersClip.height
        y: (1 - root.chaptersShown) * height

        Item {
          id: chaptersHead
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          height: Math.max(chaptersClose.implicitHeight, chaptersTitleCol.implicitHeight)

          Column {
            id: chaptersTitleCol
            anchors.left: parent.left
            anchors.right: chaptersClose.left
            anchors.rightMargin: Style.space(6)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(1)

            Label {
              text: root.chapters.length > 0 && root.chapterIndex >= 0
                ? "Chapters · " + (root.chapterIndex + 1) + " of " + root.chapters.length
                : "Chapters"
              font.pixelSize: Style.font.caption
              font.capitalization: Font.AllUppercase
              font.letterSpacing: 1.5
              opacity: 0.6
            }
            Label {
              width: parent.width
              text: root.title + (root.artist ? " · " + root.artist : "")
              font.pixelSize: Style.font.body
              font.bold: true
            }
          }

          DropButton {
            id: chaptersClose
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            iconText: "󰅖"
            iconSize: Math.round(Style.font.icon * 1.2)
            tooltipText: "Close chapters"
            foreground: root.themeFg
            accent: root.themeAccent
            onClicked: root.chaptersOpen = false
          }
        }

        Label {
          anchors.centerIn: chaptersList
          visible: root.chapters.length === 0
          text: chaptersProc.running ? "Looking for chapters…" : "No chapters for this episode"
          color: root.themeFg
          opacity: 0.6
        }

        ListView {
          id: chaptersList
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: chaptersHead.bottom
          anchors.topMargin: Style.space(10)
          anchors.bottom: parent.bottom
          clip: true
          spacing: Style.space(4)
          model: root.chapters
          boundsBehavior: Flickable.StopAtBounds

          onVisibleChanged: if (visible && root.chapterIndex >= 0) {
            positionViewAtIndex(root.chapterIndex, ListView.Center)
          }

          delegate: Item {
            id: crow
            required property var modelData
            required property int index
            readonly property bool current: index === root.chapterIndex
            readonly property bool kbOn: index === root.chapterCursor
            readonly property real chapDur: modelData.end > modelData.start ? modelData.end - modelData.start : 0
            readonly property real chapProg: current && chapDur > 0
              ? Math.max(0, Math.min(1, (root.position - modelData.start) / chapDur)) : 0
            width: chaptersList.width
            height: Math.max(Style.space(40), ctextCol.implicitHeight + Style.space(14))

            Rectangle {
              anchors.fill: parent
              radius: Style.space(6)
              color: crow.current
                ? root.fgFill(0.13)
                : (crow.kbOn || cmouse.containsMouse ? root.fgFill(0.08) : "transparent")
              border.width: crow.kbOn ? 1 : 0
              border.color: root.themed ? root.themeAccent : root.themeFg
              Behavior on color { ColorAnimation { duration: Style.duration(120) } }

              // Subtle progress bar along the bottom edge of the active chapter.
              Rectangle {
                visible: crow.current && crow.chapProg > 0
                anchors.left: parent.left
                anchors.bottom: parent.bottom
                height: Style.space(2)
                width: Math.max(Style.space(4), parent.width * crow.chapProg)
                radius: 1
                color: root.themed ? root.themeAccent : root.themeFg
                opacity: 0.75
              }
            }

            Row {
              anchors.fill: parent
              anchors.leftMargin: Style.space(8)
              anchors.rightMargin: Style.space(8)
              spacing: Style.space(8)

              // Chapter number, or play indicator on the current chapter.
              Label {
                id: cnum
                anchors.verticalCenter: parent.verticalCenter
                width: Style.space(20)
                horizontalAlignment: Text.AlignHCenter
                text: crow.current ? "󰐊" : String(crow.index + 1)
                font.pixelSize: crow.current ? Style.font.body : Style.font.caption
                font.bold: crow.current
                color: crow.current && root.themed ? root.themeAccent : root.themeFg
                opacity: crow.current ? 1 : 0.45
              }

              // Optional per-chapter artwork (Podcasting 2.0 / Podlove).
              Rectangle {
                id: cimgBox
                visible: crow.modelData.img !== ""
                anchors.verticalCenter: parent.verticalCenter
                width: Style.space(28)
                height: width
                radius: Style.space(4)
                color: root.fgFill(0.08)
                clip: true

                Image {
                  anchors.fill: parent
                  source: crow.modelData.img
                  fillMode: Image.PreserveAspectCrop
                  asynchronous: true
                  cache: true
                }
              }

              Column {
                id: ctextCol
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(0, parent.width - cnum.width - ctimeCol.width - parent.spacing * 2
                  - (cimgBox.visible ? cimgBox.width + parent.spacing : 0))
                spacing: Style.space(1)

                Label {
                  width: parent.width
                  text: crow.modelData.title
                  font.pixelSize: Style.font.bodySmall
                  font.bold: crow.current
                  wrapMode: Text.WordWrap
                  maximumLineCount: 2
                  lineHeight: 1.18
                  opacity: crow.current ? 1 : (crow.index < root.chapterIndex ? 0.55 : 0.85)
                }
              }

              Column {
                id: ctimeCol
                anchors.verticalCenter: parent.verticalCenter
                width: Math.max(cstartLbl.implicitWidth, cdurLbl.implicitWidth)
                spacing: Style.space(1)

                Label {
                  id: cstartLbl
                  anchors.right: parent.right
                  text: root.clock(crow.modelData.start)
                  font.pixelSize: Style.font.caption
                  font.bold: crow.current
                  opacity: crow.current ? 0.95 : 0.6
                }
                Label {
                  id: cdurLbl
                  anchors.right: parent.right
                  visible: crow.chapDur > 0
                  text: root.clock(crow.chapDur)
                  font.pixelSize: Style.font.caption
                  opacity: 0.4
                }
              }
            }

            MouseArea {
              id: cmouse
              anchors.fill: parent
              hoverEnabled: true
              enabled: root.canSeekTrack
              cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
              onClicked: root.seekTo(crow.modelData.start)
            }
          }
        }
      }
    }

    // The queue, and the library: two pages of one sheet, which slides up
    // over the dropdown like the others.
    Item {
      id: listsClip
      anchors.fill: column
      z: 2
      clip: true
      visible: root.listsShown > 0

      Item {
        width: listsClip.width
        height: listsClip.height
        y: (1 - root.listsShown) * height

        // The queue is a page of its own: it is cliamp's one queue, whatever
        // source its songs came from, so no source wheel sits over it.
        Item {
          id: queueBar
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          visible: root.listsTab === "queue"
          height: visible ? Math.max(queueClose.implicitHeight, queueTitle.implicitHeight) : 0

          Label {
            id: queueTitle
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: "Queue"
            font.pixelSize: Style.font.body
            font.bold: true
            color: root.themed ? root.themeAccent2 : root.themeFg
          }
          // Over to the library of the source the wheel is on.
          DropButton {
            anchors.right: queueClose.left
            anchors.rightMargin: Style.space(4)
            anchors.verticalCenter: parent.verticalCenter
            iconText: root.sourceIcon(root.pickedSource)
            text: root.libraryLabel
            tooltipText: root.sourceName(root.pickedSource) + ": " + root.libraryLabel.toLowerCase() + " (Y)"
            fontSize: Style.font.caption
            iconSize: Style.font.body
            horizontalPadding: Style.space(7)
            verticalPadding: Style.space(2)
            bordered: true
            foreground: root.themeFg
            accent: root.themeAccent
            onClicked: root.listsTab = "playlists"
          }
          DropButton {
            id: queueClose
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            iconText: "󰅖"
            iconSize: Math.round(Style.font.icon * 1.2)
            tooltipText: "Close"
            foreground: root.themeFg
            accent: root.themeAccent
            onClicked: root.listsOpen = false
          }
        }

        // Single-row browse header: source pill on the left (opens the
        // source popover), compact Import / Queue / Close on the right.
        Item {
          id: browseHeader
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          visible: root.listsTab === "playlists"
          height: visible ? Math.max(sourcePill.implicitHeight, browseClose.implicitHeight) : 0

          DropButton {
            id: sourcePill
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            iconText: root.sourceIcon(root.pickedSource)
            text: root.sourceName(root.pickedSource) + (root.sourcePopoverOpen ? " ▴" : " ▾")
            tooltipText: "Switch source (Ctrl+P, Tab, 1–9)"
            fontSize: Style.font.bodySmall
            iconSize: Style.font.body
            horizontalPadding: Style.space(8)
            verticalPadding: Style.space(3)
            bordered: true
            lit: root.sourcePopoverOpen
            foreground: root.themeFg
            accent: root.themeAccent
            onClicked: root.sourcePopoverOpen ? root.closeSourcePopover() : root.openSourcePopover(false)

            // Scroll over the pill to step through sources.
            MouseArea {
              anchors.fill: parent
              acceptedButtons: Qt.NoButton
              property real turned: 0
              onWheel: function(w) {
                turned += w.angleDelta.y !== 0 ? w.angleDelta.y : -w.angleDelta.x
                var steps = turned > 0 ? Math.floor(turned / 120) : Math.ceil(turned / 120)
                if (steps === 0) return
                turned -= steps * 120
                root.cycleSource(root.shownSources, root.pickedSource, steps > 0 ? -1 : 1)
              }
            }
          }

          // Podcasts: bring subscriptions over from another app.
          DropButton {
            id: importButton
            anchors.right: queueJump.left
            anchors.rightMargin: Style.space(4)
            anchors.verticalCenter: parent.verticalCenter
            visible: root.pickedSource === "podcast" && !root.openPlaylist && !root.searchMode
            iconText: String.fromCodePoint(0xF0220)
            tooltipText: "Import podcasts from OPML (Ctrl+O)"
            iconSize: Style.font.body
            horizontalPadding: Style.space(6)
            verticalPadding: Style.space(3)
            bordered: true
            enabled: !root.importBusy
            opacity: enabled ? 1 : 0.5
            foreground: root.themeFg
            accent: root.themeAccent
            onClicked: root.startImport()
          }

          DropButton {
            id: queueJump
            anchors.right: browseClose.left
            anchors.rightMargin: Style.space(4)
            anchors.verticalCenter: parent.verticalCenter
            iconText: "󰲸"
            tooltipText: "Queue (Q)"
            iconSize: Style.font.body
            horizontalPadding: Style.space(6)
            verticalPadding: Style.space(3)
            bordered: true
            foreground: root.themeFg
            accent: root.themeAccent
            onClicked: root.listsTab = "queue"
          }

          DropButton {
            id: browseClose
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            iconText: "󰅖"
            iconSize: Math.round(Style.font.icon * 1.2)
            tooltipText: "Close"
            foreground: root.themeFg
            accent: root.themeAccent
            onClicked: root.listsOpen = false
          }
        }

        // Unified omnibar: empty shows the source's library; typing searches
        // the source (or filters locally for non-searchable sources).
        Item {
          id: omnibar
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: browseHeader.bottom
          anchors.topMargin: visible ? Style.space(6) : 0
          visible: root.listsTab === "playlists" && !root.openPlaylist
          height: visible ? searchField.implicitHeight : 0

          TextField {
            id: searchField
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            rightPadding: searchClear.visible ? Style.space(26) : Style.space(8)
            placeholderText: root.searchPlaceholder
            foreground: root.themeFg
            accent: root.themeAccent
            font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Style.font.body
            onTextChanged: {
              root.searchQuery = text
              root.browseAlbum = null
              root.browseArtist = null
              root.listCursor = -1
            }
            onAccepted: {
              if (!root.currentSourceSearchable) {
                if (root.visiblePlaylists.length > 0) root.activateListRow(0)
                return
              }
              if (root.browseAlbum || root.browseArtist) {
                root.searchCursor = root.stepSearchCursor(1)
                if (root.searchCursor >= 0) escCatcher.forceActiveFocus()
                return
              }
              if (root.searchState !== "ready" || searchDebounce.running) return
              if (root.searchSongs.length > 0) {
                root.playNow(root.searchSongs[0])
                root.finishSearch()
              } else if (root.searchAlbums.length > 0) {
                root.openBrowse(root.searchAlbums[0])
              }
            }
            Keys.onTabPressed: function(event) {
              root.cycleSource(root.shownSources, root.pickedSource, (event.modifiers & Qt.ShiftModifier) ? -1 : 1)
              event.accepted = true
            }
            Keys.onBacktabPressed: function(event) {
              root.cycleSource(root.shownSources, root.pickedSource, -1)
              event.accepted = true
            }
            Keys.onEscapePressed: function(event) {
              root.goBack()
              if (!root.listsOpen || !root.searchMode) escCatcher.forceActiveFocus()
              event.accepted = true
            }
            Keys.onPressed: function(event) {
              var ctrl = !!(event.modifiers & Qt.ControlModifier)
              var alt = !!(event.modifiers & Qt.AltModifier)
              var shift = !!(event.modifiers & Qt.ShiftModifier)
              if (event.text === "/" && !ctrl && searchField.text === "") {
                root.listsOpen = false
                escCatcher.forceActiveFocus()
                event.accepted = true
              } else if (ctrl && event.key === Qt.Key_P) {
                if (!event.isAutoRepeat) root.openSourcePopover(false)
                event.accepted = true
              } else if (ctrl && event.key === Qt.Key_E) {
                if (!event.isAutoRepeat) root.openSourcePopover(true)
                event.accepted = true
              } else if (ctrl && event.key === Qt.Key_Q) {
                if (!event.isAutoRepeat) { root.listsTab = "queue"; escCatcher.forceActiveFocus() }
                event.accepted = true
              } else if (event.key >= Qt.Key_1 && event.key <= Qt.Key_9 && alt && !ctrl && !shift) {
                if (!event.isAutoRepeat) root.pickSourceNumber(event.key - Qt.Key_0)
                event.accepted = true
              } else if (ctrl && event.key === Qt.Key_S && root.openShowFeed !== "") {
                if (!event.isAutoRepeat) root.toggleSubscribe(root.openShowFeed)
                event.accepted = true
              }
            }
            Keys.onDownPressed: function(event) {
              if (root.searchMode) {
                root.searchCursor = root.stepSearchCursor(1)
                if (root.searchCursor >= 0) escCatcher.forceActiveFocus()
              } else if (root.activeListLength() > 0) {
                root.listCursor = 0
                escCatcher.forceActiveFocus()
              }
              event.accepted = true
            }
          }

          // Clear button inside the omnibar when there is text.
          Label {
            id: searchClear
            anchors.right: parent.right
            anchors.rightMargin: Style.space(8)
            anchors.verticalCenter: parent.verticalCenter
            visible: searchField.text !== ""
            text: "󰅖"
            font.pixelSize: Style.font.bodySmall
            opacity: searchClearMouse.containsMouse ? 1 : 0.55
            MouseArea {
              id: searchClearMouse
              anchors.fill: parent
              anchors.margins: -Style.space(4)
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                root.closeSearch()
                searchField.forceActiveFocus()
              }
            }
          }
        }

        // Compact recent-search chips shown right under the empty focused
        // omnibar so the library stays visible underneath.
        Column {
          id: recentStrip
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: omnibar.bottom
          anchors.topMargin: visible ? Style.space(6) : 0
          visible: root.showRecents
          height: visible ? implicitHeight : 0
          spacing: Style.space(4)

          Item {
            width: parent.width
            height: Style.space(14)

            Label {
              anchors.left: parent.left
              anchors.leftMargin: Style.space(2)
              anchors.verticalCenter: parent.verticalCenter
              text: "Recent"
              font.pixelSize: Style.font.caption
              font.capitalization: Font.AllUppercase
              font.letterSpacing: 1.4
              color: root.themed ? root.themeAccent2 : root.themeFg
              opacity: 0.75
            }
            Label {
              anchors.right: parent.right
              anchors.rightMargin: Style.space(2)
              anchors.verticalCenter: parent.verticalCenter
              text: "Clear"
              font.pixelSize: Style.font.caption
              opacity: clearRecent.containsMouse ? 1 : 0.5
              MouseArea {
                id: clearRecent
                anchors.fill: parent
                anchors.margins: -Style.space(4)
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: { root.clearRecents(); searchField.forceActiveFocus() }
              }
            }
          }

          Flow {
            width: parent.width
            spacing: Style.space(4)

            Repeater {
              model: root.showRecents ? root.shownRecents.slice(0, 6) : []

              Rectangle {
                id: rchip
                required property var modelData
                required property int index
                width: Math.min(parent.width, rchipRow.implicitWidth + Style.space(12))
                height: Style.space(22)
                radius: Style.space(4)
                color: Qt.rgba(root.themeAccent.r, root.themeAccent.g, root.themeAccent.b, rchipHover.hovered ? 0.2 : 0.1)
                border.width: 1
                border.color: Qt.rgba(root.themeAccent.r, root.themeAccent.g, root.themeAccent.b, rchipHover.hovered ? 0.45 : 0.2)

                HoverHandler { id: rchipHover }

                Row {
                  id: rchipRow
                  anchors.centerIn: parent
                  spacing: Style.space(4)

                  Label {
                    anchors.verticalCenter: parent.verticalCenter
                    text: rchip.modelData.q
                    font.pixelSize: Style.font.caption
                    maximumLineCount: 1
                    width: Math.min(implicitWidth, recentStrip.width - Style.space(34))
                  }
                  Label {
                    anchors.verticalCenter: parent.verticalCenter
                    visible: rchipHover.hovered
                    text: "󰅖"
                    font.pixelSize: Style.font.caption
                    opacity: rchipDel.containsMouse ? 1 : 0.6
                    MouseArea {
                      id: rchipDel
                      anchors.fill: parent
                      anchors.margins: -Style.space(3)
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: root.forgetSearch(rchip.index)
                    }
                  }
                }
                MouseArea {
                  anchors.left: parent.left
                  anchors.top: parent.top
                  anchors.bottom: parent.bottom
                  anchors.right: parent.right
                  anchors.rightMargin: rchipHover.hovered ? Style.space(18) : 0
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.useRecent(rchip.modelData.q)
                }
              }
            }
          }
        }

        Item {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: root.listsTab === "queue" ? queueBar.bottom
            : recentStrip.visible ? recentStrip.bottom
            : omnibar.visible ? omnibar.bottom
            : browseHeader.bottom
          anchors.topMargin: Style.space(8)
          anchors.bottom: parent.bottom

          // ---- the queue
          Item {
            anchors.fill: parent
            visible: root.listsTab === "queue"

            Label {
              anchors.centerIn: parent
              visible: root.queueState !== "ready" || root.queueTracks.length === 0
              text: root.queueState === "loading" || root.queueState === "idle" ? "Loading queue…"
                : root.queueState === "error" ? "Queue unavailable" : "Nothing in the queue"
              font.pixelSize: Style.font.bodySmall
              opacity: 0.6
            }

            ListView {
              id: queueList
              anchors.fill: parent
              visible: root.queueState === "ready"
              clip: true
              boundsBehavior: Flickable.StopAtBounds
              model: root.queueRows

              delegate: SheetTrackRow {
                id: qrow
                required property var modelData
                required property int index
                width: queueList.width
                track: modelData.track
                // Added to the queue: these play before the list carries on.
                number: modelData.waiting ? String.fromCodePoint(0xF0412) : String(modelData.at + 1)
                note: !modelData.waiting ? "" : modelData.first ? "Up next" : "Queued"
                numWidth: root.numColumn(root.queueTracks, "")
                current: modelData.at === root.queueIndex
                cursor: index === root.listCursor
                queueTools: true
                canMove: !modelData.waiting
                onActivated: root.playQueueRow(qrow.index)
                onRemoveRequested: root.removeQueueRow(qrow.index)
                onMoveRequested: function(by) { root.moveQueueRow(qrow.index, by) }
              }
            }
          }

          // ---- playlists
          Item {
            anchors.fill: parent
            visible: root.listsTab === "playlists"
            opacity: 1 - root.sourceSlide
            transform: Translate { x: root.sourceDir * root.sourceSlide * Style.space(40) }

            // The library, grouped the way Spotify sorts it.
            Item {
              anchors.fill: parent
              visible: !root.openPlaylist && !root.searchMode

              // An OPML import: how far along, then how it went.
              Rectangle {
                id: importBanner
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                visible: root.pickedSource === "podcast" && root.importState !== "idle" && root.importState !== "picking"
                height: visible ? importCol.implicitHeight + Style.space(12) : 0
                radius: Style.space(4)
                color: Qt.rgba(root.themeAccent.r, root.themeAccent.g, root.themeAccent.b, 0.10)
                border.width: 1
                border.color: Qt.rgba(root.themeAccent.r, root.themeAccent.g, root.themeAccent.b, 0.30)

                Column {
                  id: importCol
                  anchors.left: parent.left
                  anchors.right: importClose.left
                  anchors.leftMargin: Style.space(8)
                  anchors.rightMargin: Style.space(4)
                  anchors.verticalCenter: parent.verticalCenter
                  spacing: Style.space(3)

                  Label {
                    width: parent.width
                    text: root.importState === "reading" ? "Reading the file…"
                      : root.importState === "running" ? "Importing " + Math.min(root.importDone + 1, root.importTotal) + " of " + root.importTotal
                      : root.importState === "error" ? root.importMessage
                      : "Imported: " + root.importSummary
                    font.pixelSize: Style.font.caption
                    font.bold: true
                    wrapMode: Text.WordWrap
                    maximumLineCount: 2
                  }
                  Label {
                    width: parent.width
                    visible: text !== ""
                    text: root.importState === "running" ? root.importNow
                      : root.importState === "done" && root.importFailed.length > 0 ? "Not in cliamp's podcast directory: " + root.importFailed.join(", ")
                      : ""
                    font.pixelSize: Style.font.caption
                    opacity: 0.65
                  }
                  // Progress
                  Rectangle {
                    width: parent.width
                    height: Math.max(2, Style.space(3))
                    radius: height / 2
                    visible: root.importState === "running"
                    color: Qt.rgba(root.themeFg.r, root.themeFg.g, root.themeFg.b, 0.15)
                    Rectangle {
                      width: parent.width * (root.importTotal > 0 ? root.importDone / root.importTotal : 0)
                      height: parent.height
                      radius: parent.radius
                      color: root.themeAccent
                      Behavior on width { NumberAnimation { duration: Style.duration(200) } }
                    }
                  }
                }
                // Cancel while it runs; dismiss after.
                DropButton {
                  id: importClose
                  anchors.right: parent.right
                  anchors.top: parent.top
                  anchors.margins: Style.space(2)
                  visible: root.importState !== "reading"
                  iconText: "󰅖"
                  tooltipText: root.importState === "running" ? "Stop importing" : "Dismiss"
                  foreground: root.themeFg
                  accent: root.themeAccent
                  onClicked: root.importState === "running" ? root.cancelImport() : (root.importState = "idle")
                }
              }

              SetupCard {
                id: librarySetup
                anchors.centerIn: parent
                width: parent.width * 0.86
                source: root.pickedSource
                visible: shown && !root.podLatestView
              }

              // Podcasts root view: Latest episodes first, with a button at the
              // top to open all subscribed shows.
              Column {
                id: podLatestCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.top: importBanner.visible ? importBanner.bottom : parent.top
                anchors.topMargin: importBanner.visible ? Style.space(6) : 0
                visible: root.podLatestView
                spacing: Style.space(6)

                // Open all subscribed shows (cover wall + top shows).
                Item {
                  id: allShowsRow
                  width: parent.width
                  height: Style.space(30)

                  HoverHandler { id: allShowsHover }
                  Rectangle {
                    anchors.fill: parent
                    radius: Style.space(4)
                    color: root.themeAccent
                    opacity: root.listCursor === 0 ? 0.22 : (allShowsHover.hovered ? 0.12 : 0.06)
                  }
                  Label {
                    id: allShowsIcon
                    anchors.left: parent.left
                    anchors.leftMargin: Style.space(8)
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.sourceIcon("podcast")
                    font.pixelSize: Style.font.body
                    color: root.themeAccent
                  }
                  Label {
                    anchors.left: allShowsIcon.right
                    anchors.leftMargin: Style.space(8)
                    anchors.right: allShowsRight.left
                    anchors.verticalCenter: parent.verticalCenter
                    text: "Your shows"
                    font.pixelSize: Style.font.bodySmall
                  }
                  Row {
                    id: allShowsRight
                    anchors.right: parent.right
                    anchors.rightMargin: Style.space(8)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(6)

                    Label {
                      anchors.verticalCenter: parent.verticalCenter
                      text: String(Object.keys(root.podcastSubs).length)
                      font.pixelSize: Style.font.caption
                      opacity: 0.5
                    }
                    Label {
                      anchors.verticalCenter: parent.verticalCenter
                      text: "›"
                      font.pixelSize: Style.font.body
                      opacity: 0.5
                    }
                  }
                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.podShowsOpen = true
                  }
                }

                // Section label + loading spinner / refresh + Hide played toggle.
                Item {
                  id: latestToolbar
                  width: parent.width
                  height: Math.max(latestHeading.implicitHeight, latestHideBtn.implicitHeight)

                  Row {
                    anchors.left: parent.left
                    anchors.leftMargin: Style.space(2)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(6)

                    Label {
                      id: latestHeading
                      anchors.verticalCenter: parent.verticalCenter
                      text: "Latest episodes"
                      font.pixelSize: Style.font.caption
                      font.capitalization: Font.AllUppercase
                      font.letterSpacing: 1.5
                      color: root.themed ? root.themeAccent2 : root.themeFg
                      opacity: 0.8
                    }
                    Item {
                      width: Style.space(14)
                      height: Style.space(14)
                      anchors.verticalCenter: parent.verticalCenter

                      Label {
                        id: latestSpinIcon
                        anchors.centerIn: parent
                        text: String.fromCodePoint(0xF0453)
                        font.pixelSize: Style.font.caption
                        color: root.latestLoading ? root.themeAccent : root.themeFg
                        opacity: root.latestLoading ? 0.9 : (latestRefreshMouse.containsMouse ? 0.85 : 0.4)
                        rotation: 0
                        NumberAnimation on rotation {
                          from: 0
                          to: 360
                          duration: Style.duration(900)
                          loops: Animation.Infinite
                          running: root.latestLoading && root.podLatestView && !Style.reduceMotion
                          onRunningChanged: if (!running) latestSpinIcon.rotation = 0
                        }
                      }
                      MouseArea {
                        id: latestRefreshMouse
                        anchors.fill: parent
                        anchors.margins: -Style.space(4)
                        hoverEnabled: true
                        enabled: !root.latestLoading
                        cursorShape: Qt.PointingHandCursor
                        onClicked: root.loadLatest()
                      }
                    }
                  }
                  DropButton {
                    id: latestHideBtn
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.latestState === "ready"
                    horizontalPadding: Style.space(6)
                    verticalPadding: Style.space(2)
                    fontSize: Style.font.caption
                    iconSize: Style.font.bodySmall
                    bordered: true
                    lit: root.podHidePlayed
                    iconText: String.fromCodePoint(root.podHidePlayed ? 0xF0209 : 0xF0208)
                    text: root.podHidePlayed ? "Played hidden" : "Hide played"
                    onClicked: root.toggleHidePlayed()
                  }
                }

                Item {
                  width: parent.width
                  height: podLatestCol.height - allShowsRow.height - latestToolbar.height - podLatestCol.spacing * 2

                  Column {
                    anchors.centerIn: parent
                    width: parent.width - Style.space(20)
                    visible: root.latestState !== "ready" || root.latestShown.length === 0
                    spacing: Style.space(6)

                    Label {
                      id: latestEmptySpin
                      anchors.horizontalCenter: parent.horizontalCenter
                      visible: root.latestState === "loading" || root.latestState === "idle"
                      text: String.fromCodePoint(0xF0453)
                      font.pixelSize: Style.font.subtitle
                      color: root.themeAccent
                      opacity: 0.85
                      rotation: 0
                      NumberAnimation on rotation {
                        from: 0
                        to: 360
                        duration: Style.duration(900)
                        loops: Animation.Infinite
                        running: latestEmptySpin.visible && root.podLatestView && !Style.reduceMotion
                        onRunningChanged: if (!running) latestEmptySpin.rotation = 0
                      }
                    }
                    Label {
                      width: parent.width
                      horizontalAlignment: Text.AlignHCenter
                      wrapMode: Text.WordWrap
                      text: root.latestState === "loading" || root.latestState === "idle" ? "Checking your shows for new episodes…"
                        : root.latestState === "error" ? "Couldn't read your shows"
                        : root.latestEpisodes.length > 0 ? "All caught up. Show played to see them again."
                        : "No episodes yet"
                      font.pixelSize: Style.font.bodySmall
                      opacity: 0.6
                    }
                  }

                  ListView {
                    id: latestList
                    anchors.fill: parent
                    visible: root.latestState === "ready" && root.latestShown.length > 0
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.latestShown

                    delegate: SheetTrackRow {
                      id: ltrow
                      required property var modelData
                      required property int index
                      width: latestList.width
                      track: modelData
                      number: String(index + 1)
                      numWidth: Style.space(58)
                      current: modelData.path === root.currentPath
                      cursor: index + 1 === root.listCursor
                      queueAdd: true
                      showArt: true
                      art: root.episodeArt(modelData)
                      onActivated: root.activateListRow(ltrow.index + 1)
                    }
                  }
                }
              }

              // Back bar when viewing "Your shows" from Latest episodes.
              Item {
                id: showsBackBar
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: importBanner.visible ? importBanner.bottom : parent.top
                anchors.topMargin: importBanner.visible ? Style.space(6) : 0
                visible: !root.podLatestView && root.pickedSource === "podcast" && root.podShowsOpen && root.hasPodcastSubs
                height: visible ? Style.space(26) : 0

                DropButton {
                  id: showsBackBtn
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  iconText: "󰁍"
                  tooltipText: "Back to latest episodes"
                  foreground: root.themeFg
                  accent: root.themeAccent
                  onClicked: root.podShowsOpen = false
                }
                Label {
                  anchors.left: showsBackBtn.right
                  anchors.leftMargin: Style.space(6)
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  text: "Your shows"
                  font.pixelSize: Style.font.body
                  font.bold: true
                  color: root.themed ? root.themeAccent2 : root.themeFg
                }
              }

              Column {
                anchors.centerIn: parent
                width: parent.width - Style.space(20)
                visible: !root.podLatestView && !librarySetup.shown && (root.playlistsState !== "ready" || root.visiblePlaylists.length === 0)
                spacing: Style.space(6)

                Label {
                  id: playlistsSpin
                  anchors.horizontalCenter: parent.horizontalCenter
                  visible: root.playlistsState === "loading" || root.playlistsState === "idle"
                  text: String.fromCodePoint(0xF0453)
                  font.pixelSize: Style.font.subtitle
                  color: root.themeAccent
                  opacity: 0.85
                  rotation: 0
                  NumberAnimation on rotation {
                    from: 0
                    to: 360
                    duration: Style.duration(900)
                    loops: Animation.Infinite
                    running: playlistsSpin.visible && root.listsOpen && root.listsTab === "playlists" && !root.searchMode && !root.openPlaylist && !Style.reduceMotion
                    onRunningChanged: if (!running) playlistsSpin.rotation = 0
                  }
                }
                Label {
                  width: parent.width
                  horizontalAlignment: Text.AlignHCenter
                  wrapMode: Text.WordWrap
                  text: root.playlistsState === "loading" || root.playlistsState === "idle" ? "Loading " + root.libraryLabel.toLowerCase() + "…"
                    : root.playlistsState === "error" ? root.libraryLabel + " unavailable"
                    : root.filterQuery !== "" ? "No matches" : "No " + root.libraryLabel.toLowerCase()
                  font.pixelSize: Style.font.bodySmall
                  opacity: 0.6
                }
              }

              ListView {
                id: playlistList
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.top: showsBackBar.visible ? showsBackBar.bottom
                  : importBanner.visible ? importBanner.bottom : parent.top
                anchors.topMargin: (showsBackBar.visible || importBanner.visible) ? Style.space(6) : 0
                visible: !root.podLatestView && root.playlistsState === "ready" && root.visiblePlaylists.length > 0
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: root.podHead > 0 && root.filterQuery === "" ? root.visiblePlaylists.slice(root.podHead) : root.visiblePlaylists
                section.property: "section"

                // The grid above the rows gets its height once its tiles
                // exist: a list that was at its top stays at its top.
                property real originWas: 0
                onOriginYChanged: {
                  if (Math.abs(contentY - originWas) < 1) contentY = originY
                  originWas = originY
                }

                function showTile(i) {
                  var h = headerItem
                  var t = h ? h.tileAt(i) : null
                  if (!t) return
                  var top = h.y + t.mapToItem(h, 0, 0).y, bottom = top + t.height
                  if (top < contentY) contentY = Math.max(originY, top - Style.space(4))
                  else if (bottom > contentY + height) contentY = bottom - height + Style.space(4)
                }

                // Subscribed podcasts: a grid of their artwork.
                header: Column {
                  id: podGrid
                  width: playlistList.width
                  visible: root.podHead > 0
                  height: visible ? implicitHeight : 0
                  function tileAt(i) { return podTiles.itemAt(i) }

                  Label {
                    width: parent.width
                    topPadding: Style.space(8)
                    bottomPadding: Style.space(6)
                    text: "Subscriptions"
                    font.pixelSize: Style.font.caption
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: 1.5
                    color: root.themed ? root.themeAccent2 : root.themeFg
                    opacity: 0.8
                  }
                  Grid {
                    id: podGridBox
                    columns: root.podGridCols
                    columnSpacing: Style.space(8)
                    rowSpacing: Style.space(8)
                    readonly property real tileW: Math.floor((podGrid.width - (columns - 1) * columnSpacing) / columns)

                    Repeater {
                      id: podTiles
                      model: root.podGridCount > 0 ? root.playlists.slice(root.podGridStart, root.podHead) : []

                      Item {
                        id: tile
                        required property var modelData
                        required property int index
                        readonly property string feed: String(modelData.id).slice(2)
                        readonly property bool picked: root.listCursor === index + root.podGridStart
                        // Artwork is fetched as a tile nears the view, not
                        // for the whole grid at once.
                        readonly property real topY: podGrid.y + podGridBox.y + y
                        readonly property bool inView: topY + height > playlistList.contentY - playlistList.height
                          && topY < playlistList.contentY + playlistList.height * 2
                        property bool seen: false
                        onInViewChanged: if (inView) seen = true
                        Component.onCompleted: if (inView) seen = true
                        width: podGridBox.tileW
                        height: tileArt.height + tileName.implicitHeight + Style.space(3)

                        HoverHandler { id: tileHover }
                        Rectangle {
                          id: tileArt
                          width: parent.width
                          height: width
                          color: root.fgFill(0.08)

                          Label {
                            anchors.centerIn: parent
                            visible: tileImage.status !== Image.Ready
                            text: root.sourceIcon("podcast")
                            font.pixelSize: Math.round(parent.width * 0.36)
                            opacity: 0.3
                          }
                          SizedImage {
                            id: tileImage
                            anchors.fill: parent
                            crop: true
                            url: tile.seen ? root.podArtFor(tile.feed) : ""
                            opacity: status === Image.Ready ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: Style.duration(220) } }
                          }
                          // The tile the pointer or the keyboard is on, or a
                          // subtle 1px hairline at rest so dark covers separate cleanly.
                          Rectangle {
                            anchors.fill: parent
                            color: "transparent"
                            border.color: (tile.picked || tileHover.hovered)
                              ? root.themeAccent
                              : (root.lightUi ? Qt.rgba(0, 0, 0, 0.10) : Qt.rgba(1, 1, 1, 0.12))
                            border.width: tile.picked ? Math.max(2, Style.space(2)) : 1
                          }
                        }
                        ScrollLabel {
                          id: tileName
                          anchors.top: tileArt.bottom
                          anchors.topMargin: Style.space(3)
                          width: parent.width
                          text: tile.modelData.name
                          active: tile.picked || tileHover.hovered
                          font.pixelSize: Style.font.caption
                          opacity: tile.picked || tileHover.hovered ? 1 : 0.75
                        }
                        MouseArea {
                          anchors.fill: parent
                          cursorShape: Qt.PointingHandCursor
                          onClicked: root.openPlaylistTracks(tile.modelData)
                        }
                        // Unsubscribe, on the tile the pointer or keyboard is on.
                        Rectangle {
                          anchors.fill: tileSub
                          visible: tileSub.visible
                          radius: Style.space(4)
                          color: root.themeBottom
                          opacity: 0.85
                        }
                        SubToggle {
                          id: tileSub
                          anchors.top: tileArt.top
                          anchors.right: tileArt.right
                          anchors.margins: Style.space(3)
                          feed: tile.feed
                          visible: feed !== "" && (tileHover.hovered || tile.picked)
                        }
                      }
                    }
                  }
                  Item { width: 1; height: Style.space(6) }
                }
                // The label sits in an Item: an eliding Text whose own height
                // is bound to its implicitHeight reports a binding loop.
                section.delegate: Item {
                  required property string section
                  width: playlistList.width
                  visible: section !== ""
                  height: section !== "" ? sectionLabel.implicitHeight : 0
                  Label {
                    id: sectionLabel
                    width: parent.width
                    topPadding: Style.space(8)
                    bottomPadding: Style.space(3)
                    text: parent.section
                    font.pixelSize: Style.font.caption
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: 1.5
                    color: root.themed ? root.themeAccent2 : root.themeFg
                    opacity: 0.8
                  }
                }

                delegate: Item {
                  id: plrow
                  required property var modelData
                  required property int index
                  // Its place among all the rows, the grid's tiles before it.
                  readonly property int at: index + root.podHead
                  width: playlistList.width
                  height: Style.space(24)

                  HoverHandler { id: plHover }
                  Rectangle {
                    anchors.fill: parent
                    radius: Style.space(4)
                    color: root.themeAccent
                    opacity: root.listCursor === plrow.at ? 0.22 : (plHover.hovered ? 0.08 : 0)
                  }
                  ScrollLabel {
                    anchors.left: parent.left
                    anchors.leftMargin: Style.space(6)
                    anchors.right: plSubRow.visible ? plSubRow.left : plStarRow.visible ? plStarRow.left : plCount.left
                    anchors.rightMargin: Style.space(6)
                    anchors.verticalCenter: parent.verticalCenter
                    text: plrow.modelData.name
                    active: root.listCursor === plrow.at || plHover.hovered
                    font.pixelSize: Style.font.bodySmall
                  }
                  Label {
                    id: plCount
                    anchors.right: parent.right
                    anchors.rightMargin: Style.space(6)
                    anchors.verticalCenter: parent.verticalCenter
                    text: plrow.modelData.count > 0 ? String(plrow.modelData.count) : ""
                    font.pixelSize: Style.font.caption
                    opacity: 0.5
                  }
                  MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.openPlaylistTracks(plrow.modelData)
                  }
                  // A radio station: star it without playing it.
                  StarToggle {
                    id: plStarRow
                    anchors.right: plCount.left
                    anchors.rightMargin: Style.space(2)
                    anchors.verticalCenter: parent.verticalCenter
                    visible: plrow.modelData.provider === "radio" && plrow.modelData.fav !== undefined
                    isOn: plrow.modelData.fav === true
                    onClicked: root.toggleStation(plrow.modelData)
                  }
                  // A podcast show: subscribe without opening it.
                  SubToggle {
                    id: plSubRow
                    anchors.right: plCount.left
                    anchors.rightMargin: Style.space(2)
                    anchors.verticalCenter: parent.verticalCenter
                    feed: plrow.modelData.provider === "podcast" && /^[cf]:https?:/.test(plrow.modelData.id)
                      ? plrow.modelData.id.slice(2) : ""
                    // Only on the row the pointer or the cursor is on: a
                    // column of them is noise, and easy to click by mistake.
                    visible: feed !== "" && (plHover.hovered || root.listCursor === plrow.at)
                  }
                }
              }
            }

            // One playlist's tracks.
            Column {
              anchors.fill: parent
              visible: !!root.openPlaylist && !root.searchMode
              spacing: Style.space(4)

              Item {
                id: plHead
                width: parent.width
                height: Style.space(26)

                DropButton {
                  id: plBack
                  anchors.left: parent.left
                  anchors.verticalCenter: parent.verticalCenter
                  iconText: "󰁍"
                  tooltipText: "Back to " + root.libraryLabel.toLowerCase()
                  foreground: root.themeFg
                  accent: root.themeAccent
                  onClicked: root.openPlaylist = null
                }
                SubscribeButton {
                  id: plSub
                  anchors.right: plPlay.left
                  anchors.rightMargin: Style.space(4)
                  anchors.verticalCenter: parent.verticalCenter
                  feed: root.openPlaylist && root.openPlaylist.provider === "podcast" && !root.latestOpen
                    ? String(root.openPlaylist.id).replace(/^[cf]:/, "") : ""
                }
                Label {
                  anchors.left: plBack.right
                  anchors.leftMargin: Style.space(6)
                  anchors.right: plSub.visible ? plSub.left : plPlay.visible ? plPlay.left : parent.right
                  anchors.rightMargin: Style.space(6)
                  anchors.verticalCenter: parent.verticalCenter
                  text: root.openPlaylist ? root.openPlaylist.name : ""
                  font.pixelSize: Style.font.body
                  font.bold: true
                  color: root.themed ? root.themeAccent2 : root.themeFg
                }
                DropButton {
                  id: plPlay
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  iconText: "󰐊"
                  tooltipText: "Play all"
                  visible: !root.latestOpen
                  foreground: root.themeFg
                  accent: root.themeAccent
                  enabled: root.playlistTracksState === "ready" && root.playlistTracks.length > 0
                  onClicked: root.playPlaylist(root.openPlaylist, 0)
                }
              }

              // A show's page: hide what's been played, or mark it all.
              Row {
                id: epTools
                visible: root.showOpen && root.playlistTracksState === "ready"
                spacing: Style.space(4)
                DropButton {
                  horizontalPadding: Style.space(6)
                  verticalPadding: Style.space(2)
                  fontSize: Style.font.caption
                  iconSize: Style.font.body
                  bordered: true
                  lit: root.podHidePlayed
                  iconText: String.fromCodePoint(root.podHidePlayed ? 0xF0209 : 0xF0208)
                  text: root.podHidePlayed ? "Played hidden" : "Hide played"
                  onClicked: root.toggleHidePlayed()
                }
                DropButton {
                  horizontalPadding: Style.space(6)
                  verticalPadding: Style.space(2)
                  fontSize: Style.font.caption
                  iconSize: Style.font.body
                  bordered: true
                  iconText: String.fromCodePoint(0xF012D)
                  visible: !root.latestOpen
                  text: root.showAllPlayed(root.showFeed) ? "Unmark all" : "Mark all played"
                  tooltipText: "M marks one episode, Shift+M it and all older"
                  onClicked: root.toggleShowPlayed(root.showFeed)
                }
              }

              // Search within the open podcast's episodes (auto-loads older pages).
              Item {
                id: epSearchWrap
                width: parent.width
                visible: root.showOpen
                height: visible ? epSearchField.implicitHeight : 0

                TextField {
                  id: epSearchField
                  anchors.fill: parent
                  rightPadding: epClear.visible ? (epCount.implicitWidth + Style.space(32)) : Style.space(8)
                  placeholderText: root.latestOpen ? "Filter episodes…" : "Search episodes…"
                  foreground: root.themeFg
                  accent: root.themeAccent
                  font.family: root.bar ? root.bar.fontFamily : Style.font.family
                  font.pixelSize: Style.font.bodySmall
                  onTextChanged: root.epSearchText = text
                  onAccepted: {
                    if (root.plShown.length > 0) {
                      root.activateListRow(0)
                      escCatcher.forceActiveFocus()
                    }
                  }
                  Keys.onEscapePressed: function(event) {
                    if (text !== "") {
                      text = ""
                      root.epSearchText = ""
                    }
                    escCatcher.forceActiveFocus()
                    event.accepted = true
                  }
                  Keys.onDownPressed: function(event) {
                    if (root.plShown.length > 0) {
                      root.listCursor = 0
                      escCatcher.forceActiveFocus()
                    }
                    event.accepted = true
                  }
                  Keys.onPressed: function(event) {
                    var shift = !!(event.modifiers & Qt.ShiftModifier)
                    if (shift && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                      if (root.plShown.length > 0) root.addToQueue(root.plShown[0])
                      event.accepted = true
                    }
                  }
                }

                Label {
                  id: epCount
                  anchors.right: epClear.left
                  anchors.rightMargin: Style.space(6)
                  anchors.verticalCenter: parent.verticalCenter
                  visible: root.epQuery !== ""
                  text: plMoreProc.running
                    ? (root.playlistLoaded + "/" + root.playlistTotal + "…")
                    : String(root.plShown.length)
                  font.pixelSize: Style.font.caption
                  opacity: 0.55
                }

                Label {
                  id: epClear
                  anchors.right: parent.right
                  anchors.rightMargin: Style.space(8)
                  anchors.verticalCenter: parent.verticalCenter
                  visible: epSearchField.text !== ""
                  text: "󰅖"
                  font.pixelSize: Style.font.bodySmall
                  opacity: epClearMouse.containsMouse ? 1 : 0.55
                  MouseArea {
                    id: epClearMouse
                    anchors.fill: parent
                    anchors.margins: -Style.space(4)
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                      epSearchField.text = ""
                      root.epSearchText = ""
                      epSearchField.forceActiveFocus()
                    }
                  }
                }
              }

              Item {
                width: parent.width
                height: parent.height - plHead.height - parent.spacing
                  - (epTools.visible ? epTools.height + parent.spacing : 0)
                  - (epSearchWrap.visible ? epSearchWrap.height + parent.spacing : 0)

                Label {
                  anchors.centerIn: parent
                  visible: root.playlistTracksState !== "ready" || root.plShown.length === 0
                  width: parent.width - Style.space(20)
                  horizontalAlignment: Text.AlignHCenter
                  wrapMode: Text.WordWrap
                  text: root.playlistTracksState === "loading" ? (root.latestOpen ? "Checking your shows for new episodes…" : "Loading tracks…")
                    : root.playlistTracksState === "error" ? (root.latestOpen ? "Couldn't read your shows" : "Couldn't load the tracks")
                    : root.epQuery !== "" ? (plMoreProc.running ? "Searching " + root.playlistLoaded + " of " + root.playlistTotal + " episodes…" : "No matching episodes")
                    : root.latestOpen && root.playlistTracks.length > 0 ? "All caught up. Show played to see them again."
                    : root.openPlaylist && root.openPlaylist.provider === "spotify" ? "Spotify doesn't share this playlist's tracks with cliamp"
                    : root.showOpen && root.playlistTracks.length > 0 ? "All played. Scroll for older ones, or show played."
                    : "Nothing in here yet"
                  font.pixelSize: Style.font.bodySmall
                  opacity: 0.6
                }

                ListView {
                  id: plTrackList
                  anchors.fill: parent
                  visible: root.playlistTracksState === "ready"
                  clip: true
                  boundsBehavior: Flickable.StopAtBounds
                  model: root.plShown
                  // Older episodes as the end comes into view.
                  onAtYEndChanged: if (atYEnd) root.loadMoreEpisodes()
                  onContentHeightChanged: if (atYEnd) root.loadMoreEpisodes()

                  delegate: SheetTrackRow {
                    id: ptrow
                    required property var modelData
                    required property int index
                    width: plTrackList.width
                    track: modelData
                    number: String(index + 1)
                    numWidth: root.showOpen ? Style.space(58) : root.numColumn(root.plShown, "")
                    current: modelData.path === root.currentPath
                    cursor: index === root.listCursor
                    queueAdd: true
                    // Every show's episodes together: each with its show's cover.
                    showArt: root.latestOpen
                    art: root.latestOpen ? root.episodeArt(modelData) : ""
                    onActivated: root.activateListRow(ptrow.index)
                  }
                }
              }
            }

            // Unified search results, artist page and album/show tracklist
            Item {
              anchors.fill: parent
              visible: root.searchMode

              // Status line: hint, loading, nothing found, error
              SetupCard {
                id: searchSetup
                anchors.centerIn: parent
                width: parent.width * 0.86
                source: root.searchSource
                visible: shown && !root.browseAlbum && !root.browseArtist
              }

              Label {
                anchors.centerIn: parent
                width: parent.width
                horizontalAlignment: Text.AlignHCenter
                visible: !searchSetup.visible && !root.browseAlbum && (root.browseArtist
                  ? root.artistState !== "ready"
                  : (root.searchState !== "ready" || root.searchRows.length === 0))
                text: root.browseArtist
                  ? (root.artistState === "loading" ? "Loading " + root.browseArtist.name + "…" : "Nothing found for " + root.browseArtist.name)
                  : root.searchState === "loading" ? "Searching…"
                  : root.searchState === "error" ? "Search failed"
                  : root.searchState === "ready" ? "Nothing found"
                  : root.searchHint
                font.pixelSize: Style.font.bodySmall
                opacity: 0.6
              }

              // Results: songs, then albums
              ListView {
                id: resultsList
                anchors.fill: parent
                visible: !root.browseAlbum && (root.browseArtist ? root.artistState === "ready" : root.searchState === "ready")
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: root.browseArtist ? root.artistRows : root.searchRows

                delegate: Item {
                  id: res
                  required property var modelData
                  required property int index
                  readonly property string kind: modelData.kind
                  readonly property var it: modelData.item
                  width: resultsList.width
                  readonly property bool isEntry: kind === "song" || kind === "album" || kind === "artist"
                  height: kind === "header" ? Style.space(20)
                    : kind === "artisthead" ? Style.space(28)
                    : Style.space(kind === "album" ? 36 : 32)

                  // Artist page title, with a back arrow to the results
                  Item {
                    visible: res.kind === "artisthead"
                    anchors.fill: parent

                    DropButton {
                      id: artistBack
                      anchors.left: parent.left
                      anchors.verticalCenter: parent.verticalCenter
                      iconText: "󰁍"
                      tooltipText: "Back to results"
                      foreground: root.themeFg
                      accent: root.themeAccent
                      onClicked: root.browseArtist = null
                    }
                    Label {
                      anchors.left: artistBack.right
                      anchors.leftMargin: Style.space(6)
                      anchors.right: parent.right
                      anchors.verticalCenter: parent.verticalCenter
                      text: res.kind === "artisthead" ? res.modelData.label : ""
                      font.pixelSize: Style.font.subtitle
                      font.weight: Font.Black
                      color: root.themed ? root.themeAccent2 : root.themeFg
                    }
                  }

                  Label {
                    visible: res.kind === "header"
                    anchors.left: parent.left
                    anchors.leftMargin: Style.space(4)
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: Style.space(2)
                    text: res.kind === "header" ? res.modelData.label : ""
                    font.pixelSize: Style.font.caption
                    font.capitalization: Font.AllUppercase
                    font.letterSpacing: 1.5
                    color: root.themed ? root.themeAccent2 : root.themeFg
                    opacity: 0.8
                  }

                  Rectangle {
                    visible: res.isEntry
                    anchors.fill: parent
                    radius: Style.space(4)
                    color: root.themeAccent
                    opacity: !root.browseAlbum && root.searchCursor === res.index ? 0.2 : (resMouse.containsMouse ? 0.10 : 0)
                  }

                  // Album thumbnail, or a note glyph for songs
                  Item {
                    id: thumb
                    visible: res.isEntry
                    anchors.left: parent.left
                    anchors.leftMargin: Style.space(4)
                    anchors.verticalCenter: parent.verticalCenter
                    width: Style.space(res.kind === "album" ? 28 : 18)
                    height: width

                    SizedImage {
                      anchors.fill: parent
                      crop: true
                      visible: res.kind === "album" && url != ""
                      url: res.kind === "album" && res.it ? res.it.art : ""
                    }
                    Label {
                      anchors.centerIn: parent
                      visible: res.kind === "song" || res.kind === "artist"
                      text: res.kind === "artist" ? "󰀄" : res.it && res.it.live ? root.sourceIcon("radio") : "♪"
                      font.pixelSize: Style.font.body
                      opacity: 0.5
                    }
                  }

                  Column {
                    visible: res.isEntry
                    anchors.left: thumb.right
                    anchors.leftMargin: Style.space(8)
                    anchors.right: resSub.visible ? resSub.left : resStar.visible ? resStar.left : resAdd.visible ? resAdd.left : resDur.left
                    anchors.rightMargin: Style.space(6)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: Style.space(1)

                    ScrollLabel {
                      width: parent.width
                      text: !res.it ? "" : res.kind === "artist" ? res.it.name : res.it.title
                      active: (!root.browseAlbum && root.searchCursor === res.index) || resHover.hovered
                      font.pixelSize: Style.font.bodySmall
                      font.bold: true
                    }
                    Label {
                      width: parent.width
                      text: !res.it ? ""
                        : res.kind === "artist" ? "Artist"
                        : res.kind === "album" ? res.it.artist + (res.it.year > 0 ? " · " + res.it.year : "")
                        : res.it.live ? root.stationNote(res.it)
                        : [res.it.artist, res.it.album].filter(function(s) { return !!s }).join(" · ")
                      font.pixelSize: Style.font.caption
                      opacity: 0.6
                    }
                  }

                  Label {
                    id: resDur
                    anchors.right: parent.right
                    anchors.rightMargin: Style.space(4)
                    anchors.verticalCenter: parent.verticalCenter
                    visible: res.isEntry
                    text: res.kind === "song" && res.it && res.it.duration > 0 ? root.clock(res.it.duration)
                      : res.kind === "album" || res.kind === "artist" ? "›" : ""
                    font.pixelSize: res.kind === "album" || res.kind === "artist" ? Style.font.body : Style.font.caption
                    opacity: resAdd.visible ? 0 : 0.5
                  }
                  HoverHandler { id: resHover }

                  MouseArea {
                    id: resMouse
                    anchors.fill: parent
                    enabled: res.isEntry
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: {
                      if (res.kind === "song") {
                        root.playNow(res.it)
                        root.finishSearch()
                      }
                      else if (res.kind === "album") root.openBrowse(res.it)
                      else if (res.kind === "artist") root.openArtist(res.it)
                    }
                  }

                  // A song: add it to the queue without playing it. In place of
                  // the length while the row is hovered or picked.
                  QueueAdd {
                    id: resAdd
                    anchors.right: parent.right
                    anchors.rightMargin: Style.space(2)
                    anchors.verticalCenter: parent.verticalCenter
                    track: res.kind === "song" ? res.it : null
                    visible: res.kind === "song" && root.queueable(res.it)
                      && (resHover.hovered || (!root.browseAlbum && root.searchCursor === res.index) || done)
                  }
                  // A radio station: star it without playing it.
                  StarToggle {
                    id: resStar
                    anchors.right: resDur.left
                    anchors.rightMargin: Style.space(2)
                    anchors.verticalCenter: parent.verticalCenter
                    visible: res.kind === "song" && !!res.it && res.it.live === true
                    isOn: visible && root.isFavStation(res.it.path)
                    onClicked: root.toggleSearchStation(res.it)
                  }
                  // A podcast show: subscribe without opening it.
                  SubToggle {
                    id: resSub
                    anchors.right: resDur.left
                    anchors.rightMargin: Style.space(2)
                    anchors.verticalCenter: parent.verticalCenter
                    feed: res.kind === "album" && res.it && res.it.provider === "podcast" ? String(res.it.id) : ""
                  }
                }
              }

              // An album's tracklist, opened from the results
              Column {
                anchors.fill: parent
                visible: !!root.browseAlbum
                spacing: Style.space(4)

                Item {
                  id: browseHead
                  width: parent.width
                  height: Style.space(26)

                  DropButton {
                    id: browseBack
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    iconText: "󰁍"
                    tooltipText: "Back to results"
                    foreground: root.themeFg
                    accent: root.themeAccent
                    onClicked: root.browseAlbum = null
                  }
                  SubscribeButton {
                    id: browseSub
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    feed: root.browseAlbum && root.browseAlbum.provider === "podcast" ? String(root.browseAlbum.id) : ""
                  }
                  Label {
                    anchors.left: browseBack.right
                    anchors.leftMargin: Style.space(6)
                    anchors.right: browseSub.visible ? browseSub.left : parent.right
                    anchors.rightMargin: browseSub.visible ? Style.space(6) : 0
                    anchors.verticalCenter: parent.verticalCenter
                    text: root.browseAlbum ? root.browseAlbum.title : ""
                    font.pixelSize: Style.font.body
                    font.bold: true
                    color: root.themed ? root.themeAccent2 : root.themeFg
                  }
                }

                // Search within a podcast opened from search results.
                Item {
                  id: browseEpSearchWrap
                  width: parent.width
                  visible: root.browseIsPodcast
                  height: visible ? browseEpSearchField.implicitHeight : 0

                  TextField {
                    id: browseEpSearchField
                    anchors.fill: parent
                    rightPadding: browseEpClear.visible ? (browseEpCount.implicitWidth + Style.space(32)) : Style.space(8)
                    placeholderText: "Search episodes…"
                    foreground: root.themeFg
                    accent: root.themeAccent
                    font.family: root.bar ? root.bar.fontFamily : Style.font.family
                    font.pixelSize: Style.font.bodySmall
                    onTextChanged: root.browseEpSearchText = text
                    onAccepted: {
                      if (root.browseShown.length > 0) {
                        root.activateSearchRow(0)
                      }
                    }
                    Keys.onEscapePressed: function(event) {
                      if (text !== "") {
                        text = ""
                        root.browseEpSearchText = ""
                      }
                      escCatcher.forceActiveFocus()
                      event.accepted = true
                    }
                    Keys.onDownPressed: function(event) {
                      if (root.browseShown.length > 0) {
                        root.searchCursor = 0
                        escCatcher.forceActiveFocus()
                      }
                      event.accepted = true
                    }
                    Keys.onPressed: function(event) {
                      var shift = !!(event.modifiers & Qt.ShiftModifier)
                      if (shift && (event.key === Qt.Key_Return || event.key === Qt.Key_Enter)) {
                        if (root.browseShown.length > 0) root.addToQueue(root.browseShown[0])
                        event.accepted = true
                      }
                    }
                  }

                  Label {
                    id: browseEpCount
                    anchors.right: browseEpClear.left
                    anchors.rightMargin: Style.space(6)
                    anchors.verticalCenter: parent.verticalCenter
                    visible: root.browseEpQuery !== ""
                    text: browseMoreProc.running
                      ? (root.browseLoaded + "/" + root.browseTotal + "…")
                      : String(root.browseShown.length)
                    font.pixelSize: Style.font.caption
                    opacity: 0.55
                  }

                  Label {
                    id: browseEpClear
                    anchors.right: parent.right
                    anchors.rightMargin: Style.space(8)
                    anchors.verticalCenter: parent.verticalCenter
                    visible: browseEpSearchField.text !== ""
                    text: "󰅖"
                    font.pixelSize: Style.font.bodySmall
                    opacity: browseEpClearMouse.containsMouse ? 1 : 0.55
                    MouseArea {
                      id: browseEpClearMouse
                      anchors.fill: parent
                      anchors.margins: -Style.space(4)
                      hoverEnabled: true
                      cursorShape: Qt.PointingHandCursor
                      onClicked: {
                        browseEpSearchField.text = ""
                        root.browseEpSearchText = ""
                        browseEpSearchField.forceActiveFocus()
                      }
                    }
                  }
                }

                Item {
                  width: parent.width
                  height: parent.height - browseHead.height - parent.spacing
                    - (browseEpSearchWrap.visible ? browseEpSearchWrap.height + parent.spacing : 0)

                  Label {
                    anchors.centerIn: parent
                    visible: root.browseState !== "ready" || (root.browseEpQuery !== "" && root.browseShown.length === 0)
                    text: root.browseState === "loading" ? "Loading tracklist…"
                      : root.browseState !== "ready" ? "Tracklist unavailable"
                      : browseMoreProc.running ? ("Searching " + root.browseLoaded + " of " + root.browseTotal + " episodes…")
                      : "No matching episodes"
                    font.pixelSize: Style.font.bodySmall
                    opacity: 0.6
                  }

                  ListView {
                    id: browseList
                    anchors.fill: parent
                    visible: root.browseState === "ready"
                    clip: true
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.browseShown
                    onAtYEndChanged: if (atYEnd) root.loadMoreBrowse()
                    onContentHeightChanged: if (atYEnd) root.loadMoreBrowse()

                    delegate: Item {
                      id: brow
                      required property var modelData
                      required property int index
                      readonly property bool current: modelData.path === root.currentPath
                      readonly property bool isEpisode: root.episodeKey(modelData) !== ""
                      readonly property string epState: isEpisode ? root.episodeState(modelData) : ""
                      width: browseList.width
                      height: Style.space(22)

                      Rectangle {
                        anchors.fill: parent
                        radius: Style.space(4)
                        color: root.themeAccent
                        opacity: !!root.browseAlbum && root.searchCursor === brow.index ? 0.22 : (brow.current ? 0.16 : (browMouse.containsMouse ? 0.08 : 0))
                      }
                      Item {
                        id: bnum
                        anchors.left: parent.left
                        anchors.leftMargin: Style.space(4)
                        anchors.verticalCenter: parent.verticalCenter
                        width: brow.isEpisode ? Style.space(58) : root.numColumn(root.browseTracks, "track_number")
                        height: Style.space(14)

                        Label {
                          anchors.fill: parent
                          verticalAlignment: Text.AlignVCenter
                          visible: !(brow.current && root.isPlaying)
                          text: brow.current ? "❚❚" : brow.isEpisode ? root.episodeDay(brow.modelData) : String(brow.modelData.track_number || brow.index + 1)
                          font.pixelSize: Style.font.caption
                          color: brow.current ? root.themeAccent : root.themeFg
                          opacity: brow.current ? 1 : brow.epState === "played" ? 0.3 : 0.5
                        }
                        MiniEq {
                          anchors.left: parent.left
                          anchors.verticalCenter: parent.verticalCenter
                          visible: brow.current && root.isPlaying
                          barColor: root.themeAccent
                        }
                      }
                      ScrollLabel {
                        anchors.left: bnum.right
                        anchors.right: bmark.visible ? bmark.left : browAdd.visible ? browAdd.left : bdur.left
                        anchors.rightMargin: Style.space(6)
                        anchors.verticalCenter: parent.verticalCenter
                        text: brow.modelData.title
                        active: (!!root.browseAlbum && root.searchCursor === brow.index) || browHover.hovered
                        font.pixelSize: Style.font.bodySmall
                        font.bold: brow.current
                        color: brow.current ? root.themeAccent : root.themeFg
                        opacity: brow.epState === "played" && !brow.current ? 0.45 : 1
                      }
                      Label {
                        id: bdur
                        anchors.right: parent.right
                        anchors.rightMargin: Style.space(4)
                        anchors.verticalCenter: parent.verticalCenter
                        text: brow.epState === "started" ? root.episodeLeft(brow.modelData)
                          : brow.modelData.duration > 0 ? root.clock(brow.modelData.duration) : ""
                        font.pixelSize: Style.font.caption
                        color: brow.epState === "started" ? root.themeAccent : root.themeFg
                        opacity: browAdd.visible ? 0 : brow.epState === "started" ? 0.9 : brow.epState === "played" ? 0.3 : 0.5
                      }
                      HoverHandler { id: browHover }
                      MouseArea {
                        id: browMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: {
                          if (!brow.current) root.playFromAlbum(root.browseAlbum ? root.browseAlbum.id : "", brow.modelData, brow.index,
                            root.browseAlbum ? root.browseAlbum.provider : "spotify", root.browseTracks)
                          root.finishSearch()
                        }
                      }
                      // In place of the length while the row is hovered or picked.
                      QueueAdd {
                        id: browAdd
                        anchors.right: parent.right
                        anchors.rightMargin: Style.space(2)
                        anchors.verticalCenter: parent.verticalCenter
                        track: brow.modelData
                        visible: root.queueable(brow.modelData)
                          && (browHover.hovered || (!!root.browseAlbum && root.searchCursor === brow.index) || done)
                      }
                      // Played (a check) or not: click to change it.
                      Label {
                        id: bmark
                        visible: brow.isEpisode && (brow.epState === "played" || browMouse.containsMouse || bmarkMouse.containsMouse)
                        anchors.right: bdur.left
                        anchors.rightMargin: Style.space(4)
                        anchors.verticalCenter: parent.verticalCenter
                        width: Style.space(18)
                        horizontalAlignment: Text.AlignHCenter
                        text: String.fromCodePoint(brow.epState === "played" ? 0xF05E0 : 0xF0766)
                        font.pixelSize: Style.font.body
                        opacity: bmarkMouse.containsMouse ? 1 : 0.5
                        MouseArea {
                          id: bmarkMouse
                          anchors.fill: parent
                          hoverEnabled: true
                          cursorShape: Qt.PointingHandCursor
                          onClicked: root.toggleEpisode(brow.modelData)
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }

        // Floating source switcher & inline manager, anchored under the header pill.
        SourcePopover {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: browseHeader.bottom
          anchors.topMargin: Style.space(6)
          anchors.bottom: parent.bottom
          z: 10
          open: root.sourcePopoverOpen
        }
      }
    }

    // Keys cheatsheet: slides up over the dropdown like the lyrics sheet.
    Item {
      id: keysClip
      anchors.fill: column
      z: 2
      clip: true
      visible: root.keysShown > 0

      Item {
        width: keysClip.width
        height: keysClip.height
        y: (1 - root.keysShown) * height

        Item {
          id: keysHead
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          height: keysClose.implicitHeight

          Label {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: "Keys"
            font.pixelSize: Style.font.body
            font.bold: true
          }

          DropButton {
            id: keysClose
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            iconText: "󰅖"
            iconSize: Math.round(Style.font.icon * 1.2)
            tooltipText: "Close keys"
            foreground: root.themeFg
            accent: root.themeAccent
            onClicked: root.keysOpen = false
          }
        }

        Flickable {
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: keysHead.bottom
          anchors.topMargin: Style.space(8)
          anchors.bottom: parent.bottom
          clip: true
          contentHeight: keysRow.implicitHeight
          // Sized to fit; it only scrolls when the dropdown is short
          // (nothing playing).
          interactive: contentHeight > height

          Row {
            id: keysRow
            width: parent.width
            spacing: Style.space(12)

            Repeater {
              model: root.keyColumns

              Column {
                id: keysCol
                required property var modelData
                width: (keysRow.width - keysRow.spacing * (root.keyColumns.length - 1)) / root.keyColumns.length
                spacing: Style.space(5)

                Repeater {
                  model: keysCol.modelData

                  Column {
                    id: keysSection
                    required property var modelData
                    property real capsW: 0
                    property real pairCapsW: 0
                    width: keysCol.width
                    spacing: Style.space(4)

                    Label {
                      text: keysSection.modelData.title
                      font.pixelSize: Style.font.caption
                      font.capitalization: Font.AllUppercase
                      font.letterSpacing: 1.5
                      color: root.themed ? root.themeAccent2 : root.themeFg
                      opacity: 0.8
                    }

                    Label {
                      width: parent.width
                      visible: !!keysSection.modelData.note
                      text: keysSection.modelData.note || ""
                      wrapMode: Text.WordWrap
                      font.pixelSize: Style.font.caption
                      font.italic: true
                      opacity: 0.55
                    }

                    Repeater {
                      model: keysSection.modelData.keys

                      Item {
                        id: keyRow
                        required property var modelData
                        readonly property var first: modelData.pair ? modelData.pair[0] : modelData
                        readonly property var second: modelData.pair ? modelData.pair[1] : null
                        readonly property real secondX: width * root.keysPairX
                        width: keysSection.width
                        height: Math.max(keyCaps.height, keyDesc.implicitHeight)

                        Row {
                          id: keyCaps
                          anchors.verticalCenter: parent.verticalCenter
                          spacing: Style.space(2)
                          onWidthChanged: if (width > keysSection.capsW) keysSection.capsW = width

                          Repeater {
                            model: keyRow.first.k

                            KeyCap { required property string modelData; text: modelData }
                          }
                        }

                        // Descriptions line up at a fixed column.
                        Label {
                          id: keyDesc
                          anchors.left: parent.left
                          anchors.leftMargin: keysSection.capsW + Style.space(10)
                          width: (keyRow.second ? keyRow.secondX - Style.space(6) : keyRow.width) - anchors.leftMargin
                          anchors.verticalCenter: parent.verticalCenter
                          text: keyRow.first.d
                          font.pixelSize: Style.font.bodySmall
                          opacity: 0.85
                        }

                        // The second key of a pair.
                        Row {
                          id: pairCaps
                          x: keyRow.secondX
                          anchors.verticalCenter: parent.verticalCenter
                          visible: !!keyRow.second
                          spacing: Style.space(2)
                          onWidthChanged: if (keyRow.second && width > keysSection.pairCapsW) keysSection.pairCapsW = width

                          Repeater {
                            model: keyRow.second ? keyRow.second.k : []

                            KeyCap { required property string modelData; text: modelData }
                          }
                        }
                        Label {
                          visible: !!keyRow.second
                          x: keyRow.secondX + keysSection.pairCapsW + Style.space(10)
                          width: keyRow.width - x
                          anchors.verticalCenter: parent.verticalCenter
                          text: keyRow.second ? keyRow.second.d : ""
                          font.pixelSize: Style.font.bodySmall
                          opacity: 0.85
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }

    // cliamp couldn't play something (see takeLogLine): a note over the
    // bottom of whichever page is open.
    Rectangle {
      id: errorNote
      anchors.left: column.left
      anchors.right: column.right
      anchors.bottom: column.bottom
      z: 3
      visible: opacity > 0
      opacity: root.errorShown ? 1 : 0
      Behavior on opacity { NumberAnimation { duration: Style.duration(180) } }
      height: Math.max(errorCol.implicitHeight, errorButtons.implicitHeight) + Style.space(14)
      radius: Style.space(5)
      color: root.themeBottom
      border.width: 1
      border.color: Qt.rgba(root.themeAccent.r, root.themeAccent.g, root.themeAccent.b, 0.45)

      // Swallow clicks so they don't reach the page under it.
      MouseArea { id: errorHover; anchors.fill: parent; hoverEnabled: true }

      Rectangle {
        anchors.fill: parent
        radius: parent.radius
        color: Qt.rgba(root.themeAccent.r, root.themeAccent.g, root.themeAccent.b, 0.12)
      }

      Label {
        id: errorIcon
        anchors.left: parent.left
        anchors.leftMargin: Style.space(10)
        anchors.top: errorCol.top
        text: "󰀦"
        color: root.themeAccent
        font.pixelSize: Style.font.body
      }

      Column {
        id: errorCol
        anchors.left: errorIcon.right
        anchors.leftMargin: Style.space(8)
        anchors.right: errorButtons.left
        anchors.rightMargin: Style.space(4)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(2)

        Label {
          width: parent.width
          text: root.errorTitle
          font.pixelSize: Style.font.caption
          font.bold: true
          elide: Text.ElideRight
        }
        Label {
          width: parent.width
          text: root.errorText
          font.pixelSize: Style.font.caption
          opacity: 0.75
          wrapMode: Text.WordWrap
          maximumLineCount: 2
          elide: Text.ElideRight
        }
      }

      Row {
        id: errorButtons
        anchors.right: parent.right
        anchors.rightMargin: Style.space(4)
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(2)

        DropButton {
          visible: root.errorRetry
          iconText: "󰑐"
          tooltipText: "Try again"
          onClicked: root.retryError()
        }
        DropButton {
          iconText: "󰅖"
          tooltipText: "Dismiss"
          onClicked: root.clearError()
        }
      }

      // cliamp's own words, for the curious.
      PanelToolTip {
        visible: errorHover.containsMouse && root.errorDetail !== "" && errorHover.mouseX < errorButtons.x
        text: root.errorDetail
        width: Math.min(implicitWidth, errorNote.width)
      }
    }

  }
}

<h1 align="center">fedoratv</h1>

<p align="center">
  <img src="docs/logo.svg" width="128" alt="fedoratv logo">
</p>

<p align="center"><b>A Google TV-style homescreen for your Fedora HTPC.</b></p>

<p align="center"><a href="#why-fedoratv">Why fedoratv?</a> · <a href="#features">Features</a> · <a href="#games">Games</a> · <a href="#music">Music</a> · <a href="#store">Store</a> · <a href="#install">Install</a> · <a href="#upgrade">Upgrade</a> · <a href="#remote-control">Remote control</a> · <a href="#uninstall">Uninstall</a></p>

fedoratv replaces the KDE Plasma Bigscreen homescreen on Fedora with a Google TV-style one: full-bleed artwork, live movie, series and YouTube rows, your media apps and the weather, all driven with a TV remote. It installs into your home directory with one command. No API keys or accounts required for the default experience. Optional personalized YouTube recommendations and music server integration can be configured from the homescreen.

<img width="1920" height="1080" alt="image" src="https://github.com/user-attachments/assets/bdc76525-e560-4b84-b6cc-fea92e2f0193" />

<img width="1827" height="1055" alt="image" src="https://github.com/user-attachments/assets/8dbd546c-78c7-482e-af55-bf19d03a254a" />

<img width="1797" height="1024" alt="image" src="https://github.com/user-attachments/assets/c2a9b94e-31ee-42c5-81c3-d60cc2b19555" />


## Why fedoratv?

- **Feels like a TV, not a desktop.** Big artwork, poster rows and focus rings you can read from the couch, and every screen works with just a D-pad, OK, Back and Menu.
- **Fills itself in.** Trending movies, series and YouTube appear on first launch, and the add-ons you already use in Stremio, Nuvio or xFlowLab become rows automatically.
- **Finds your apps.** Stremio, Kodi, xStreamLab, Jellyfin, Spotify and other media apps show up on Home on their own, including Flatpaks. Add or remove anything with the Menu button.
- **Easy to undo.** Everything lives in your home folder, your old setup is backed up on first install, and one command puts the stock homescreen back.

## Features

- **Google TV layout** — An edge-to-edge hero across the top of the screen with real backdrops, title logos and gradient scrims. A pill navigation bar (Home · Live · Games · Music · Apps · Store), a "Top picks for you" poster row, a circular "Your apps" row and 10-foot focus rings.
- **Live feeds, zero setup** — Top movies and series from Stremio's Cinemeta for the hero and Top picks. Your installed Stremio / Nuvio / xFlowLab add-on catalogs become rows. **Trending on YouTube** comes from public Piped/Invidious APIs with an RSS fallback. Personalized recommendations are optional, using your YouTube session cookies without a separate server or yt-dlp.
- **Open a recommended title directly** — The hero, Top picks, and add-on title rows open in the first installed app in the media catalog's player order. Use Menu on a title to choose a different installed player. xFlowLab opens the movie or series through its registered `xflowlab://` handler, using the IMDb ID when available and the TMDB ID otherwise. If the title has no usable link or the system cannot open it, Fedora TV launches xFlowLab normally. Stremio supports [title detail links](https://github.com/Stremio/stremio-addon-sdk/blob/master/docs/api/responses/meta.links.md). Your apps opens applications normally.
- **Personalized YouTube** — Import or paste YouTube cookies to bring your signed-in home recommendations to Fedora TV. Choose VacuumTube, FreeTube, Automatic or your default browser for playback. Public trending videos remain available as a fallback.
- **Focus-driven hero previews** — Move across Top Picks or Continue Watching with the remote or mouse to preview a title in the Home hero. The carousel resumes when you leave the row.
- **Universal Search** — Select the magnifying glass and use the on-screen keyboard to search Cinemeta movies and series, YouTube, installed apps, the Store catalog, local games, and the public Steam catalog. Video results use the same player preferences as Home. App installs use the Store dialog, and Steam games use the existing Steam client or Steam Store. Search history stays on this device and can be cleared on the search page.
- **Customize Home** — In Settings, press OK to show or hide a row or optional tab, and use Left or Right to reorder rows. You can also turn off the hero or focus previews and restore the default layout.
- **System Update** — Check the official main branch, review commit summaries, install the checked revision or roll back to the previous installation from Settings.
- **Steam dashboard** — Play installed Steam games, browse the Steam Store and keep non-Steam games and streaming clients in the same library.
- **Native music player** — Connect Navidrome or another compatible Subsonic server, browse albums, artists, songs and playlists, search your library and keep music playing while navigating other tabs.
- **Built-in app store** — Browse a curated Flathub catalog with artwork and app details, install, update, open or uninstall apps using your remote, and add installed apps to Your apps or Games.
- **Automatic media-app detection** — Scans regular apps, Flatpaks (user and system) and whitelisted AppImages. Any app whose launcher says it's for video, audio, TV or music lands on Home; editors, recorders, mixers, settings and web browsers stay in the Apps tab. Favourites like Stremio, Nuvio, xStreamLab and Kodi always come first.
- **Your apps, your way** — Press **Menu** on any app (Home, Live or the Apps tab) to **Add to Your apps** or **Remove from Your apps**. Your choices survive updates.
- **Watchlist** — Press **Menu** on any title to save it, then find it under the **+** tab.
- **Weather** — Live Open-Meteo weather in the top bar (no key needed), with a remote-friendly city picker and °F/°C.
- **Remote, CEC and gamepads** — Every element is reachable with arrows, OK, Back and Menu. HDMI-CEC and gamepads work through Plasma Bigscreen's input handler.

## Requirements

- Fedora with **KDE Plasma 6**
- `plasma-bigscreen` (and `plasma-bigscreen-wayland` for the Wayland session)
- `python3-pillow`, `python3-pyqt6-base`, `kf6-kconfig`, `glib2` — the installer offers to install anything missing
- `qt6-qtdeclarative-devel` supplies `qmllint`, required by the installer and System Update.

## Install

On the Fedora PC or HTPC connected to your TV:

```bash
curl -fsSL https://raw.githubusercontent.com/CJNG20u/fedoratv/main/install.sh | bash
```

Or from a clone:

```bash
git clone https://github.com/CJNG20u/fedoratv.git
cd fedoratv
./install.sh
```

Then log in to the **Plasma Bigscreen** session (or Plasma Bigscreen Wayland).

<details>
<summary>What the installer does</summary>

1. Checks for Fedora, Plasma 6 and Plasma Bigscreen, and offers `sudo dnf install` for anything missing.
2. On the first install, backs up `~/.local/share/plasma` and the relevant `~/.config` files to `~/.local/share/fedoratv-backup-<timestamp>`.
3. Asks for your weather city and °F/°C (default: New York, °F).
4. Builds the homescreen (the stock KDE package plus fedoratv's files), validates it with `qmllint`, and only then installs it to `~/.local/share/plasma/plasmoids/`.
5. Installs the helpers to `~/.local/share/fedoratv/` and enables a user timer that refreshes the feeds hourly.
6. Offers to restart Plasma.

It only writes to your home directory. Non-interactive install:

```bash
FEDORATV_CITY="Berlin" FEDORATV_UNIT=C FEDORATV_YES=1 ./install.sh
```

</details>

## Upgrade

Open **Settings → System Update**, choose **Check for Updates**, review **View Changes**,
then choose **Install Update**. The updater fetches the exact checked main-branch commit,
runs the installer's QML validation in staging, snapshots the installed package and
helpers, and applies the update as your desktop user. Settings, accounts, and libraries
stay in their existing locations. The operation runs in a separate user service.
After a successful install or **Rollback**, use **Restart Plasma…** and confirm when ready.
If a job was interrupted, retry from System Update to recover the previous working files.

For an installation that predates the updater, run the standard installer once.
For an existing source checkout:

```bash
cd ~/fedoratv && git pull --ff-only && ./install.sh
```

## Continue Watching and xFlowLab

Continue Watching appears immediately below Top Picks in the default layout when a
compatible xFlowLab installation supplies resumable entries. It shows actual saved
progress and time left. Long OK or Menu offers **Resume**, **Start Over**, and
**Remove from Continue Watching**. Removing an item hides that playback record locally.
It may reappear after an updated play session.

The companion interface is included in **xFlowLab 1.65.0** source. Install an RPM
built from that version and launch xFlowLab into the profile you want to use.
Earlier versions open title details through the existing title links and leave
Continue Watching hidden. xFlowLab exports titles it can resolve as IMDb or native
TMDB IDs. Private add-on artwork is omitted.

The version 1 contract is:

1. After activating a profile and after progress changes or remote history syncs,
   atomically publish `xflowlab/fedoratv-playback-v1.json` under
   `${XDG_DATA_HOME:-$HOME/.local/share}` with mode `0600`. Publish only the active
   profile, using the merged progress source already used by
   `LibraryController.refresh_continue_watching`. Replace the export on profile
   changes and remove it when there is no usable profile. Preserve a usable
   export across app exit if that profile remains the startup profile.
2. Export `{"version":1,"profile":"2","items":[…]}`. Use a stable profile identifier
   of up to 64 ASCII letters, digits, underscores or hyphens. Each row contains
   `titlePath` (such as `movie/tt0133093`, `series/tt0944947`, or `series/tmdb/1399`),
   `title`, `position` and `duration` in seconds, `updated` as a numeric Unix
   timestamp, and `watched` as a boolean. For series, include `episode` in
   `season:episode` form and only export episodes that can be mapped to an exact
   player video ID. Supply optional `card`, `backdrop` and `logo` as accessible
   file or HTTPS URLs, plus `year` and `synopsis` as strings. Exclude profile
   names, account tokens, stream URLs and provider headers.
3. Extend the registered URI handler to accept
   `xflowlab://playback/v1/{resume|restart}/{profile}/{titlePath}[/season:episode]`.
   Check the current profile and resolve the exact title and episode through the
   existing parental controls, metadata and stream-selection flow. In
   `PlaybackController.start_playback`, use a per-request override for the URI
   action. Resume reads the current saved position for that video. Restart begins
   at zero without changing the profile-wide resume preference or deleting saved
   state before playback starts. Publish the export only when the app handles both
   actions.

xFlowLab still uses its normal stream selection and parental controls for these requests.

## Remote control

| Button | Key it should send | What it does |
|---|---|---|
| Up / Down / Left / Right | `KEY_UP/DOWN/LEFT/RIGHT` | Move between the nav bar, hero and rows. Left/Right cycles the hero. |
| OK | `KEY_ENTER` (or `KEY_SELECT`) | Open the focused item |
| Back | `KEY_BACK` or `KEY_ESC` | Content → nav bar → Home → Bigscreen overlay |
| Menu | `KEY_MENU` | On a title: open in an app, add to Watchlist. On an app: add to / remove from Your apps. |
| Home | `KEY_HOMEPAGE` | Show the homescreen |
| Volume / Mute | `KEY_VOLUMEUP/DOWN`, `KEY_MUTE` | Plasma volume |
| Play / Pause / Next / Prev | `KEY_PLAYPAUSE`… | Controls the playing app (MPRIS) |

To open an app's menu in Your Apps or the Apps drawer, hold OK for about half a second. A short press launches the app on release. Long-press also works with a mouse or touchscreen. For HDMI-CEC and gamepads, see `~/.config/plasma-bigscreen-inputhandlerrc`.

<details>
<summary>A button does nothing?</summary>

1. Run `~/.local/share/fedoratv/remote/remote-keytest.sh`, then `sudo evtest`, and note the scancode and key name of the button.
2. Fill in `~/.local/share/fedoratv/remote/90-fedoratv-remote.hwdb` (instructions are inside the file).
3. Install it:

```bash
sudo cp ~/.local/share/fedoratv/remote/90-fedoratv-remote.hwdb /etc/udev/hwdb.d/
sudo systemd-hwdb update && sudo udevadm trigger -s input
```

</details>

## Steam and non-Steam games

The **Steam** tab detects RPM and Flatpak Steam, including Steam libraries on
mounted drives. It shows installed games and any recent play history Steam has
recorded for the locally detected account. Use **Open Steam Big Picture** to go
directly to the Steam client. If Steam is missing, **Install Steam** opens its
Flathub Store details so you can review and confirm the installation.

Use the D-pad to highlight a game and preview its artwork. Press OK to play an
installed game or open details for a Steam discovery card. Press Menu or
hold OK for game actions, news, favorites, custom names and artwork. The Steam
client handles installs, purchases, account sign-in and Proton.

**Other Games** includes Minecraft Launcher, Prism Launcher, emulators, Heroic,
Lutris and other Linux games. Heroic and Lutris titles appear individually when
they provide desktop shortcuts. Moonlight and chiaki-ng appear under **Game
Streaming** and open their installed clients. Install supported Gaming apps
through the **Store**. To add any installed application, open its Apps menu
and choose **Add to Steam tab**. For an executable without a desktop entry, choose
**Steam settings → Add executable**. Existing pins, hidden entries, ordering and
tab visibility carry over. Choose **Settings → Customize Home** to toggle the
Steam tab and **Steam settings → Customize gaming rows** to reorder or hide rows.

For the optional account library, choose **Settings → Steam → Steam ID64 and
API key · Save**. Enter your Steam ID64 (17 digits) and your Steam Web API key
using the desktop dialog. Use **Test Connection**, **Refresh Library** or
**Clear Credentials** in the same menu. Credentials are stored in a
user-only file under `$XDG_CONFIG_HOME/fedoratv/steam.json` (defaults to
`~/.config/fedoratv/steam.json`). Steam privacy settings govern access to owned
and recently played titles. The installed library, non-Steam shortcuts and
public feeds work without Steam installed or account credentials. The Steam tab
uses a featured Steam title when discovery is available. If Store or Charts
requests fail, **Retry discovery** appears beside the Steam shortcuts. Cached data is reused offline
when available. Prices use Steam's formatted currency for the system locale's
country and can differ from the country used by your Steam account.

## Music

Open Music and choose **Connect music server**. Enter the server base URL,
username and password for a Navidrome or other Subsonic-compatible server
that supports token authentication and the relevant library endpoints, then
choose **Test connection** and **Save**. Press OK in a field for the remote
keyboard and use **Layout** to switch between lowercase, uppercase and symbols.
Use the final HTTPS URL with a trusted TLS certificate for public servers.
On a trusted LAN, Music accepts HTTP URLs with private IPv4 addresses such as
`http://192.168.50.10:3000`, as well as loopback addresses and `localhost`.
HTTP traffic is unencrypted. Use **Disconnect / Forget server** to remove the
saved connection. If Secret Service is locked, Fedora TV stops restoring the
connection immediately and finishes removing the keyring copy when it can
access the collection again.

Music needs Fedora's optional `qt6-qtmultimedia` package for playback and
`python3-gobject` for MPRIS and Secret Service. The connection is saved in
`$XDG_CONFIG_HOME/fedoratv/music.json` (default `~/.config/fedoratv/music.json`).
Fedora TV prefers an unlocked Secret Service collection for the app password.
Otherwise the password is stored in the owner-only file along with the server
URL and username. Music restores the connection when opened and migrates
existing keyring settings automatically. Music never asks to unlock a wallet.

The Library shows recent, new and frequently played albums, favorites, artists,
songs and playlists from your server. Choose **See all** or a category to
browse its full collection. More results load as you approach the end.
Selecting a song queues the loaded songs in that view. The mini-player gives
you playback controls, **Queue**, and access to fullscreen Now Playing.
Audio continues when you switch tabs.
Open **Lyrics** in Now Playing to check your music server for lyrics. If it
returns no lyrics, Fedora TV sends the track title, artist, album, and
duration to LRCLIB to find a matching recording. Timed lyrics follow
playback when available.
Seeking depends on the server's byte-range support and installed codecs.
The Songs view falls back to browsing album tracks when the server returns
no tracks for an empty search. Songs and playlists reflect the access
granted to the server account.

## Store

The Store uses the optional Fedora `flatpak` package. Choose **Enable Flathub**
to add the official Flathub remote for your user, then open an app card to
install it. Installed Apps and Available Updates show both user and default
system installations. Update All applies available app updates in both
locations. System updates or removals may need permissions that your system
administrator controls. Uninstall asks for confirmation and keeps app data.
A cancellation stops the remaining work and refreshes installed app status.

| Category | Catalog |
| --- | --- |
| Movies and TV | Stremio, Plex HTPC, Jellyfin Desktop, Kodi |
| YouTube | VacuumTube, FreeTube, Red |
| Gaming | Steam, Heroic Games Launcher, Lutris, Bottles, RetroArch, Moonlight, Prism Launcher, chiaki-ng, Dolphin, PCSX2, PPSSPP |
| Music and Media | Spotify, VLC, Elisa |
| Browser shortcuts | Netflix, Disney+, Prime Video, YouTube |

VacuumTube, FreeTube and Red are independent YouTube clients. Steam and Spotify
are available through community Flatpak packages. Nuvio links to the
[upstream Linux downloads](https://github.com/NuvioMedia/NuvioDesktop/releases/latest).
xFlowLab can be opened if already installed and is unavailable for installation
through the Store. Browser shortcuts use the default browser. Streaming
services may require DRM support, compatible hardware, an account or a
subscription.

The Store uses local AppStream metadata for screenshots and other available
details. Availability varies by architecture and remote. After installing,
open the app or add it to Your Apps or Games from the app detail screen.
Streaming and YouTube player selectors use the updated desktop app list.
Add or update entries in `scripts/fedoratv-store-catalog.json` and verify package
IDs on Flathub before making an entry installable.

## Customizing

- **Weather city** — Focus the weather chip (Right from the Settings gear) and press OK, or open Settings → Weather.
- **Your apps** — Press Menu on any app to add or remove it. To change which apps are detected automatically or their order, edit `plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui/gtv/catalog.js` and re-run `./install.sh`.
- **Hero art for an app** — Put a wide image at `~/.local/share/fedoratv/backdrops/<key>.jpg`, e.g. `kodi.jpg`.
- **Refresh the feeds now** — `systemctl --user start fedoratv-feed.service`. Debug with `~/.local/share/fedoratv/scripts/fedoratv-feed.py -v`.
- **A new Flatpak doesn't show up** — Run `kbuildsycoca6`; Home also rescans every 10 minutes.

## Uninstall

```bash
bash ~/.local/share/fedoratv/uninstall.sh
```

This removes the homescreen, helpers, timer, cache and `~/.config/fedoratvrc`, restores your newest backup and restarts Plasma with the stock Bigscreen homescreen. It works from a TTY (Ctrl+Alt+F3) or over SSH if the screen is blank. The backup folder is kept.

If the uninstaller itself is gone:

```bash
rm -rf ~/.local/share/plasma/plasmoids/org.kde.bigscreen.homescreen && systemctl --user restart plasma-plasmashell.service
```

## How it works

| Path | What |
|---|---|
| `plasma/…/contents/ui/HomeScreen.qml` | The homescreen (replaces the stock one in a user-space copy of the package) |
| `plasma/…/contents/ui/gtv/` | Hero, rows, cards, nav pills, weather chip and picker, media-app catalog |
| `scripts/fedoratv-feed.py` | Cinemeta, add-on and YouTube feeds → `~/.cache/fedoratv/` |
| `scripts/fedoratv-apps.py` | `.desktop` scanner for regular apps and Flatpaks |
| `scripts/fedoratv-appimages.py` | Launchers for whitelisted AppImages |
| `scripts/validate.sh` | `qmllint` wrapper that also catches files qmllint silently skips |
| `config/` | `fedoratvrc` template, input-handler template, udev remote template, systemd user units |

Settings live in KConfig (`~/.config/fedoratvrc` and the plasmoid config); feeds are cached in `~/.cache/fedoratv/`.

Run the feed and launcher logic tests with `python3 -m unittest discover -s tests` and `node --test tests/*.test.js`. Run the Qt input tests with `QT_QPA_PLATFORM=offscreen QT_QUICK_BACKEND=software qmltestrunner -input tests/qml` with Qt Quick Test and Kirigami installed. On a Plasma Bigscreen development system, also run `scripts/validate.sh plasma/plasmoids/org.kde.bigscreen.homescreen`.

### Streaming players

Choose **Movie player** and **Series player** under Settings, or leave either on **Automatic** to use the first installed player. A title's menu still offers the other detected players. xFlowLab uses the system URI handler. Stremio and Nuvio use their desktop launchers when those launchers accept URIs. Unsupported links fall back to opening the application.

### YouTube playback

In **YouTube player**, choose **Automatic**, **VacuumTube** (when installed), **FreeTube**, or **Default Browser**. These choices open the selected video independently of how Fedora TV found it.

In **YouTube recommendations**, import a Netscape-format YouTube `cookies.txt` or copy its contents and choose **Paste Cookies**. **Test** checks for an explicit YouTube sign-in response and usable home videos. **Save** enables personalized recommendations. You can disable them while keeping the saved cookies, or choose **Clear** to remove the saved credentials and recommendation cache.

Fedora TV stores cookies under `${XDG_DATA_HOME:-$HOME/.local/share}/fedoratv/youtube` with directory mode `0700` and file mode `0600`. The credential dialog uses local Qt widgets. The feed helper sends credentials only to `https://www.youtube.com`. It retrieves metadata from the YouTube home browse endpoint and caches successful results for one hour. Failures back off from 15 minutes to six hours. If YouTube cannot confirm sign-in or returns no usable recommendations, the homescreen uses **Trending on YouTube**. Check **Test** for the current result and import a fresh export if the session expires.

### xFlowLab launch verification

For linked titles, Fedora TV sends the selected URI through the system handler. It uses Plasma's task model to request activation of the matching window and clears the homescreen loading indicator when that window is active and unminimized. Home, Back, dispatch failure, or an eight-second timeout also clear the indicator and restore navigation. A valid link that fails to dispatch leaves the user on Fedora TV so they can retry the same title.

The automated tests simulate task and dispatch events and check the URIs for 50 consecutive picks. On a Plasma Bigscreen Wayland session with xFlowLab installed, check the full handoff:

1. Close xFlowLab, select a Top Pick and verify the app takes focus, shows the selected title and clears the loading indicator.
2. Press the remote's Home button and select a different pick. Verify the existing window returns to the foreground and displays the new title. Repeat for at least 50 consecutive selections and verify the title and indicator each time.
3. During a slow launch, press Home or Back and verify the indicator clears. Repeat with rapid OK presses and verify only one selection is dispatched while the indicator is visible.
4. In a test session, temporarily make the URI handler unavailable, then test a handler that accepts the URI without opening a window. Verify that dispatch failure or the eight-second timeout returns control to Fedora TV and that a subsequent selection can launch normally.

## Privacy

- **Network requests** — fedoratv contacts Stremio's Cinemeta, metahub.space (artwork), Piped/Invidious instances, i.ytimg.com and YouTube RSS, Open-Meteo (weather, plus your city name for geocoding), and any add-ons you already installed in Stremio, Nuvio or xFlowLab. Optional personalized YouTube recommendations contact YouTube directly using locally stored session cookies. Optional Music connects to your configured Subsonic server and looks up track metadata on LRCLIB when requested lyrics are missing. Store metadata and operations use your configured Flatpak remotes.
- **Search and updates** send search terms to Cinemeta, YouTube, and the public Steam catalog and check the official GitHub repository for updates. Matching against installed apps, the local Store catalog, and local games happens on the device.
- **YouTube cookies** are sensitive session credentials. Keep exports private, avoid sharing or committing them, and clear saved credentials in YouTube recommendations when no longer needed.
- **Add-on URLs** can contain account tokens. They are read locally and never written to the cache or logs.

## Related

- [xStreamLab](https://github.com/CJNG20u/xlab-tv) — live TV and IPTV player for the same HTPC
- [xlab-remote](https://github.com/CJNG20u/xlab-remote) — control the HTPC from your phone

## Hardware verification

On Plasma Bigscreen, compare Home before and after enabling the default layout.
Move across Top Picks with the D-pad and mouse, then press OK during a rapid move
to confirm the selected card opens. Search using the on-screen keyboard, play a
YouTube result with VacuumTube selected, and use Back to verify focus restoration.
Hide a tab, re-order a row, and restart Plasma to verify persistence. Test an update
and rollback on a spare installation. With a compatible xFlowLab build, repeat
with a partially played movie and episode and exercise all three card actions.

## License

MIT, see [LICENSE](LICENSE). Exception: `HomeScreen.qml` is derived from KDE Plasma Bigscreen and stays **GPL-2.0-or-later** ([LICENSES/GPL-2.0-or-later.txt](LICENSES/GPL-2.0-or-later.txt)). Every file has an SPDX header.

fedoratv is not affiliated with Google, KDE, Fedora, Stremio, Nuvio or YouTube.

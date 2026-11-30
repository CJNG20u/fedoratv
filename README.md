# fedoratv

**A Google TV-style homescreen for KDE Plasma Bigscreen on Fedora.** Full-bleed artwork, live movie, series and YouTube feeds, your media apps, and weather, all driven with a TV remote. No API keys, no accounts, no config files to edit.
<img width="1890" height="1051" alt="image" src="https://github.com/user-attachments/assets/274d3840-8345-49ab-b714-0a8b56dda7a0" />

<!-- Placeholder: replace docs/screenshot.png with a real capture (Spectacle → Full Screen). -->

## Features

- **Google TV full-bleed UI**: an edge-to-edge hero across the top 62% of the screen, with real 1280×720 backdrops, official title logos and gradient scrims. Pill navigation bar (Search · Home · Live · Apps), "Top picks for you" 16:9 poster row, circular "Your apps" row, 10-foot focus rings.
- **Plug-and-play live feeds, zero setup**
  - **Stremio Cinemeta** top movies and series for the hero and Top picks. If Stremio is installed, a title opens straight to its page.
  - **Your Stremio / Nuvio / xCinema addons**: the addons you already installed in those apps are found automatically, and their catalogs become rows. No URLs to paste.
  - **Trending on YouTube**, via public Piped/Invidious APIs with an RSS fallback. Videos open in FreeTube.
- **Multimedia-only app auto-detection**: scans `~/.local/share/applications`, Flatpak exports (user and system) and `/usr/share/applications`, plus whitelisted AppImages. Only media apps appear on Home: Stremio, Nuvio, xCinema, Kodi, Plex, Jellyfin, FreeTube, VLC, mpv, Celluloid, Elisa and more. Browsers and desktop utilities stay in the Apps tab.
- **Live Open-Meteo weather** in the top bar (keyless), with a remote-friendly city picker and °F/°C.
- **D-pad and remote support**: every element is reachable with arrows, OK, Back and Menu. HDMI-CEC and gamepads work through Plasma Bigscreen's input handler.
- **Native KDE storage**: settings live in KConfig (`~/.config/fedoratvrc`). Feeds are cached in `~/.cache/fedoratv/`.

## Requirements

- Fedora with **KDE Plasma 6**
- `plasma-bigscreen` (and `plasma-bigscreen-wayland` for the Wayland session)
- `python3-pillow`, `kf6-kconfig`, `glib2` (the installer offers to install anything missing)
- Optional: `qt6-qtdeclarative-devel` (qmllint, used by the installer to validate the QML)

## Install

One line:

```bash
curl -fsSL https://raw.githubusercontent.com/CJNG20u/fedoratv/main/install.sh | bash
```

Or manually:

```bash
sudo dnf install plasma-bigscreen plasma-bigscreen-wayland python3-pillow
git clone https://github.com/CJNG20u/fedoratv.git
cd fedoratv
./install.sh
```

The installer:

1. Checks for Fedora, Plasma 6 and Plasma Bigscreen, and offers `sudo dnf install` for anything missing.
2. On the first install, backs up `~/.local/share/plasma` and the relevant `~/.config` files to `~/.local/share/fedoratv-backup-<timestamp>`.
3. Asks for your weather city and °F/°C (default: New York, °F) and saves them with `kwriteconfig6`.
4. Assembles the homescreen (the stock KDE package plus fedoratv's files), validates it with `qmllint`, and only then installs it to `~/.local/share/plasma/plasmoids/`.
5. Installs the helpers to `~/.local/share/fedoratv/` and enables a user timer that refreshes the feeds hourly.
6. Offers to restart Plasma.

It installs only into your home directory and is safe to re-run to update.
Non-interactive use: `FEDORATV_CITY="Berlin" FEDORATV_UNIT=C FEDORATV_YES=1 ./install.sh`.

Log in to the **Plasma Bigscreen** session (or Plasma Bigscreen Wayland) to use it.

## Remote control

| Button | Key it should send | What it does |
|---|---|---|
| Up / Down / Left / Right | `KEY_UP/DOWN/LEFT/RIGHT` | Move between the nav bar, hero and rows. Left/Right cycles the hero. |
| OK | `KEY_ENTER` (or `KEY_SELECT`) | Open the focused item |
| Back | `KEY_BACK` or `KEY_ESC` | Content → nav bar → Home → Bigscreen overlay |
| Menu | `KEY_MENU` | Actions for the focused title or video (open in an app, Watchlist) |
| Home | `KEY_HOMEPAGE` | Show the homescreen |
| Volume / Mute | `KEY_VOLUMEUP/DOWN`, `KEY_MUTE` | Plasma volume |
| Play / Pause / Next / Prev | `KEY_PLAYPAUSE`… | Controls the playing app (MPRIS) |

**HDMI-CEC / gamepads**: see `~/.config/plasma-bigscreen-inputhandlerrc`. The installer creates a commented template if you don't have one.

**A button does nothing?**

1. Run `~/.local/share/fedoratv/remote/remote-keytest.sh`, then `sudo evtest`, and note the scancode and key name of the button.
2. Fill in `~/.local/share/fedoratv/remote/90-fedoratv-remote.hwdb`. The instructions are inside the file.
3. Install it:

```bash
sudo cp ~/.local/share/fedoratv/remote/90-fedoratv-remote.hwdb /etc/udev/hwdb.d/
sudo systemd-hwdb update && sudo udevadm trigger -s input
```

## Customizing

- **Your weather city**: focus the weather chip (Right from the Settings gear) and press OK, or open Settings → Weather.
- **Which apps count as media apps**: edit `plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui/gtv/catalog.js` and re-run `./install.sh`.
- **Custom hero art for an app**: put a wide image at `~/.local/share/fedoratv/backdrops/<key>.jpg`, e.g. `kodi.jpg`.
- **Refresh the feeds now**: `systemctl --user start fedoratv-feed.service`. Debug with `~/.local/share/fedoratv/scripts/fedoratv-feed.py -v`.

## Uninstall / roll back

```bash
bash ~/.local/share/fedoratv/uninstall.sh
```

This works from a TTY (Ctrl+Alt+F3) or over SSH if the screen is blank. It removes the homescreen, helpers, timer, cache and `~/.config/fedoratvrc`, restores your newest `~/.local/share/fedoratv-backup-*`, and restarts Plasma with the stock Bigscreen homescreen. The backup folder is kept.

If the uninstaller itself is gone:

```bash
rm -rf ~/.local/share/plasma/plasmoids/org.kde.bigscreen.homescreen && systemctl --user restart plasma-plasmashell.service
```

## How it works

| Path | What |
|---|---|
| `plasma/…/contents/ui/HomeScreen.qml` | The homescreen (replaces the stock one in a user-space copy of the package) |
| `plasma/…/contents/ui/gtv/` | Hero, rows, cards, nav pills, weather chip and picker, media-app catalog |
| `scripts/fedoratv-feed.py` | Cinemeta, addon and YouTube feeds → `~/.cache/fedoratv/` |
| `scripts/fedoratv-apps.py` | `.desktop` scanner (stdout only) |
| `scripts/fedoratv-appimages.py` | Launchers for whitelisted AppImages |
| `scripts/validate.sh` | qmllint wrapper. It also detects files qmllint silently skips. |
| `config/` | `fedoratvrc` template, input-handler template, udev remote template, systemd user units |

## Privacy

- **Network requests**: fedoratv contacts Stremio's Cinemeta, metahub.space (artwork), Piped/Invidious instances, i.ytimg.com and YouTube RSS, and Open-Meteo (weather, plus your city name for geocoding). It also contacts any addons you already installed in Stremio/Nuvio/xCinema.
- **Addon URLs**: these can contain account tokens. They are read locally and never written to the cache or logs.

## License

MIT, see [LICENSE](LICENSE). Exception: `HomeScreen.qml` is derived from KDE Plasma Bigscreen and stays **GPL-2.0-or-later** ([LICENSES/GPL-2.0-or-later.txt](LICENSES/GPL-2.0-or-later.txt)). Every file has an SPDX header.

fedoratv is not affiliated with Google, KDE, Fedora, Stremio, Nuvio or YouTube.

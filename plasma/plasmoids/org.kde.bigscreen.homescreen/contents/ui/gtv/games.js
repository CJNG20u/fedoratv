// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
.pragma library

const launchers = [
    "steam", "com.valvesoftware.steam", "heroic", "com.heroicgameslauncher.hgl",
    "lutris", "net.lutris.lutris", "bottles", "com.usebottles.bottles",
    "retroarch", "org.libretro.retroarch", "minecraft", "minecraft-launcher", "com.mojang.minecraft",
    "prismlauncher", "org.prismlauncher.prismlauncher", "dolphin-emu", "org.dolphin_emu.dolphin-emu",
    "pcsx2", "net.pcsx2.pcsx2", "ppsspp", "org.ppsspp.ppsspp"
];

function isGame(categories, id) {
    return Array.from(categories || []).some(category => category === "Game" || category === "Emulator")
        || launchers.includes(desktopId(id)) || isStreaming(id);
}

function desktopId(id) {
    return id.toLowerCase().replace(/\.desktop$/, "");
}

function isStreaming(id) {
    return ["moonlight", "moonlight-qt", "com.moonlight_stream.moonlight",
        "chiaki", "chiaki-ng", "re.chiaki.chiaki4deck", "io.github.streetpea.chiaki4deck",
        "io.github.streetpea.chiaki-ng", "com.valvesoftware.steamlink", "steamlink"].includes(desktopId(id));
}

function isSteam(app) {
    return ["steam", "com.valvesoftware.steam"].includes(desktopId(app.id));
}

function library(apps, settings) {
    const visible = apps.filter(app => !settings.hidden.includes(app.id)
        && (app.game || settings.pinned.includes(app.id)));
    const byId = new Map(visible.map(app => [app.id, app]));
    const ordered = [];
    for (const id of settings.order) {
        if (byId.has(id)) {
            ordered.push(byId.get(id));
            byId.delete(id);
        }
    }
    return ordered.concat(Array.from(byId.values()).sort((a, b) => a.name.localeCompare(b.name)));
}

function search(apps, query) {
    const terms = query.toLowerCase().trim().split(/\s+/);
    return apps.filter(app => terms.every(term => app.name.toLowerCase().includes(term)));
}

function edit(settings, id, add) {
    return Object.assign({}, settings, {
        pinned: settings.pinned.filter(value => value !== id).concat(add ? [id] : []),
        hidden: settings.hidden.filter(value => value !== id).concat(add ? [] : [id]),
        order: settings.order
    });
}

function move(settings, apps, id, step) {
    const order = apps.map(app => app.id);
    const index = order.indexOf(id);
    const target = index + step;
    if (index < 0 || target < 0 || target >= order.length) {
        return settings;
    }
    order.splice(index, 1);
    order.splice(target, 0, id);
    return Object.assign({}, settings, { order: order.concat(settings.order.filter(value => !order.includes(value))) });
}

function normalize(value) {
    const settings = {};
    for (const key of ["pinned", "hidden", "order", "favorites", "rowOrder", "hiddenRows", "manual"]) {
        settings[key] = Array.isArray(value?.[key]) ? value[key] : [];
    }
    settings.custom = value?.custom || {};
    return settings;
}

function rowKeys() {
    return ["favorites", "recent", "installed", "streaming", "owned",
        "popular", "top_sellers", "specials", "new_releases", "other"];
}

function dashboard(apps, local, personal, feeds, settings) {
    const other = library(apps.concat(settings.manual), settings).filter(app => !isSteam(app));
    const installed = new Map(local.map(item => [item.appid, item]));
    const all = new Map();
    const shortcuts = new Map(other.filter(app => /^steam_app_[0-9]+$/.test(app.id)).map(app => [app.id, app]));
    function add(app) {
        const custom = settings.custom[app.id] || {};
        const entry = Object.assign({ icon: "input-gamepad" }, app, custom,
            { dashboard: true, favorite: settings.favorites.includes(app.id) });
        all.set(entry.id, entry);
        return entry;
    }
    function steam(game) {
        const id = "steam_app_" + game.appid;
        return all.get(id) || add(Object.assign({}, shortcuts.get(id), game, installed.get(game.appid), { id }));
    }
    const localGames = local.map(steam);
    const rows = {
        installed: localGames,
        other: [],
        streaming: other.filter(app => isStreaming(app.id)).map(add),
        recent: localGames.filter(game => game.lastPlayed > 0).sort((a, b) => b.lastPlayed - a.lastPlayed)
            .concat((personal.recent || []).map(steam)),
        owned: (personal.owned || []).map(steam)
    };
    for (const key of ["popular", "top_sellers", "specials", "new_releases"]) {
        rows[key] = (feeds[key] || []).map(steam);
    }
    rows.other = other.filter(app => !isStreaming(app.id) && !all.has(app.id)).map(add);
    rows.favorites = settings.favorites.map(id => all.get(id)).filter(Boolean);
    const order = Array.from(new Set(settings.rowOrder.concat(rowKeys())));
    const ordered = order.filter(key => rows[key] && !settings.hiddenRows.includes(key)).map(key => ({
        key, items: Array.from(new Map(rows[key].filter(app => app.name && !settings.hidden.includes(app.id))
            .map(app => [app.id, app])).values())
    })).filter(row => row.items.length);
    const featuredById = new Map();
    for (const key of ["popular", "top_sellers", "specials", "new_releases", "installed"]) {
        for (const app of rows[key]) {
            if (app.name && !settings.hidden.includes(app.id)) {
                featuredById.set(app.id, app);
            }
        }
    }
    const featured = Array.from(featuredById.values());
    return { rows: ordered, featured, all: Array.from(all.values()).filter(app => app.name && !settings.hidden.includes(app.id)) };
}

function artwork(app, key) {
    const names = { card: "header.jpg", backdrop: "library_hero.jpg", logo: "logo.png" };
    return app[key] || (app.appid && names[key]
        ? "https://shared.fastly.steamstatic.com/store_item_assets/steam/apps/" + app.appid + "/" + names[key] : "");
}

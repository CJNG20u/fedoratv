// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
.pragma library

const launchers = [
    "steam", "com.valvesoftware.steam", "heroic", "com.heroicgameslauncher.hgl",
    "lutris", "net.lutris.lutris", "bottles", "com.usebottles.bottles",
    "retroarch", "org.libretro.retroarch", "moonlight", "com.moonlight_stream.moonlight"
];

function isGame(categories, id) {
    return Array.from(categories || []).some(category => category === "Game" || category === "Emulator")
        || launchers.includes(id.toLowerCase().replace(/\.desktop$/, ""));
}

function isSteam(app) {
    return ["steam", "com.valvesoftware.steam"].includes(app.id.toLowerCase());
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
    return {
        pinned: settings.pinned.filter(value => value !== id).concat(add ? [id] : []),
        hidden: settings.hidden.filter(value => value !== id).concat(add ? [] : [id]),
        order: settings.order
    };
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
    return { pinned: settings.pinned, hidden: settings.hidden,
        order: order.concat(settings.order.filter(value => !order.includes(value))) };
}

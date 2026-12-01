// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
.pragma library

function normalize(id) {
    return String(id || "").replace(/\.desktop$/, "").toLowerCase();
}

function records(snapshot, desktopApps) {
    const catalog = snapshot.catalog || [];
    const installations = snapshot.installed || [];
    const catalogById = new Map();
    for (const item of catalog) {
        for (const id of [item.id].concat(item.aliases || [])) {
            catalogById.set(normalize(id), item);
        }
    }
    const installed = installations.map(item => {
        const curated = catalogById.get(normalize(item.id));
        const desktop = desktopApps.find(app => normalize(app.id) === normalize(item.id));
        return Object.assign({}, curated || {}, item, {
            uid: item.scope + "/" + item.ref,
            kind: "flatpak",
            name: curated?.name || item.name,
            summary: curated?.summary || item.summary,
            desktop,
            installed: true,
            source: item.origin === "flathub" ? "Flathub" : item.origin || "Flatpak"
        });
    });
    const featured = catalog.map(item => {
        const ids = [item.id].concat(item.aliases || []).map(normalize);
        const known = installed.find(app => ids.includes(normalize(app.id)));
        const desktop = known?.desktop || desktopApps.find(app => ids.includes(normalize(app.id)))
            || (item.desktopKey && desktopApps.find(app => app.key === item.desktopKey));
        const source = known?.source || ({ flatpak: "Flathub", web: "Web app",
            external: "Upstream download", unavailable: "Desktop installation" })[item.kind];
        const result = Object.assign({}, item, known || {}, { uid: "catalog/" + item.id, desktop, source });
        result.installed = !!known || !!desktop;
        return result;
    });
    const external = featured.filter(item => item.installed && !item.ref);
    return { featured, installed: installed.concat(external) };
}

function search(data, query) {
    const terms = query.trim().toLowerCase().split(/\s+/);
    if (!query.trim()) {
        return [];
    }
    const curated = new Set(data.featured.filter(app => app.ref).map(app => app.ref));
    return data.featured.concat(data.installed.filter(app => app.ref && !curated.has(app.ref))).filter(app => {
        const text = [app.name, app.summary, app.id].join(" ").toLowerCase();
        return terms.every(term => text.includes(term));
    });
}

function status(app) {
    if (app.update) {
        return "update";
    }
    if (app.installed) {
        return "installed";
    }
    return app.kind === "flatpak" ? "available" : app.kind;
}

function terminal(job) {
    return ["completed", "failed", "cancelled"].includes(job.status);
}

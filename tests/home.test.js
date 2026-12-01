// SPDX-License-Identifier: MIT
const assert = require("node:assert/strict");
const fs = require("node:fs");
const test = require("node:test");
const vm = require("node:vm");
const path = require("node:path");

const ui = path.join(__dirname, "../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui");
const home = fs.readFileSync(path.join(ui, "HomeScreen.qml"), "utf8");
const context = vm.createContext({ Plasmoid: { configuration: { homeLayout: "{}" } } });
const source = fs.readFileSync(path.join(ui, "gtv/home.js"), "utf8");
context.Home = vm.runInContext(source + "\n({ settings, ordered })", context);
const ids = order => Array.from(order, row => row.id);
const rows = ["picks", "continue", "apps", "youtube", "addon"].map(id => ({ id }));

test("saved layout survives round trips, new catalogs append and defaults restore", () => {
    const { Home, Plasmoid } = context;
    for (const name of ["toggleHome", "moveHome"]) {
        const snippet = home.match(new RegExp(`    function ${name}\\([^]*?\\n    }`))[0];
        vm.runInContext(snippet, context);
    }
    assert.deepEqual(ids(Home.ordered(rows, Home.settings("{}").order)), ids(rows));
    context.configuredRows = rows;
    context.moveHome("youtube", -1);
    context.toggleHome("continue");
    const layout = Home.settings(Plasmoid.configuration.homeLayout);
    assert.deepEqual(Array.from(layout.hidden), ["continue"]);
    const refreshed = rows.filter(row => row.id !== "addon").concat({ id: "new" });
    assert.deepEqual(ids(Home.ordered(refreshed, layout.order)), ["picks", "continue", "youtube", "apps", "new"]);
});

test("cached title art stays associated with one ID and metadata omits branding", () => {
    for (const name of ["fileUrl", "toTitle"]) {
        vm.runInContext(home.match(new RegExp(`    function ${name}\\([^]*?\\n    }`))[0], context);
    }
    context.root = context;
    const title = context.toTitle({
        id: "tt123", provider: "Stremio", category: "Movie · Comedy", year: "1999", title: "Title",
        backdrop: "/cache/tt123 #?.jpg", logo: "/cache/tt123.png", card: "/cache/tt123-card.jpg"
    });
    assert.equal(title.id, "tt123");
    assert.equal(title.tag, "Movie · Comedy  ·  1999");
    assert.equal(title.backdrop, "file:///cache/tt123%20%23%3F.jpg");
    assert.equal(title.logo, "file:///cache/tt123.png");
    assert.equal(title.card, "file:///cache/tt123-card.jpg");
});

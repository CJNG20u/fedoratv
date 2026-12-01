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

// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import "games.js" as Games

FocusScope {
    id: page
    required property var host
    required property var rows
    required property var commands
    required property var metadata
    readonly property bool keyboardOpen: search.keyboardOpen
    readonly property var sections: [hero, shortcuts, search].concat(
        Array.from({length: rowsView.count}, (_, i) => rowsView.itemAt(i)).filter(Boolean))
    readonly property var previewRow: {
        if (!visible) {
            return null;
        }
        const candidates = sections.slice(3);
        return candidates.find(row => row.hoverIndex >= 0)
            || candidates.find(row => row.activeFocus) || null;
    }
    readonly property var selected: previewRow?.model?.[previewRow.previewIndex] || null
    readonly property var featured: rows[0]?.items[0] || commands[0] || null
    readonly property var artworkTarget: visible ? selected || featured : null
    onRowsChanged: {
        const next = rows.map(row => row.key);
        for (let i = 0; i < next.length; ++i) {
            let found = i;
            while (found < rowKeys.count && rowKeys.get(found).rowKey !== next[i]) {
                ++found;
            }
            if (found === rowKeys.count) {
                rowKeys.insert(i, { rowKey: next[i] });
            } else if (found !== i) {
                rowKeys.move(found, i, 1);
            }
        }
        if (rowKeys.count > next.length) {
            rowKeys.remove(next.length, rowKeys.count - next.length);
        }
    }
    ListModel { id: rowKeys }
    onArtworkTargetChanged: artworkDelay.restart()

    function focusFirst() {
        return host.moveFocus(sections, null, 1) && hero.activeFocus;
    }

    function focusGame(id) {
        for (const row of sections.slice(3)) {
            const index = row.model?.findIndex(app => app.id === id) ?? -1;
            if (index >= 0 && row.visible) {
                row.currentIndex = index;
                row.forceActiveFocus();
                return;
            }
        }
        shortcuts.forceActiveFocus();
    }

    function art(app, key) {
        const custom = host.fileUrl(app.artwork);
        return custom || app[key] || metadata[app.id]?.[key] || Games.artwork(app, key);
    }

    function heroItem(app) {
        const details = metadata[app.id] || {};
        return { id: app.id, kind: "game", app, title: app.name, icon: app.icon,
            card: art(app, "card"), backdrop: art(app, "backdrop"), logo: app.artwork ? "" : art(app, "logo"),
            synopsis: details.description || "",
            tag: [app.installed ? i18n("Installed") : "", details.genre, details.release,
                details.price, details.discount ? "−" + details.discount + "%" : ""].filter(Boolean).join("  ·  "),
            actionLabel: host.gameActionLabel(app) };
    }

    Timer {
        id: artworkDelay
        interval: 350
        onTriggered: {
            page.host.loadSteamArtwork(page.artworkTarget)
        }
    }

    Component {
        id: gameCard
        GtvCard {
            id: tile
            required property var modelData
            required property int index
            readonly property var row: page.sections.slice(1).find(section => section.listView === tile.ListView.view)
            cardWidth: page.host.cardW
            cardHeight: page.host.cardH
            glass: true
            dynamicColors: false
            menuOnHold: !modelData.run
            text: modelData.name
            subtitle: modelData.installed ? i18n("Installed") : ""
            iconSource: modelData.icon
            artworkSource: modelData.run ? "" : page.art(modelData, "card")
            onPointerSelected: if (row) row.currentIndex = index
            HoverHandler {
                id: hover
                onHoveredChanged: {
                    const row = tile.row;
                    if (row && row.previewEnabled) {
                        row.hoverIndex = hovered ? tile.index : (row.hoverIndex === tile.index ? -1 : row.hoverIndex);
                    }
                }
            }
            TapHandler {
                acceptedButtons: Qt.RightButton
                enabled: !tile.modelData.run
                onTapped: {
                    tile.pointerSelected();
                    tile.forceActiveFocus(Qt.MouseFocusReason);
                    page.host.openGameActions(tile.modelData, tile);
                }
            }
            onActivated: page.host.activateGame(modelData, tile)
            onMenuRequested: if (!modelData.run) page.host.openGameActions(modelData, tile)
        }
    }

    GtvHero {
        id: hero
        objectName: "steamHero"
        anchors { top: parent.top; left: parent.left; right: parent.right }
        height: Math.min(page.host.heroH, parent.height * 0.64)
        sideMargin: page.host.sideMargin
        overlap: 0
        dynamicColors: false
        showPreviewTextImmediately: true
        items: page.featured ? [page.heroItem(page.featured)] : []
        previewItems: page.previewRow?.model?.map(app => page.heroItem(app)) || []
        previewIndex: page.previewRow?.previewIndex ?? -1
        onLaunchRequested: item => page.host.activateGame(item.app, hero)
        onMenuRequested: item => page.host.openGameActions(item.app, hero)
        onNavigateUp: page.host.moveFocus(page.sections, hero, -1)
        onNavigateDown: page.host.moveFocus(page.sections, hero, 1)
        onGotFocus: flick.contentY = 0
    }

    Flickable {
        id: flick
        anchors { top: hero.bottom; bottom: parent.bottom; left: parent.left; right: parent.right }
        clip: true
        contentWidth: width
        contentHeight: stack.implicitHeight + 60 * page.host.u
        boundsBehavior: Flickable.StopAtBounds

        ColumnLayout {
            id: stack
            width: flick.width
            spacing: 18 * page.host.u

            GtvRow {
                id: shortcuts
                sideMargin: page.host.sideMargin
                cardWidth: page.host.cardW
                cardHeight: page.host.cardH
                model: page.commands
                delegate: gameCard
                onNavigateUp: page.host.moveFocus(page.sections, shortcuts, -1)
                onNavigateDown: page.host.moveFocus(page.sections, shortcuts, 1)
                onGotFocus: page.host.ensureVisible(flick, shortcuts, 0)
            }

            GtvSearchField {
                id: search
                Layout.leftMargin: page.host.sideMargin
                Layout.preferredWidth: Math.min(stack.width / 2, 500 * page.host.u)
                placeholderText: i18n("Search games")
                keyboardParent: page.host
                onNavigateUp: page.host.moveFocus(page.sections, search, -1)
                onNavigateDown: page.host.moveFocus(page.sections, search, 1)
                onActiveFocusChanged: if (activeFocus) page.host.ensureVisible(flick, search, 0)
            }

            Repeater {
                id: rowsView
                model: rowKeys
                delegate: GtvRow {
                    id: row
                    required property string rowKey
                    readonly property var entry: page.rows.find(item => item.key === rowKey)
                    objectName: "steamRow-" + rowKey
                    title: page.host.steamRowTitles[rowKey]
                    readonly property var filtered: Games.search(entry?.items || [], search.text)
                    onFilteredChanged: {
                        if (JSON.stringify(model) !== JSON.stringify(filtered)) {
                            const selectedId = model?.[currentIndex]?.id;
                            model = filtered;
                            const index = filtered.findIndex(app => app.id === selectedId);
                            if (index >= 0) {
                                currentIndex = index;
                            }
                        }
                    }
                    Component.onCompleted: if (!model) model = filtered
                    sideMargin: page.host.sideMargin
                    cardWidth: page.host.cardW
                    cardHeight: page.host.cardH
                    previewEnabled: true
                    delegate: gameCard
                    onNavigateUp: page.host.moveFocus(page.sections, row, -1)
                    onNavigateDown: page.host.moveFocus(page.sections, row, 1)
                    onGotFocus: page.host.ensureVisible(flick, row, 0)
                }
            }
        }
    }
}

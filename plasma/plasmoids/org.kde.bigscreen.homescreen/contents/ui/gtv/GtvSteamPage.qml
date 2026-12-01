// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import "games.js" as Games

FocusScope {
    id: page
    required property var host
    required property var rows
    required property var commands
    required property var metadata
    property var featuredGames: []
    property string feedStatus
    property bool retryDiscovery: false
    signal retryRequested()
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
    readonly property var featured: featuredGames.slice(0, 6).find(app => !metadata[app.id]?.missingHero)
        || featuredGames[0] || null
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
        if (!featured) {
            shortcuts.focusButton(0);
            return shortcuts.activeFocus;
        }
        hero.forceActiveFocus();
        return hero.activeFocus;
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
        shortcuts.focusButton(0);
    }

    function art(app, key) {
        const custom = host.fileUrl(app.artwork);
        return custom || metadata[app.id]?.[key] || app[key]
            || (key === "card" ? metadata[app.id]?.header : "") || Games.artwork(app, key);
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
            cardWidth: page.host.posterW
            cardHeight: Math.round(cardWidth * 9 / 16)
            fillArtwork: true
            glass: true
            dynamicColors: false
            menuOnHold: true
            text: modelData.name
            subtitle: modelData.installed ? i18n("Installed") : ""
            iconSource: modelData.icon
            artworkSource: page.art(modelData, "card")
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
                onTapped: {
                    tile.pointerSelected();
                    tile.forceActiveFocus(Qt.MouseFocusReason);
                    page.host.openGameActions(tile.modelData, tile);
                }
            }
            onActivated: page.host.activateGame(modelData, tile)
            onMenuRequested: page.host.openGameActions(modelData, tile)
        }
    }

    GtvHero {
        id: hero
        objectName: "steamHero"
        anchors { top: parent.top; left: parent.left; right: parent.right }
        height: page.featured ? page.host.heroH : Math.min(page.host.heroH, page.host.contentTop + 185 * page.host.u)
        sideMargin: page.host.sideMargin
        overlap: page.featured ? page.host.heroOverlap : 68 * page.host.u
        compactFallback: true
        dynamicColors: false
        showPreviewTextImmediately: true
        items: page.featured ? [page.heroItem(page.featured)] : [{ title: i18n("Steam"), hideAction: true }]
        previewItems: page.previewRow?.model?.map(app => page.heroItem(app)) || []
        previewIndex: page.previewRow?.previewIndex ?? -1
        onLaunchRequested: item => { if (item.app) page.host.activateGame(item.app, hero); }
        onMenuRequested: item => { if (item.app) page.host.openGameActions(item.app, hero); }
        onNavigateUp: page.host.moveFocus(page.sections, hero, -1)
        onNavigateDown: shortcuts.focusButton(0)
        onGotFocus: flick.contentY = 0
    }

    Flickable {
        id: flick
        objectName: "steamRowsViewport"
        anchors { top: hero.bottom; topMargin: -hero.overlap; bottom: parent.bottom; left: parent.left; right: parent.right }
        clip: true
        contentWidth: width
        contentHeight: stack.implicitHeight + 60 * page.host.u
        boundsBehavior: Flickable.StopAtBounds

        ColumnLayout {
            id: stack
            width: flick.width
            spacing: 18 * page.host.u

            FocusScope {
                id: shortcuts
                Layout.leftMargin: page.host.sideMargin
                Layout.rightMargin: page.host.sideMargin
                Layout.fillWidth: true
                implicitHeight: buttons.implicitHeight + 12 * page.host.u
                objectName: "steamShortcuts"
                property int currentIndex: 0

                function focusButton(index) {
                    const target = index === shortcutRepeater.count && retryButton.visible
                        ? retryButton : shortcutRepeater.itemAt(index);
                    if (target) {
                        currentIndex = index;
                        target.forceActiveFocus();
                    }
                }
                onActiveFocusChanged: if (activeFocus) page.host.ensureVisible(flick, shortcuts, 0)
                Keys.onUpPressed: page.host.moveFocus(page.sections, shortcuts, -1)
                Keys.onDownPressed: page.host.moveFocus(page.sections, shortcuts, 1)
                Keys.onLeftPressed: focusButton(Math.max(0, currentIndex - 1))
                Keys.onRightPressed: focusButton(Math.min(shortcutRepeater.count - (retryButton.visible ? 0 : 1), currentIndex + 1))

                Flow {
                    id: buttons
                    y: 8 * page.host.u
                    width: parent.width
                    spacing: 14 * page.host.u
                    Repeater {
                        id: shortcutRepeater
                        model: page.commands.length
                        delegate: GtvTab {
                            id: button
                            required property int index
                            readonly property var command: page.commands[index]
                            objectName: "steamShortcut-" + command.id
                            width: implicitWidth
                            height: implicitHeight
                            focus: shortcuts.currentIndex === index
                            text: command.name
                            iconName: command.icon
                            onActiveFocusChanged: if (activeFocus) shortcuts.currentIndex = index
                            onActivated: command.run(button)
                            Rectangle {
                                anchors.fill: parent
                                z: -1
                                radius: height / 2
                                color: Qt.rgba(1, 1, 1, 0.13)
                            }
                        }
                    }
                    GtvTab {
                        id: retryButton
                        objectName: "steamShortcut-retry-discovery"
                        visible: page.retryDiscovery
                        width: implicitWidth
                        height: implicitHeight
                        text: i18n("Retry discovery")
                        iconName: "view-refresh"
                        onActiveFocusChanged: if (activeFocus) shortcuts.currentIndex = shortcutRepeater.count
                        onActivated: {
                            shortcuts.focusButton(0);
                            page.retryRequested();
                        }
                    }
                }
            }

            QQC2.Label {
                Layout.leftMargin: page.host.sideMargin
                Layout.rightMargin: page.host.sideMargin
                Layout.fillWidth: true
                objectName: "steamFeedStatus"
                text: page.feedStatus
                visible: text.length > 0
                color: "#d1d5df"
                font.pixelSize: 18 * page.host.u
                wrapMode: Text.WordWrap
            }

            GtvSearchField {
                id: search
                Layout.leftMargin: page.host.sideMargin
                Layout.preferredWidth: Math.min(stack.width / 2, 500 * page.host.u)
                placeholderText: i18n("Search games")
                keyboardParent: page.host
                Layout.preferredHeight: 46 * page.host.u
                font.pixelSize: 18 * page.host.u
                color: "white"
                placeholderTextColor: "#bdc1c6"
                background: Rectangle {
                    radius: height / 2
                    color: "#232731"
                    border.color: search.activeFocus ? "white" : "#444956"
                    border.width: search.activeFocus ? 2 : 1
                }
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
                    cardWidth: page.host.posterW
                    cardHeight: Math.round(cardWidth * 9 / 16)
                    itemSpacing: page.host.posterSpacing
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

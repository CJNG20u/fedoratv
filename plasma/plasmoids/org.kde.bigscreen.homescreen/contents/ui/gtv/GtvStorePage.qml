// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Window
import org.kde.bigscreen as Bigscreen
import "store.js" as Store

FocusScope {
    id: page

    required property Item popupHost
    required property real sideMargin
    required property real contentTop
    required property real cardWidth
    required property real cardHeight
    required property var desktopApps
    signal navigateUp()
    signal requested(var args, var callback)
    signal appsChanged(var job)
    signal openApp(var app)
    signal addApp(var app, bool games)
    readonly property bool dialogOpen: details.opened || confirm.opened
    readonly property real u: Math.max(0.6, Screen.height / 1080)
    property var snapshot: ({})
    readonly property var storeData: Store.records(snapshot, desktopApps)
    readonly property var availableUpdates: storeData.installed.filter(app => app.update)
    property string pendingCatalogId: ""
    property Item pendingSearchTarget
    property var pendingSearchRestore
    property bool reading: false
    property bool refreshPending: false
    property bool polling: false
    property string notice: ""
    property var job: ({})
    readonly property bool userFlathub: snapshot.flathub?.includes("user") ?? false
    readonly property bool busy: !!job.id && !Store.terminal(job)
    property var previousRequest: []
    property string selectedId: ""
    property var selectedFallback: null
    readonly property var selected: storeData.featured.concat(storeData.installed).find(item => item.uid === selectedId)
        || (selectedFallback?.ref ? storeData.featured.find(item => item.id === selectedFallback.id) : null)
        || (selectedFallback?.ref ? Object.assign({}, selectedFallback, { ref: "", installed: false,
            desktop: null, removed: true }) : selectedFallback)
    property var metadata: ({})
    property int detailRequest: 0
    property Item returnTarget: null
    property int returnRow: -1
    property var returnToSearch
    property bool confirmFlathub: false

    function focusFirst() {
        refreshButton.forceActiveFocus();
        catalogView.contentY = 0;
        if (!snapshot.catalog || lightweightSnapshot) {
            refresh();
        }
        return true;
    }

    function openCatalogApp(id) {
        focusFirst();
        pendingCatalogId = id;
        if (!reading && snapshot.catalog) {
            openPendingCatalogApp();
        }
    }

    function openCatalogAppFromSearch(id, target, restore) {
        pendingCatalogId = id;
        pendingSearchTarget = target;
        pendingSearchRestore = restore;
        if (snapshot.catalog) {
            openPendingCatalogApp();
        } else {
            prepareSearch();
        }
    }

    function openPendingCatalogApp() {
        if (!pendingCatalogId) {
            return;
        }
        const app = storeData.featured.find(item => item.uid === "catalog/" + pendingCatalogId);
        pendingCatalogId = "";
        if (pendingSearchRestore) {
            if (app && pendingSearchTarget?.visible) {
                showDetails(app, pendingSearchTarget, -1, pendingSearchRestore);
            }
            pendingSearchTarget = null;
            pendingSearchRestore = null;
        } else if (app && visible) {
            showDetails(app, refreshButton, -1);
        }
    }

    property bool lightweightSnapshot: false

    function prepareSearch() {
        if (!snapshot.catalog && !reading) {
            refresh(true);
        }
    }

    function refresh(lightweight) {
        if (reading) {
            refreshPending = !lightweight || refreshPending;
            return;
        }
        reading = true;
        requested(lightweight ? ["snapshot", "local"] : ["snapshot"], result => {
            reading = false;
            notice = result.error || (result.warnings || []).join(" ");
            if (result.catalog) {
                var focused = details.opened ? page.Window.window?.activeFocusItem : null;
                lightweightSnapshot = !!lightweight;
                snapshot = result;
                openPendingCatalogApp();
                if (focused && !focused.visible) {
                    closeButton.forceActiveFocus();
                }
            }
            if (refreshPending) {
                refreshPending = false;
                refresh();
            }
        });
    }

    function moveFocus(from, direction) {
        const sections = Array.from({ length: rows.count }, (_, index) => rows.itemAt(index));
        let index = sections.indexOf(from) + direction;
        while (index >= 0 && index < sections.length) {
            const item = sections[index];
            if (item?.visible) {
                item.forceActiveFocus();
                return;
            }
            index += direction;
        }
        if (direction < 0) {
            refreshButton.forceActiveFocus();
        }
    }

    function ensureVisible(row) {
        const top = row.y;
        const bottom = top + row.height;
        if (top < catalogView.contentY) {
            catalogView.contentY = top;
        } else if (bottom > catalogView.contentY + catalogView.height) {
            catalogView.contentY = Math.min(catalogView.contentHeight - catalogView.height,
                bottom - catalogView.height);
        }
    }

    function showDetails(app, target, rowIndex, restoreSearch) {
        returnToSearch = restoreSearch;
        selectedId = app.uid;
        selectedFallback = app;
        returnTarget = target;
        returnRow = rowIndex;
        metadata = {};
        screenshot.index = 0;
        details.open();
        const id = ++detailRequest;
        if (app.kind === "flatpak" && snapshot.available) {
            requested(["details", app.id, app.scope || "", app.origin || ""], result => {
                if (detailRequest === id && !result.error) {
                    metadata = result;
                }
            });
        }
    }

    function restoreCardFocus() {
        if (returnToSearch) {
            returnToSearch(selectedId, returnTarget);
            return;
        }
        if (!page.visible) {
            return;
        }
        if (returnTarget?.visible) {
            returnTarget.forceActiveFocus();
            return;
        }
        const row = rows.itemAt(returnRow) as GtvRow;
        const index = row?.model.findIndex(item => item.uid === selectedId) ?? -1;
        if (row?.visible && index >= 0) {
            row.currentIndex = index;
            row.forceActiveFocus();
        } else {
            focusFirst();
        }
    }

    function launch() {
        if (selected?.desktop || selected?.ref || selected?.url) {
            openApp(selected);
        }
    }

    function submit(operation, app) {
        if (busy) {
            return;
        }
        const args = ["start", operation, app?.id || "", app?.scope || "", app?.ref || ""];
        previousRequest = args;
        job = { id: "starting", status: "running", progress: null, message: i18n("Starting…") };
        requested(args, result => {
            job = result.error ? { status: "failed", message: result.error } : result;
            if (Store.terminal(job) && page.visible && !details.opened) {
                retryButton.forceActiveFocus();
            }
        });
    }

    function poll() {
        if (polling || !busy || job.id === "starting") {
            return;
        }
        polling = true;
        requested(["poll", job.id], result => {
            polling = false;
            var wasCancelling = detailCancel.activeFocus || cancelButton.activeFocus;
            if (result.error) {
                job = { status: "failed", message: result.error };
            } else {
                job = result;
            }
            if (Store.terminal(job)) {
                appsChanged(job);
                refresh(!page.visible);
                if (wasCancelling && job.status === "completed") {
                    if (details.opened) {
                        closeButton.forceActiveFocus();
                    } else if (page.visible) {
                        refreshButton.forceActiveFocus();
                    }
                }
            }
        });
    }

    function cancel() {
        if (busy && job.id !== "starting") {
            requested(["cancel", job.id], result => {
                if (result.error) {
                    notice = result.error;
                } else if (busy) {
                    job = Object.assign({}, job, { message: i18n("Cancelling…") });
                }
            });
        }
    }

    function retry() {
        if (previousRequest.length && !busy) {
            const [, operation, id, scope, ref] = previousRequest;
            submit(operation, { id, scope, ref });
        }
    }

    function badge(app) {
        if (app.removed) {
            return i18n("Uninstalled");
        }
        switch (Store.status(app)) {
        case "update": return i18n("Update available");
        case "installed": return i18n("Installed");
        case "web": return i18n("Browser shortcut");
        case "external": return i18n("Manual download");
        case "unavailable": return i18n("Unavailable here");
        default: return i18n("Available");
        }
    }

    function normalSource(app) {
        if (app.installed && !app.ref && app.desktop) {
            return i18n("Desktop installation");
        }
        if (app.kind === "flatpak") {
            const origin = app.source || "Flathub";
            const packaging = app.community && origin === "Flathub" ? i18n(" (community package)") : "";
            return app.scope ? origin + packaging + " · " + (app.scope === "user" ? i18n("User") : i18n("System"))
                : origin + packaging;
        }
        return app.source || "";
    }

    function appIcon(app) {
        return app.desktop?.icon || app.icon || (app.kind === "web" ? "internet-web-browser"
            : app.group === "gaming" ? "input-gamepad" : "applications-multimedia");
    }

    Timer {
        interval: 850
        running: page.busy
        repeat: true
        onTriggered: page.poll()
    }

    Row {
        id: toolbar
        x: page.sideMargin
        y: page.contentTop
        spacing: 20 * page.u

        GtvTab {
            id: refreshButton
            text: i18n("Refresh")
            KeyNavigation.right: setupButton
            Keys.onUpPressed: page.navigateUp()
            Keys.onDownPressed: page.moveFocus(null, 1)
            onActivated: page.refresh()
        }
        GtvTab {
            id: setupButton
            text: i18n("Enable Flathub")
            visible: page.snapshot.available === true && !page.userFlathub
            KeyNavigation.left: refreshButton
            KeyNavigation.right: updateAll
            Keys.onUpPressed: page.navigateUp()
            Keys.onDownPressed: page.moveFocus(null, 1)
            onActivated: page.submit("setup")
        }
        GtvTab {
            id: updateAll
            text: i18n("Update all")
            visible: page.availableUpdates.length > 0
            KeyNavigation.left: setupButton
            KeyNavigation.right: cancelButton
            Keys.onUpPressed: page.navigateUp()
            Keys.onDownPressed: page.moveFocus(null, 1)
            onActivated: page.submit("update-all")
        }
        GtvTab {
            id: cancelButton
            text: i18n("Cancel")
            visible: page.busy
            KeyNavigation.left: updateAll
            KeyNavigation.right: retryButton
            Keys.onUpPressed: page.navigateUp()
            Keys.onDownPressed: page.moveFocus(null, 1)
            onActivated: page.cancel()
        }
        GtvTab {
            id: retryButton
            text: i18n("Retry")
            visible: ["failed", "cancelled"].includes(page.job.status)
            KeyNavigation.left: cancelButton
            Keys.onUpPressed: page.navigateUp()
            Keys.onDownPressed: page.moveFocus(null, 1)
            onActivated: page.retry()
        }
    }

    QQC2.Label {
        id: messages
        x: page.sideMargin
        y: toolbar.y + toolbar.height + 10 * page.u
        width: page.width - 2 * x
        textFormat: Text.PlainText
        wrapMode: Text.WordWrap
        maximumLineCount: 2
        elide: Text.ElideRight
        color: "#bdc1c6"
        text: page.job.message || page.notice
            || (page.reading ? i18n("Checking Flatpak…") : page.snapshot.available === false
                ? i18n("Flatpak is missing. Install the optional flatpak package to manage apps.") : "")
    }

    QQC2.ProgressBar {
        id: progress
        x: page.sideMargin
        y: messages.y + messages.height + 6 * page.u
        width: page.width - 2 * x
        visible: page.busy
        from: 0
        to: 100
        indeterminate: page.job.progress === null
        value: page.job.progress ?? 0
    }

    Flickable {
        id: catalogView
        anchors.top: page.busy ? progress.bottom : messages.bottom
        anchors.topMargin: 14 * page.u
        anchors.bottom: parent.bottom
        width: parent.width
        contentHeight: rowsColumn.height + 24 * page.u
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
            id: rowsColumn
            width: catalogView.width
            spacing: 20 * page.u

            Repeater {
                id: rows
                model: [
                    { title: i18n("Featured apps"), items: page.storeData.featured.filter(app => app.featured) },
                    { title: i18n("Movies and TV"), items: page.storeData.featured.filter(app => app.group === "movies") },
                    { title: i18n("YouTube"), items: page.storeData.featured.filter(app => app.group === "youtube") },
                    { title: i18n("Gaming"), items: page.storeData.featured.filter(app => app.group === "gaming") },
                    { title: i18n("Music and media"), items: page.storeData.featured.filter(app => app.group === "music") },
                    { title: i18n("Streaming services"), items: page.storeData.featured.filter(app => app.group === "streaming") },
                    { title: i18n("Installed apps"), items: page.storeData.installed },
                    { title: i18n("Available updates"), items: page.availableUpdates }
                ]
                delegate: GtvRow {
                    id: storeRow
                    required property var modelData
                    required property int index
                    width: catalogView.width
                    title: modelData.title
                    model: modelData.items
                    sideMargin: page.sideMargin
                    cardWidth: page.cardWidth
                    cardHeight: page.cardHeight
                    onNavigateUp: page.moveFocus(storeRow, -1)
                    onNavigateDown: page.moveFocus(storeRow, 1)
                    onGotFocus: page.ensureVisible(storeRow)
                    delegate: GtvCard {
                        id: tile
                        required property var modelData
                        required property int index
                        cardWidth: storeRow.cardWidth
                        cardHeight: storeRow.cardHeight
                        text: modelData.name
                        subtitle: modelData.summary || ""
                        statusLine: page.badge(modelData) + " · " + page.normalSource(modelData)
                        iconSource: page.appIcon(modelData)
                        artworkSource: modelData.artwork || ""
                        onPointerSelected: storeRow.currentIndex = index
                        onActivated: page.showDetails(modelData, tile, storeRow.index)
                        onMenuRequested: page.showDetails(modelData, tile, storeRow.index)
                    }
                }
            }
        }
    }

    QQC2.Popup {
        id: details
        objectName: "storeDetailsPopup"
        parent: page.popupHost
        anchors.centerIn: parent
        width: Math.min(parent.width - 40 * page.u, 1040 * page.u)
        padding: 24 * page.u
        modal: true
        focus: true
        closePolicy: QQC2.Popup.CloseOnEscape
        Bigscreen.BackHandler.enabled: details.opened && !confirm.opened
        Bigscreen.BackHandler.onActivated: details.close()
        onOpened: {
            if (primary.visible) {
                primary.forceActiveFocus();
            } else {
                closeButton.forceActiveFocus();
            }
        }
        onClosed: {
            ++page.detailRequest;
            page.restoreCardFocus();
            page.returnTarget = null;
            page.returnToSearch = null;
        }

        contentItem: Column {
            spacing: 10 * page.u
            Keys.onBackPressed: details.close()
            QQC2.Label {
                width: parent.width
                textFormat: Text.PlainText
                text: page.selected?.name || ""
                font.pixelSize: 34 * page.u
            }
            QQC2.Label {
                width: parent.width
                textFormat: Text.PlainText
                text: page.selected ? page.badge(page.selected) + " · " + page.normalSource(page.selected) : ""
                color: "#bdc1c6"
            }
            QQC2.Label {
                width: parent.width
                wrapMode: Text.WordWrap
                maximumLineCount: 4
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: page.metadata.description || page.selected?.summary || ""
            }
            QQC2.Label {
                width: parent.width
                wrapMode: Text.WordWrap
                textFormat: Text.PlainText
                text: [
                    page.selected?.publisher || page.metadata.publisher,
                    page.selected?.version || page.metadata.version,
                    page.metadata.download ? i18n("Download %1", page.metadata.download) : "",
                    page.selected?.remote
                ].filter(value => value).join(" · ")
            }
            GtvCard {
                id: screenshot
                property int index: 0
                property var images: page.metadata.screenshots || []
                visible: images.length > 0
                anchors.horizontalCenter: parent.horizontalCenter
                cardWidth: Math.min(parent.width, 440 * page.u)
                cardHeight: Math.min(cardWidth * 9 / 16, details.parent.height * 0.27)
                showLabel: false
                artworkSource: images[index] || ""
                iconSource: "image-x-generic"
                Keys.onLeftPressed: index = (index + images.length - 1) % images.length
                Keys.onRightPressed: index = (index + 1) % images.length
                Keys.onDownPressed: closeButton.forceActiveFocus()
                onActivated: index = (index + 1) % images.length
            }
            QQC2.Label {
                width: parent.width
                visible: !!page.job.message
                wrapMode: Text.WordWrap
                maximumLineCount: 2
                elide: Text.ElideRight
                textFormat: Text.PlainText
                text: page.job.message || ""
            }
            QQC2.ProgressBar {
                width: parent.width
                visible: page.busy
                from: 0
                to: 100
                indeterminate: page.job.progress === null
                value: page.job.progress ?? 0
            }
            Grid {
                id: detailActions
                columns: 3

                function moveAction(direction) {
                    const actions = [primary, updateButton, uninstallButton, pinButton,
                        gameButton, detailCancel, closeButton].filter(action => action.visible && action.enabled);
                    const index = actions.findIndex(action => action.activeFocus);
                    const next = index + direction;
                    if (next >= 0 && next < actions.length) {
                        actions[next].forceActiveFocus();
                    } else if (direction === -columns && index < columns && screenshot.visible) {
                        screenshot.forceActiveFocus();
                    } else if (direction === columns && next >= actions.length
                               && index < actions.length - 1) {
                        actions[actions.length - 1].forceActiveFocus();
                    }
                }

                Keys.onLeftPressed: moveAction(-1)
                Keys.onRightPressed: moveAction(1)
                Keys.onUpPressed: moveAction(-columns)
                Keys.onDownPressed: moveAction(columns)
                rowSpacing: 10 * page.u
                columnSpacing: 14 * page.u
                GtvTab {
                    id: primary
                    readonly property bool canInstall: page.selected?.kind === "flatpak" && page.snapshot.available === true && !page.selected?.removed
                    visible: !!page.selected && (page.selected.installed || page.selected.url || canInstall)
                    text: page.selected?.installed ? i18n("Open")
                        : page.selected?.kind === "web" ? i18n("Open in browser")
                        : page.selected?.kind === "external" ? i18n("Upstream download")
                        : i18n("Install")
                    onActivated: {
                        if (page.selected.installed || page.selected.url) {
                            details.close();
                            page.launch();
                        } else if (!page.busy) {
                            if (page.userFlathub) {
                                page.submit("install", page.selected);
                            } else {
                                page.confirmFlathub = true;
                                confirm.open();
                            }
                        }
                    }
                }
                GtvTab {
                    id: updateButton
                    text: i18n("Update")
                    visible: !!page.selected?.update
                    onActivated: page.submit("update", page.selected)
                }
                GtvTab {
                    id: uninstallButton
                    text: i18n("Uninstall")
                    visible: !!page.selected?.ref
                    onActivated: {
                        if (!page.busy) {
                            page.confirmFlathub = false;
                            confirm.open();
                        }
                    }
                }
                GtvTab {
                    id: pinButton
                    text: i18n("Add to Your apps")
                    visible: !!page.selected?.desktop
                    onActivated: page.addApp(page.selected.desktop, false)
                }
                GtvTab {
                    id: gameButton
                    text: i18n("Add to Games")
                    visible: !!page.selected?.desktop && (page.selected.group === "gaming" || page.selected.desktop.game)
                    onActivated: page.addApp(page.selected.desktop, true)
                }
                GtvTab {
                    id: detailCancel
                    text: page.busy ? i18n("Cancel transaction") : i18n("Retry")
                    visible: page.busy || ["failed", "cancelled"].includes(page.job.status)
                    onActivated: page.busy ? page.cancel() : page.retry()
                }
                GtvTab {
                    id: closeButton
                    text: i18n("Close")
                    onActivated: details.close()
                }
            }
        }
    }

    QQC2.Popup {
        id: confirm
        objectName: "storeConfirmPopup"
        parent: page.popupHost
        anchors.centerIn: parent
        width: Math.min(parent.width - 40 * page.u, 620 * page.u)
        padding: 24 * page.u
        modal: true
        focus: true
        closePolicy: QQC2.Popup.CloseOnEscape
        Bigscreen.BackHandler.enabled: confirm.opened
        Bigscreen.BackHandler.onActivated: confirm.close()
        onOpened: keepButton.forceActiveFocus()
        onClosed: {
            if (details.opened) {
                const target = page.confirmFlathub ? primary : uninstallButton;
                (target.visible ? target : closeButton).forceActiveFocus();
            }
        }

        contentItem: Column {
            spacing: 18 * page.u
            Keys.onBackPressed: confirm.close()
            QQC2.Label {
                width: parent.width
                wrapMode: Text.WordWrap
                textFormat: Text.PlainText
                text: page.confirmFlathub
                    ? i18n("Enable Flathub for your account and install %1?", page.selected?.name || "")
                    : i18n("Uninstall %1? Its application data will be kept.", page.selected?.name || "")
            }
            Row {
                spacing: 18 * page.u
                GtvTab {
                    id: keepButton
                    text: page.confirmFlathub ? i18n("Back") : i18n("Keep app")
                    KeyNavigation.right: removeButton
                    onActivated: confirm.close()
                }
                GtvTab {
                    id: removeButton
                    text: page.confirmFlathub ? i18n("Enable and install") : i18n("Uninstall")
                    KeyNavigation.left: keepButton
                    onActivated: {
                        page.submit(page.confirmFlathub ? "install-with-setup" : "uninstall", page.selected);
                        confirm.close();
                    }
                }
            }
        }
    }
}

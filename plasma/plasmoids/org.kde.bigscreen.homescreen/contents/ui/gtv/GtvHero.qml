// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
// Google TV-style full-bleed hero. Spans the full width of the screen and the
// top ~62% of it, behind the nav bar. No box, no rounded corners.
//
// Layers (bottom to top): backdrop artwork (cross-fades, slow push-in)
//   -> top scrim (nav bar legibility) -> left vignette (title legibility)
//   -> bottom-to-top fade into solid #0B0D12 (rows sit over it seamlessly)
//   -> text (tag, title logo or title, "Trending | ..." line, Watch button) + dots bottom-right.
//
// D-pad: Left/Right = previous/next item, OK = open, Menu = actions,
// Up/Down = leave. Auto-advances every 9s while not focused.
//
// items: [{ kind: "title"|"app", title, tag, synopsis, backdrop, logo, icon, key, id }]
// App items without a backdrop use ~/.local/share/fedoratv/backdrops/<key>.jpg
// when present, otherwise an accent wash with a large icon.

pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Window
import QtQuick.Controls as QQC2
import QtCore
import Qt.labs.folderlistmodel
import org.kde.kirigami as Kirigami
import org.kde.bigscreen as Bigscreen

FocusScope {
    id: hero

    signal navigateUp()
    signal navigateDown()
    signal gotFocus()
    signal launchRequested(var item)
    signal menuRequested(var item)

    property var items: []
    property var previewItems: []
    property int previewIndex: -1
    property var previewItem: null
    property bool showPreviewTextImmediately: false
    property bool compactFallback: false
    readonly property bool compactPreview: compactFallback && !artSource
    property int backdropFadeDuration: 700
    property var previewDetails: item => ""
    readonly property var carouselItem: items.length ? items[Math.min(index, items.length - 1)] : null
    readonly property var previewCandidate: previewIndex >= 0 ? (previewItems[previewIndex] || null) : null

    onPreviewCandidateChanged: {
        previewDelay.stop();
        loading = -1;
        if (previewCandidate) {
            previewDelay.restart();
        } else {
            if (showPreviewTextImmediately) {
                current = carouselItem;
                previewItem = null;
            }
            requestArtwork(carouselItem, false, 300);
        }
    }
    Timer {
        id: previewDelay
        interval: 200
        onTriggered: {
            if (hero.showPreviewTextImmediately) {
                hero.current = hero.previewCandidate;
                hero.previewItem = hero.previewCandidate;
            }
            hero.requestArtwork(hero.previewCandidate, true, 300);
        }
    }
    onCarouselItemChanged: {
        if (!previewCandidate) {
            if (showPreviewTextImmediately) {
                current = carouselItem;
            }
            requestArtwork(carouselItem, false, 700);
        }
    }
    Repeater {
        model: hero.previewCandidate ? [-1, 1] : []
        delegate: Image {
            required property int modelData
            visible: false
            asynchronous: true
            sourceSize.width: hero.backdropTextureWidth
            source: hero.artFor(hero.previewItems[hero.previewIndex + modelData], true)
        }
    }
    property int index: 0
    property real sideMargin: 96 * u
    // Height of the band at the bottom that the first row overlaps
    property real overlap: 150 * u
    // Qt Quick geometry is logical pixels; size the decoded backdrop for this screen.
    readonly property int backdropTextureWidth: Math.max(1, Math.ceil(width * Screen.devicePixelRatio))
    readonly property color pageColor: "#0B0D12"

    readonly property real u: Math.max(0.6, Screen.height / 1080)
    property var current: null

    Layout.fillWidth: true
    visible: items.length > 0
    activeFocusOnTab: true

    onItemsChanged: if (index >= items.length) index = 0
    onActiveFocusChanged: if (activeFocus) hero.gotFocus()

    Timer {
        interval: 9000
        repeat: true
        running: hero.visible && !hero.activeFocus && !hero.previewCandidate && hero.items.length > 1
        onTriggered: {
            hero.backdropFadeDuration = 700;
            hero.index = (hero.index + 1) % hero.items.length;
        }
    }

    Keys.onPressed: (event) => {
        switch (event.key) {
        case Qt.Key_Left:
            if (index > 0) {
                Bigscreen.NavigationSoundEffects.playMovingSound();
                backdropFadeDuration = 700;
                index--;
            }
            event.accepted = true;
            break;
        case Qt.Key_Right:
            if (index < items.length - 1) {
                Bigscreen.NavigationSoundEffects.playMovingSound();
                backdropFadeDuration = 700;
                index++;
            }
            event.accepted = true;
            break;
        case Qt.Key_Up:
            hero.navigateUp();
            event.accepted = true;
            break;
        case Qt.Key_Down:
            hero.navigateDown();
            event.accepted = true;
            break;
        case Qt.Key_Return:
        case Qt.Key_Enter:
        case Qt.Key_Select:
        case Qt.Key_Space:
            if (!event.isAutoRepeat && hero.carouselItem) {
                hero.launchRequested(hero.carouselItem);
            }
            event.accepted = true;
            break;
        case Qt.Key_Menu:
        case Qt.Key_Context1:
            if (!event.isAutoRepeat && hero.carouselItem) {
                hero.menuRequested(hero.carouselItem);
            }
            event.accepted = true;
            break;
        default:
            event.accepted = false;
        }
    }

    // ---- Artwork source --------------------------------------------------
    readonly property url customDir: StandardPaths.writableLocation(StandardPaths.GenericDataLocation) + "/fedoratv/backdrops/"
    FolderListModel {
        id: customFiles
        folder: hero.customDir
        nameFilters: ["*.jpg", "*.jpeg", "*.png", "*.webp"]
        showDirs: false
        caseSensitive: false
    }
    readonly property var customNames: {
        const names = {};
        for (let i = 0; i < customFiles.count; ++i) {
            const f = String(customFiles.get(i, "fileName"));
            names[f.toLowerCase()] = f;
        }
        return names;
    }
    onCustomNamesChanged: {
        if (!previewCandidate) {
            requestArtwork(carouselItem, false, 700);
        }
    }

    function artFor(item, preview) {
        if (!item) {
            return "";
        }
        if (item.backdrop) {
            return item.backdrop;
        }
        for (const k of [item.key, item.id]) {
            for (const ext of ["jpg", "jpeg", "png", "webp"]) {
                const f = hero.customNames[String(k || "").toLowerCase() + "." + ext];
                if (f) {
                    return hero.customDir + f;
                }
            }
        }
        return preview ? (item.card || "") : "";
    }
    property string artSource: ""

    // Colour of the artwork (or app icon): tints the no-artwork wash and the page glow
    // Steam uses the theme accent and never starts an ImageColors worker.
    property bool dynamicColors: true
    Loader {
        id: colors
        objectName: "colorExtractor"
        active: hero.dynamicColors
        sourceComponent: Kirigami.ImageColors {
            source: hero.artSource ? hero.artSource : (hero.current ? hero.current.icon : "")
        }
    }
    readonly property color accent: colors.item?.dominant.a > 0 ? colors.item.dominant : "#3c4a5f"

    // ---- Background: accent wash, visible when there is no artwork ---------
    Rectangle {
        anchors.fill: parent
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: hero.pageColor }
            GradientStop { position: 1.0; color: Qt.rgba(hero.accent.r * 0.7, hero.accent.g * 0.7, hero.accent.b * 0.7, 1) }
        }
    }
    Kirigami.Icon {
        visible: !hero.compactFallback && !hero.artSource && !!hero.current
        anchors {
            right: parent.right
            rightMargin: hero.sideMargin + 40 * hero.u
            verticalCenter: parent.verticalCenter
            verticalCenterOffset: -hero.overlap * 0.25
        }
        width: hero.height * 0.42
        height: width
        source: hero.current ? hero.current.icon : ""
        opacity: 0.9
    }

    // ---- Backdrop with cross-fade ------------------------------------------
    // Keep the displayed image on its original layer while the other loads.
    property int displayed: -1
    property int outgoing: -1
    property int loading: -1

    property var artworkRequest: null

    function commitArtwork(request, source) {
        if (request !== artworkRequest) {
            return;
        }
        artSource = source;
        current = request.item;
        previewItem = request.preview ? request.item : null;
    }

    function requestArtwork(item, preview, duration, fallback) {
        if (!layers || (preview && !item)) {
            return;
        }
        const source = fallback ? item.card : artFor(item, preview);
        const request = { item, preview, duration, source, fallback: !!fallback };
        artworkRequest = request;
        loading = -1;
        if (!source) {
            displayed = -1;
            commitArtwork(request, "");
            return;
        }
        const shown = displayed >= 0 ? layers.itemAt(displayed) as BackdropLayer : null;
        if (shown && String(shown.source) === source) {
            commitArtwork(request, source);
            return;
        }
        const next = displayed === 0 ? 1 : 0;
        const layer = layers.itemAt(next) as BackdropLayer;
        if (layer) {
            if (shown) {
                shown.finishFade();
            }
            outgoing = -1;
            loading = next;
            layer.source = source;
            if (loading === next && artworkRequest === request) {
                acceptArtwork(next, layer);
            }
        }
    }

    function acceptArtwork(layerIndex, layer) {
        const request = artworkRequest;
        if (!request || layerIndex !== loading || String(layer.source) !== request.source
                || (request.preview && request.item !== previewCandidate)) {
            return;
        }
        if (layer.status === Image.Ready) {
            loading = -1;
            const old = displayed >= 0 ? layers.itemAt(displayed) : null;
            if (old) {
                old.z = 0;
            }
            backdropFadeDuration = request.duration;
            layer.z = 1;
            outgoing = displayed;
            displayed = layerIndex;
            layer.reveal();
            commitArtwork(request, request.source);
        } else if (layer.status === Image.Error) {
            loading = -1;
            if ((request.preview || showPreviewTextImmediately) && request.item?.card && request.item.card !== request.source) {
                requestArtwork(request.item, request.preview, request.duration, true);
            } else {
                displayed = -1;
                commitArtwork(request, "");
            }
        }
    }

    component BackdropLayer: Image {
        id: layer
        required property int index
        anchors.fill: parent
        fillMode: Image.PreserveAspectCrop
        asynchronous: true
        sourceSize.width: hero.backdropTextureWidth
        transformOrigin: Item.Right
        visible: hero.displayed >= 0 && (hero.displayed === index || hero.outgoing === index)
            && status === Image.Ready
        opacity: 0

        function finishFade() {
            fadeIn.stop();
            opacity = 1;
        }

        function reveal() {
            fadeIn.stop();
            opacity = 0;
            fadeIn.restart();
            pushIn.restart();
        }

        onStatusChanged: hero.acceptArtwork(index, layer)
        NumberAnimation on opacity {
            id: fadeIn
            running: false
            to: 1
            duration: hero.backdropFadeDuration
            easing.type: Easing.InOutQuad
            onFinished: if (hero.displayed === layer.index) hero.outgoing = -1
        }
        NumberAnimation on scale {
            id: pushIn
            running: false
            from: 1.0
            to: 1.05
            duration: 12000
            easing.type: Easing.OutQuad
        }
    }

    Item {
        objectName: "heroBackdropViewport"
        anchors.fill: parent
        // PreserveAspectCrop and the push-in can paint beyond the image item.
        // Clip artwork only so the hero text, navigation and row overlap stay unchanged.
        clip: true
        Repeater {
            id: layers
            model: 2
            delegate: BackdropLayer {}
        }
    }
    Component.onCompleted: requestArtwork(carouselItem, false, 700)

    // ---- Scrims ------------------------------------------------------------
    // Top: keeps the nav bar legible over bright artwork
    Rectangle {
        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
        }
        height: parent.height * 0.32
        gradient: Gradient {
            GradientStop { position: 0.0; color: Qt.rgba(0.043, 0.051, 0.071, 0.62) }
            GradientStop { position: 1.0; color: Qt.rgba(0.043, 0.051, 0.071, 0.0) }
        }
    }
    // Left vignette behind the title text
    Rectangle {
        anchors {
            left: parent.left
            top: parent.top
            bottom: parent.bottom
        }
        width: parent.width * 0.62
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0;  color: Qt.rgba(0.043, 0.051, 0.071, 0.82) }
            GradientStop { position: 0.45; color: Qt.rgba(0.043, 0.051, 0.071, 0.50) }
            GradientStop { position: 1.0;  color: Qt.rgba(0.043, 0.051, 0.071, 0.0) }
        }
    }
    // Bottom-to-top fade into the solid page colour
    Rectangle {
        anchors {
            left: parent.left
            right: parent.right
            bottom: parent.bottom
        }
        height: parent.height * 0.58
        gradient: Gradient {
            GradientStop { position: 0.0;  color: Qt.rgba(0.043, 0.051, 0.071, 0.0) }
            GradientStop { position: 0.45; color: Qt.rgba(0.043, 0.051, 0.071, 0.55) }
            GradientStop { position: 0.78; color: hero.pageColor }
            GradientStop { position: 1.0;  color: hero.pageColor }
        }
    }

    // ---- Text block (left) -------------------------------------------------
    ColumnLayout {
        id: textBlock
        anchors {
            left: parent.left
            leftMargin: hero.sideMargin
            bottom: parent.bottom
            bottomMargin: hero.overlap + 20 * hero.u
        }
        width: parent.width * 0.52
        spacing: 8 * hero.u

        // Provider / category tag, e.g. "TMDB · MOVIE · SCIENCE FICTION"
        QQC2.Label {
            Layout.fillWidth: true
            text: hero.current ? [hero.current.tag || hero.current.year,
                hero.previewItem ? hero.previewDetails(hero.previewItem) : ""].filter(Boolean).join("  ·  ") : ""
            visible: text.length > 0
            color: Qt.rgba(1, 1, 1, 0.78)
            font.pixelSize: 17 * hero.u
            font.weight: Font.DemiBold
            font.letterSpacing: 1.6 * hero.u
            font.capitalization: Font.AllUppercase
            elide: Text.ElideRight
        }
        // Official title logo when the feed has one (like Google TV) ...
        Image {
            id: titleLogo
            objectName: "heroTitleLogo"
            Layout.preferredWidth: Math.min(textBlock.width * 0.8, implicitWidth * (Layout.preferredHeight / Math.max(1, implicitHeight)))
            Layout.preferredHeight: 128 * hero.u
            Layout.topMargin: 6 * hero.u
            Layout.bottomMargin: 6 * hero.u
            visible: status === Image.Ready
            source: hero.current && hero.current.logo ? hero.current.logo : ""
            fillMode: Image.PreserveAspectFit
            horizontalAlignment: Image.AlignLeft
            asynchronous: true
            sourceSize.height: hero.showPreviewTextImmediately ? Math.ceil(128 * hero.u * Screen.devicePixelRatio) : 256
        }
        // ... otherwise the title: large, regular weight. 76px at 1080p = 38sp (TV: 1sp = 2px)
        RowLayout {
            Layout.fillWidth: true
            visible: !titleLogo.visible
            spacing: 16 * hero.u

            Kirigami.Icon {
                visible: hero.compactPreview && !!hero.current?.icon
                source: visible ? hero.current.icon : ""
                Layout.preferredWidth: 48 * hero.u
                Layout.preferredHeight: 48 * hero.u
            }
            QQC2.Label {
                Layout.fillWidth: true
                text: hero.current ? hero.current.title : ""
                color: "white"
                font.pixelSize: (hero.compactPreview ? 44 : 76) * hero.u
                font.weight: Font.Normal
                font.letterSpacing: -0.6 * hero.u
                elide: Text.ElideRight
                maximumLineCount: 1
            }
        }
        // Single-line "Trending | ..." synopsis
        QQC2.Label {
            Layout.fillWidth: true
            text: hero.current ? (hero.current.synopsis || "") : ""
            visible: text.length > 0
            color: Qt.rgba(1, 1, 1, 0.80)
            font.pixelSize: 21 * hero.u
            elide: Text.ElideRight
            maximumLineCount: hero.compactFallback ? 2 : 1
            wrapMode: hero.compactFallback ? Text.WordWrap : Text.NoWrap
        }

        // "Watch" button carries the hero's focus ring (OK = open, Menu = more)
        Row {
            visible: !hero.compactFallback || (!!hero.current && !hero.current.hideAction)
            Layout.topMargin: 12 * hero.u
            spacing: 18 * hero.u

            Kirigami.ShadowedRectangle {
                id: heroAction
                width: watchRow.implicitWidth + 48 * hero.u
                height: 52 * hero.u
                radius: height / 2
                color: hero.activeFocus ? "#FFFFFF" : Qt.rgba(1, 1, 1, 0.16)
                shadow.size: hero.activeFocus ? 18 * hero.u : 0
                shadow.yOffset: hero.activeFocus ? 6 * hero.u : 0
                shadow.color: Qt.rgba(0, 0, 0, 0.45)
                scale: hero.activeFocus ? 1.07 : 1.0
                transformOrigin: Item.Left
                Behavior on scale { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                Behavior on color { ColorAnimation { duration: 150 } }

                Rectangle {
                    anchors.fill: parent
                    anchors.margins: -4 * hero.u
                    radius: height / 2
                    color: "transparent"
                    border.width: 2.5 * hero.u
                    border.color: "#FFFFFF"
                    visible: hero.activeFocus
                }
                Row {
                    id: watchRow
                    anchors.centerIn: parent
                    spacing: 8 * hero.u
                    Kirigami.Icon {
                        anchors.verticalCenter: parent.verticalCenter
                        width: 26 * hero.u
                        height: width
                        source: hero.current && hero.current.kind === "app" ? "go-next" : "media-playback-start"
                        isMask: true
                        color: hero.activeFocus ? "#111111" : "white"
                    }
                    QQC2.Label {
                        anchors.verticalCenter: parent.verticalCenter
                        text: hero.current?.actionLabel || (hero.current && hero.current.kind === "app" ? i18n("Open") : i18n("Watch"))
                        font.pixelSize: 22 * hero.u
                        font.weight: Font.DemiBold
                        color: hero.activeFocus ? "#111111" : "white"
                    }
                }
            }
            QQC2.Label {
                anchors.verticalCenter: parent.verticalCenter
                visible: hero.activeFocus && !!hero.current && hero.current.kind !== "app"
                text: i18n("Menu for more options")
                color: Qt.rgba(1, 1, 1, 0.6)
                font.pixelSize: 17 * hero.u
            }
        }
    }

    // ---- Pagination dots (bottom-right of the hero area) -------------------
    Row {
        anchors {
            right: parent.right
            rightMargin: hero.sideMargin
            verticalCenter: textBlock.bottom
            verticalCenterOffset: -26 * hero.u
        }
        spacing: 9 * hero.u
        visible: hero.items.length > 1
        Repeater {
            model: hero.items.length
            delegate: Rectangle {
                required property int index
                anchors.verticalCenter: parent.verticalCenter
                width: (index === hero.index ? 26 : 9) * hero.u
                height: 9 * hero.u
                radius: height / 2
                color: index === hero.index ? "white" : Qt.rgba(1, 1, 1, 0.38)
                Behavior on width { NumberAnimation { duration: 150 } }
            }
        }
    }

    function acceptsHeroTap(point) {
        if (!showPreviewTextImmediately) {
            return true;
        }
        const position = heroAction.mapFromItem(hero, point.position);
        return heroAction.visible && heroAction.contains(position);
    }

    TapHandler {
        onTapped: point => {
            if (!hero.acceptsHeroTap(point)) {
                return;
            }
            hero.forceActiveFocus();
            if (hero.carouselItem) {
                hero.launchRequested(hero.carouselItem);
            }
        }
        onLongPressed: {
            if (hero.showPreviewTextImmediately) {
                return;
            }
            hero.forceActiveFocus();
            if (hero.carouselItem) {
                hero.menuRequested(hero.carouselItem);
            }
        }
    }
}

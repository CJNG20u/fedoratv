// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT
// Google TV-style horizontal carousel row. The focused card stays pinned to
// the left margin while the row scrolls, like Google TV.

import QtQuick
import QtQuick.Layouts
import QtQuick.Window
import QtQuick.Controls as QQC2
import org.kde.bigscreen as Bigscreen

FocusScope {
    id: row

    signal navigateUp()
    signal navigateDown()
    signal gotFocus()

    property bool previewEnabled: false
    property int hoverIndex: -1
    readonly property alias listView: view
    readonly property int previewIndex: hoverIndex >= 0 ? hoverIndex : (activeFocus ? currentIndex : -1)
    property string title
    property alias model: view.model
    property alias delegate: view.delegate
    property alias currentIndex: view.currentIndex
    readonly property alias count: view.count
    property real sideMargin: Math.max(16 * u, Math.round(width * 0.01))
    property real cardWidth: 280 * u
    property real cardHeight: 158 * u
    property real itemSpacing: 28 * u
    // = GtvCard height (padTop + card + 68u labels) + 6u slack, so the focused
    // card's title/subtitle never clip. Circle/poster rows override it.
    property real viewHeight: cardHeight * 1.04 + 82 * u

    readonly property real u: Math.max(0.6, Screen.height / 1080)

    Layout.fillWidth: true
    implicitHeight: heading.implicitHeight + 8 * u + view.height
    visible: count > 0

    onActiveFocusChanged: if (activeFocus) row.gotFocus()
    // Re-pin the current card when a responsive metric changes (for example
    // when the display switches between 1080p and 4K).
    onCardWidthChanged: view.scrollToCurrent()
    onItemSpacingChanged: view.scrollToCurrent()

    QQC2.Label {
        id: heading
        x: row.sideMargin
        text: row.title
        color: row.activeFocus ? "white" : "#bdc1c6"
        font.pixelSize: 26 * row.u
        font.weight: Font.Medium
    }

    ListView {
        id: view
        anchors {
            left: parent.left
            right: parent.right
            top: heading.bottom
            topMargin: 8 * row.u
        }
        height: row.viewHeight
        orientation: ListView.Horizontal
        focus: true
        clip: false
        spacing: row.itemSpacing
        leftMargin: row.sideMargin
        rightMargin: row.sideMargin
        keyNavigationEnabled: false
        boundsBehavior: Flickable.StopAtBounds
        cacheBuffer: width
        displayMarginBeginning: row.sideMargin
        displayMarginEnd: row.sideMargin

        // Keep focused card pinned at the left margin
        function scrollToCurrent() {
            const step = row.cardWidth + spacing;
            const minX = -leftMargin;
            const maxX = Math.max(minX, contentWidth + rightMargin - width);
            xAnim.to = Math.max(minX, Math.min(currentIndex * step - leftMargin, maxX));
            if (xAnim.to !== contentX) {
                xAnim.restart();
            }
        }
        onCurrentIndexChanged: scrollToCurrent()
        onWidthChanged: scrollToCurrent()
        onLeftMarginChanged: scrollToCurrent()
        onSpacingChanged: scrollToCurrent()

        NumberAnimation on contentX {
            id: xAnim
            duration: 220
            easing.type: Easing.OutCubic
        }

        Keys.onLeftPressed: (event) => {
            if (currentIndex > 0) {
                Bigscreen.NavigationSoundEffects.playMovingSound();
                row.hoverIndex = -1;
                currentIndex--;
                event.accepted = true;
            } else {
                event.accepted = false;
            }
        }
        Keys.onRightPressed: (event) => {
            if (currentIndex < count - 1) {
                Bigscreen.NavigationSoundEffects.playMovingSound();
                row.hoverIndex = -1;
                currentIndex++;
                event.accepted = true;
            } else {
                event.accepted = false;
            }
        }
        Keys.onUpPressed: (event) => {
            Bigscreen.NavigationSoundEffects.playMovingSound();
            row.hoverIndex = -1;
            row.navigateUp();
            event.accepted = true;
        }
        Keys.onDownPressed: (event) => {
            Bigscreen.NavigationSoundEffects.playMovingSound();
            row.hoverIndex = -1;
            row.navigateDown();
            event.accepted = true;
        }
    }
}

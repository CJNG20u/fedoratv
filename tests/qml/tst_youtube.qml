// SPDX-FileCopyrightText: 2026 fedoratv contributors
// SPDX-License-Identifier: MIT

import QtQuick
import QtQuick.Window
import QtTest
import "../../plasma/plasmoids/org.kde.bigscreen.homescreen/contents/ui/gtv" as Gtv

Item {
    id: home
    width: 950
    height: 650
    property var actions: []
    property bool draft: false
    property bool saved: false
    property bool personalized: false

    function i18n(message) { return message; }

    Gtv.GtvTab {
        id: settings
        text: "YouTube recommendations"
        onActivated: {
            dialog.returnTo = settings;
            dialog.open();
        }
    }

    Gtv.GtvYouTubeDialog {
        id: dialog
        parent: home
        operation: (action, callback) => {
            home.actions = home.actions.concat([action]);
            let code = "no_cookies";
            switch (action) {
            case "import":
                home.draft = true;
                code = "staged";
                break;
            case "test":
                code = "authenticated";
                break;
            case "save":
                home.draft = false;
                home.saved = true;
                home.personalized = true;
                code = "saved";
                break;
            case "toggle":
                home.personalized = !home.personalized;
                code = home.personalized ? "enabled" : "disabled";
                break;
            case "clear":
                home.saved = false;
                home.personalized = false;
                code = "cleared";
                break;
            }
            if (callback) {
                callback({ code, draft: home.draft, saved: home.saved, enabled: home.personalized });
            }
        }
    }

    TestCase {
        name: "YouTubeSettings"
        when: windowShown

        function action(text) {
            tryVerify(() => home.Window.window.activeFocusItem?.text === text);
            return home.Window.window.activeFocusItem;
        }

        function test_mouseImportAndRemoteSettingsActions() {
            mouseClick(settings);
            tryCompare(dialog, "opened", true);
            compare(dialog.parent, home);
            action("Paste Cookies");
            keyClick(Qt.Key_Down);
            const importButton = action("Import cookies.txt");
            mouseClick(importButton);
            verify(dialog.draft);
            keyClick(Qt.Key_Down);
            action("Test");
            keyClick(Qt.Key_Select);
            verify(dialog.status.includes("confirmed sign-in"));
            keyClick(Qt.Key_Down);
            action("Save");
            keyClick(Qt.Key_Enter);
            verify(dialog.saved);
            verify(dialog.personalized);
            // Save becomes disabled after the draft is committed.
            action("Paste Cookies");
            keyClick(Qt.Key_Up);
            action("Close");
            keyClick(Qt.Key_Up);
            action("Clear");
            keyClick(Qt.Key_Up);
            action("Disable personalized recommendations");
            keyClick(Qt.Key_Return);
            verify(!dialog.personalized);
            keyClick(Qt.Key_Down);
            action("Clear");
            keyClick(Qt.Key_Select);
            verify(!dialog.saved);
            keyClick(Qt.Key_Back);
            tryCompare(dialog, "visible", false);
            verify(settings.activeFocus);
            compare(home.actions, ["status", "import", "test", "save", "toggle", "clear", "discard"]);
        }
    }
}

#!/usr/bin/bash
# SPDX-FileCopyrightText: 2026 fedoratv contributors
# SPDX-License-Identifier: MIT
# Validate the fedoratv homescreen QML.
# Usage: validate.sh [--syntax-only] [package-dir]
#   default        strict (development): any non-benign qmllint warning fails
#   --syntax-only  install.sh: only syntax errors / hard errors / skipped files fail;
#                  other warnings (they vary between Plasma versions) are reported
# Fails on any qmllint error, or on any warning other than the known-benign ones:
#  - [unqualified]       i18n() etc. are injected into plasmoid QML at runtime
#  - [import]            org.kde.private.biglauncher is registered by the applet's C++ plugin
#  - [missing-property]  only on Plasma::Applet (Plasmoid.applicationListModel etc., same reason)
#                        or QObject (Instantiator.objectAt(...).info)
#  - [unused-imports]
# Also fails if qmllint silently skips a file. Qt 6.11.2 skips JavaScript analysis
# for let/const declarations inside nested callbacks, so affected callbacks use var.
# A copy of each file with a planted undefined name must be flagged.
set -u
STRICT=1
if [ "${1:-}" = "--syntax-only" ]; then STRICT=0; shift; fi
PKG="${1:-${XDG_DATA_HOME:-$HOME/.local/share}/plasma/plasmoids/org.kde.bigscreen.homescreen}/contents/ui"
LINT=$(command -v qmllint6 || command -v qmllint || ls /usr/lib64/qt6/bin/qmllint /usr/lib/qt6/bin/qmllint 2>/dev/null | head -1)
[ -z "$LINT" ] && { echo "qmllint missing: sudo dnf install qt6-qtdeclarative-devel"; exit 2; }
QMLDIR=$( (qtpaths6 --query QT_INSTALL_QML || qmake6 -query QT_INSTALL_QML) 2>/dev/null | head -1)
[ -d "$QMLDIR" ] || QMLDIR=/usr/lib64/qt6/qml
rc=0
for f in "$PKG/HomeScreen.qml" "$PKG"/gtv/*.qml; do
  out=$("$LINT" -I "$QMLDIR" "$f" 2>&1)
  bad=$(echo "$out" | grep -E '^(Error|Warning)' \
        | grep -vE '\[(unqualified|import|unused-imports)\]$' \
        | grep -vE 'not found on type "(Plasma::Applet|QObject)" \[missing-property\]$')
  # Self-test: plant an undefined identifier in a sibling copy and expect it to be reported
  probe="$(dirname "$f")/.lintprobe_$(basename "$f")"
  awk 'done!=1 && /^[A-Za-z][A-Za-z0-9_.]* *\{ *$/ {print; print "    readonly property int fedoratvLintProbe: fedoratvUndefinedZz"; done=1; next} {print}' "$f" > "$probe"
  seen=$("$LINT" -I "$QMLDIR" "$probe" 2>&1 | grep -c fedoratvUndefinedZz)
  rm -f "$probe"
  fatal=$(echo "$out" | grep -E '^Error|\[syntax\]$')
  if [ -n "$fatal" ]; then
    echo "FAIL  $f"; echo "$fatal" | head -10; rc=1
  elif [ -n "$bad" ] && [ "$STRICT" = 1 ]; then
    echo "FAIL  $f"; echo "$bad" | head -10; rc=1
  elif [ "$seen" = 0 ]; then
    echo "FAIL  $f  (qmllint skipped this file - results can't be trusted)"; rc=1
  elif [ -n "$bad" ]; then
    echo "OK    $f  (no syntax errors; $(echo "$bad" | wc -l) style warnings)"
  else
    echo "OK    $f  ($(echo "$out" | grep -c '^Warning') benign warnings)"
  fi
done
exit $rc

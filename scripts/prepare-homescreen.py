# SPDX-License-Identifier: MIT
"""Disable the native palette workers in the copied Bigscreen package."""
from pathlib import Path
import re
import sys


def prepare(package):
    package = package.resolve()
    palettes = {
        "colorGenerator": 'readonly property color dominant: "#3c4a5f"',
        "imagePalette": ('readonly property color dominant: Kirigami.Theme.highlightColor\n'
                         'readonly property bool useColors: false'),
    }
    pattern = re.compile(
        r"^(?P<indent>[ \t]*)(?:\w+\.)?ImageColors\s*\{\s*"
        r"id:\s*(?P<id>colorGenerator|imagePalette)\b[^{}]*^\s*\}", re.MULTILINE
    )

    def static_palette(match):
        indent = match["indent"]
        name = match["id"]
        lines = [f"id: {name}", *palettes[name].splitlines()]
        return "\n".join([indent + "QtObject {", *(indent + "    " + line for line in lines), indent + "}"])

    remaining = []
    for path in package.rglob("*.qml"):
        source = path.read_text()
        if not re.search(r"\bImageColors\b", source):
            continue
        fixed = pattern.sub(static_palette, source) if path.parent.resolve().is_relative_to(package) else source
        if fixed != source and not path.is_symlink():
            fixed = re.sub(r"^[ \t]*onStatusChanged:\s*\{\s*if\s*\(status === Kirigami.Icon.Ready\)"
                           r"\s*\{\s*imagePalette.source\s*=\s*iconItem.source;\s*\}\s*\}\n",
                           "", fixed, flags=re.MULTILINE)
            path.write_text(fixed)
        else:
            fixed = source
        if re.search(r"\bImageColors\b", fixed):
            remaining.append(str(path.relative_to(package)))
    if remaining:
        raise ValueError("Unrecognized native color extractors in staged QML: " + ", ".join(remaining))


if __name__ == "__main__":
    try:
        prepare(Path(sys.argv[1]))
    except (OSError, ValueError) as error:
        sys.exit(str(error))

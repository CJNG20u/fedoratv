#!/usr/bin/bash
# SPDX-FileCopyrightText: 2026 fedoratv contributors
# SPDX-License-Identifier: MIT
# Identify the USB remote and print what each button sends.
# Needs: sudo dnf install evtest
echo "== Input devices (plug the remote in first) =="
grep -E '^(I:|N:)' /proc/bus/input/devices | paste - - | grep -viE 'Power Button|Sleep Button|Video Bus|PC Speaker|HDA Intel|Intel HID|Dell WMI|Dell Privacy'
echo
echo "The 'Vendor=' and 'Product=' values above go into config/udev/90-fedoratv-remote.hwdb."
echo "Now run:   sudo evtest      pick the remote's event number, press every button."
echo "For each button note:  MSC_SCAN value (e.g. c0223)  and  the KEY_* name."
echo "Buttons that already send KEY_UP/DOWN/LEFT/RIGHT, KEY_ENTER, KEY_BACK/KEY_ESC, KEY_HOMEPAGE,"
echo "KEY_VOLUMEUP/DOWN, KEY_MUTE, KEY_PLAYPAUSE need NO remapping."

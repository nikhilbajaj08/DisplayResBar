# DisplayResBar

A lightweight native macOS menu bar utility to switch display resolutions on external and built-in monitors.

## Features

- **Menu bar only (`LSUIElement`)**: No Dock icon or main window.
- **All monitors supported**: External monitors are listed first, followed by the built-in display.
- **Clean HiDPI grouping**: HiDPI (Retina) scaled resolutions are shown directly in each monitor's submenu, with standard (non-HiDPI) modes tucked into a separate submenu when HiDPI modes are available.
- **Live refresh**: Display list and active resolutions refresh automatically every time you click the menu bar icon.
- **Persistent changes**: Resolution changes are saved via CoreGraphics `.permanently`.

## Build

```bash
./build.sh
```

This outputs the compiled bundle at `build/DisplayResBar.app`.

## Run & Install

```bash
open build/DisplayResBar.app
```

To install permanently, drag `build/DisplayResBar.app` into `/Applications` (and optionally add it to **System Settings → General → Login Items**).

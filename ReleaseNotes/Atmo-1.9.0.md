# Atmo 1.9.0

Atmo 1.9 refreshes the Remote controls with native macOS SwiftUI buttons and SF Symbols, adds a bottom Status bar, organizes Settings into tabbed panels, and ensures controls stay disabled until a paired Apple TV is connected.

## New

- **Native Remote Controls** — redesigned Remote buttons using native SwiftUI button styles and SF Symbols, with Keyboard Input moved to its own icon-only button
- **Bottom Status Bar** — status messages (such as power state and connection status) now appear in a compact Status bar at the bottom of the window, with a **View › Hide/Show Status Bar** (`⌘/`) menu option
- **Tabbed Settings Window** — organized Settings into **General**, **Devices**, and **Network** panels
- **Collapse Sidebar on Open** — new General setting (enabled by default) that automatically collapses the sidebar on launch when at least one device is paired

## Improvements & Fixes

- **View › Hide/Show Sidebar** now stays in sync with the current sidebar state, including when toggled from the toolbar
- **Connection Gating** — Remote buttons and their keyboard shortcuts remain disabled until a paired Apple TV is actively connected

## Notes

- Requires macOS 14 (Sonoma) or later

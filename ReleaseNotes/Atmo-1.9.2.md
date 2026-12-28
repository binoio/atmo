# Atmo 1.9.2

Atmo 1.9.2 adds Select Hold for Apple TV context menus, fixes window resizing when toggling the sidebar, gates the Keyboard button on tvOS focus state, and refines button hover animations and Status bar colors.

## New

- **Context Menu (Hold Select)** — press and hold the center Select button (or use **Remote › Context Menu (Hold Select)** / `⌃⌥⌘↩`) to open context menus on your Apple TV

## Fixes & Improvements

- **Sidebar Window Resizing** — showing or hiding the sidebar now smoothly expands and shrinks the window with proper minimum widths so neither the sidebar nor the Remote controls clip
- **Focus-Aware Keyboard Button** — disables the Keyboard button and `⌃⌘K` shortcut when tvOS Companion reports no text field is active
- **Status Bar Indicator Colors** — uses yellow (instead of green) when power state is unknown, green only when on, and gray when off/asleep
- **Smoother Button Hover** — eased mouseover animations on Remote control buttons

## Notes

- Requires macOS 14 (Sonoma) or later

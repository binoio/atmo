# Atmo 1.10.0

Atmo 1.10 adds Compact Mode and Always on Top for keeping a compact floating remote handy, and refines the sidebar show/hide animation.

## New

- **Compact Mode** — toggle **View › Compact Mode** (`⌥⌘M`) to shrink Atmo in-place into a compact remote window you can drag by its background, with quick toolbar buttons to pin Always on Top or expand back to your previous window size
- **Always on Top** — toggle **View › Always on Top** (`⌃⌘T`) to float Atmo above other windows; your preference is remembered across launches

## Fixes & Improvements

- **Smooth Sidebar Show/Hide** — replaced the split-view sidebar with a fixed-width sliding `ScrollView` sidebar so text no longer jitters when showing or disappears when hiding, while keeping the window frame stable and allowing compact narrowing down to `340pt` when hidden

## Notes

- Requires macOS 14 (Sonoma) or later

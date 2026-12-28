# Atmo 1.9.1

Atmo 1.9.1 fixes Apple TV sleep/power-state detection, resolves sidebar toggle clipping, and refines the Remote layout with larger, varied button shapes.

## Fixes & Improvements

- **Accurate Power State Detection** — restored live Companion `SystemStatus` queries and removed the `deep_sleep=False` fallback that reported asleep Apple TVs as On (causing the Remote to show Turn Off when the device was asleep)
- **Sidebar Layout Stability** — fixed window clipping and horizontal misalignment when showing or hiding the sidebar
- **Refined Remote Layout** — removed the `"Remote"` header and enlarged the Remote buttons with varied native shapes (rounded-square D-pad, circular Select/navigation/media controls, capsule volume and power controls, and a rounded-square icon-only Keyboard button)

## Notes

- Requires macOS 14 (Sonoma) or later

Aplayer - Red Glass performance notes

- No BackdropFilter / ImageFilter.blur anywhere in the app.
  Glass = translucent red gradient + 1px bright rim + single soft shadow.
- Song and artist lists: fixed itemExtent (94 / 86) + cacheExtent ~5 rows,
  so scrolling does not measure or build off-screen rows.
- Artwork decoded with cacheWidth = 2x display size.
- Background glow is a static radial gradient (no blur, no animation).
- The only continuous animation is the 4-bar equaliser on the playing row,
  and it stops when playback is paused.

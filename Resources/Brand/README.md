<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="Narr8-Logo-White.svg">
    <img src="Narr8-Logo-Black.svg" width="240" alt="Narr8">
  </picture>
</p>

# Brand assets

Choose the waveform for square spaces and the full logo when the name should appear alongside it.

| SVG | Light background | Dark background |
| --- | --- | --- |
| Waveform | [Black](Narr8-N-Black.svg) | [White](Narr8-N-White.svg) |
| Full logo | [Black](Narr8-Logo-Black.svg) | [White](Narr8-Logo-White.svg) |

The [project README](../../README.md) switches between the two waveform SVGs to match the reader’s theme.

The Mac app uses [four PDF versions](../../Sources/Narr8/Logos) embedded by [Swift Package Manager](../../Package.swift). The [icon renderer](../../scripts/render-icon.swift) uses the white waveform PDF for the Dock icon. Keep the PDF names and paths intact when updating the artwork.

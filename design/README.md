# Design sources

Source artwork that is not bundled into the app. (`src/` is a synchronized Xcode
group, so anything placed there ships in the app; keep originals here instead.)

## App icon

`AppIcon-source.webp` is the 1024 × 1024 master for the app icon. The images in
`src/Assets.xcassets/AppIcon.appiconset` are generated from it:

```bash
swift scripts/make_app_icon.swift design/AppIcon-source.webp src/Assets.xcassets/AppIcon.appiconset
```

The script crops the artwork just inside its drawn border, then writes the iPad
light, dark and tinted images and the ten macOS sizes, framing the Mac versions on
Apple's standard 824 px rounded tile. Replace the source and rerun it to update the
icon.

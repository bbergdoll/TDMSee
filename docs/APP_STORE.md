# App Store listing

Text and settings for App Store Connect. One app record covers both Mac and iPad.

## App record

| Field | Value |
|---|---|
| Platforms | iOS (iPad only) and macOS |
| Name | TDMSee |
| Primary language | English (U.S.) |
| Bundle ID | com.brantbergdoll.TDMSee |
| SKU | tdmsee |
| Category | Productivity |
| Version | 1.3.0 (Xcode Cloud assigns the build number) |
| Copyright | 2026 Brant Bergdoll |
| Support URL | https://github.com/bbergdoll/TDMSee/issues |
| Marketing URL | https://github.com/bbergdoll/TDMSee |
| Privacy policy URL | https://github.com/bbergdoll/TDMSee/blob/main/src/PrivacyPolicy.md |
| App privacy | Data Not Collected |

## Subtitle

```text
Viewer for TDMS measurements
```

## Promotional text

```text
Open large TDMS logs quickly, plot channels side by side, and export the range you need to CSV. No account and no tracking.
```

## Keywords

```text
data,logger,channel,graph,plot,chart,csv,export,waveform,signal,sensor,test,engineering,analysis,DAQ
```

## Description

```text
TDMSee is a fast, native viewer for TDMS measurement files on Mac and iPad. Browse, plot and export your measurements without a full engineering suite.

BIG FILES OPEN QUICKLY
TDMSee reads the start of a file, shows its channels and first samples, and indexes the rest in the background while you work. Jumping deep into a long recording reads only the part you're viewing.

EXPLORE YOUR DATA
• Browse every group and channel, and narrow the list with wildcards such as CAN*
• See selected channels side by side in a table, or plot them together
• Zoom, pan, undo a zoom, and read values with a cursor
• Use tabs to keep several views of the same file
• Inspect stored properties, with minimum, maximum, mean and standard deviation for the range shown

EXPORT
Save the selected channels to CSV, over the range you're viewing.

PRIVATE BY DESIGN
No account, no analytics and no tracking. TDMSee makes no network connections and never changes your TDMS files.

No file handy? Choose Open Sample File to try it.

GOOD TO KNOW
Timestamps can be shown in UTC or local time. Linear scaling stored with DAQmx raw data is applied; other channels show values as stored.

TDMSee is an independent app and is not affiliated with or endorsed by National Instruments.
```

## Review notes

```text
No account or special hardware is needed. To test: launch the app, click Open Sample File, select one or more channels in the sidebar, and switch between Table and Graph. Export CSV saves the selected channels.

TDMSee is a read-only viewer for .tdms files and makes no network connections.
```

## Release build

Release builds come from Xcode Cloud, which uses release versions of macOS and Xcode.
`ci_scripts/ci_post_clone.sh` supplies the signing team, since `Config/Local.xcconfig`
is not in the repository.

Workflow settings:

- Start condition: manual, on `main`
- Environment: latest release of Xcode and macOS, not a beta
- Actions: Archive for iOS and Archive for macOS, scheme `TDMSee`, both prepared for
  TestFlight and App Store distribution

## Screenshots

One to ten per platform, PNG or JPEG.

| Platform | Accepted sizes |
|---|---|
| Mac | 1280 × 800, 1440 × 900, 2560 × 1600 or 2880 × 1800 |
| iPad 13-inch | 2064 × 2752 or 2752 × 2064 |

Ready to upload, in this order, all showing the bundled sample file:

- `docs/app-store/mac/`: 1440 × 900
- `docs/app-store/ipad/`: 2752 × 2064

App Store Connect rejects images with an alpha channel, so flatten any replacements. The
README images are 1280 × 900 and can't be uploaded as they are.

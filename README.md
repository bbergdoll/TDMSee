<p align="center"><img src="src/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" width="112" alt="TDMSee icon"></p>

<h1 align="center">TDMSee</h1>

<p align="center"><b>A fast, native viewer for National Instruments TDMS files on Mac and iPad.</b><br>
Browse, plot and export your measurements without LabVIEW or DIAdem.</p>

<p align="center">
  <img src="https://img.shields.io/badge/version-1.3.0-0d9488" alt="Version 1.3.0">
  <img src="https://img.shields.io/badge/macOS-26-0d9488" alt="macOS 26">
  <img src="https://img.shields.io/badge/iPadOS-26-0d9488" alt="iPadOS 26">
  <img src="https://img.shields.io/badge/SwiftUI-0d9488" alt="SwiftUI">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-0d9488" alt="MIT license"></a>
</p>

<p align="center"><img src=".github/assets/graph.png" alt="TDMSee on the Mac plotting the air temperature of two weather stations, with each channel's statistics and properties in the inspector"></p>

<div align="center">

**[Releases](https://github.com/bbergdoll/TDMSee/releases/latest)** · [Build from source](docs/DEVELOPMENT.md#building) · [How the reader works](docs/DEVELOPMENT.md#the-tdms-reader)

</div>

<table align="center">
  <tr>
    <td align="center" width="25%"><h3>0.02 s</h3>to open a 25 GB log<br>and list its channels</td>
    <td align="center" width="25%"><h3>Any sample</h3>reads as fast as the first<br><sub>even 700 million in</sub></td>
    <td align="center" width="25%"><h3>2</h3>devices, one app<br><sub>Mac and iPad</sub></td>
    <td align="center" width="25%"><h3>0</h3>dependencies<br><sub>a pure-Swift TDMS reader</sub></td>
  </tr>
</table>

<p align="center"><sub>Measured on an M4 Mac mini; LabVIEW takes about 13 s to open the same file. <a href="docs/DEVELOPMENT.md#performance">How it's done</a>.</sub></p>

## Why TDMSee

- **Big files open at once.** TDMSee reads the start of the file, shows the channel list
  and the first samples, and indexes the rest in the background while you work.
- **Anywhere in a channel costs the same.** Jumping to sample 700,000,000 is as quick
  as looking at sample 0, because only the part you're viewing is read.
- **Native on Mac and iPad.** Built in SwiftUI with Swift Charts, with menus and
  keyboard shortcuts on the Mac and touch, pinch and the Files app on iPad.
- **It's yours.** No account, no license server and no tracking. TDMSee reads files
  you choose, and nothing leaves your device. See the [privacy policy](src/PrivacyPolicy.md).

## Features

<table>
  <tr>
    <td width="33%" valign="top"><img src=".github/assets/zoom.png" alt="Two temperature channels zoomed in to about a week of data"><br><b>Zoom into any detail</b><br>Drag a rectangle, click, scroll or pinch to zoom, and undo a step at a time.</td>
    <td width="33%" valign="top"><img src=".github/assets/table.png" alt="Two temperature channels side by side in the table view"><br><b>Table view</b><br>The stored values of every selected channel, side by side.</td>
    <td width="33%" valign="top"><img src=".github/assets/filter.png" alt="The channel list filtered to wind speed channels with the wildcard *Wind*"><br><b>Wildcard filter</b><br>Narrow hundreds of channels down to the ones you need.</td>
  </tr>
</table>

- **Channel browser**: every group and channel, with a wildcard filter (`CAN*`, `LIN_?1`).
- **Table and graph**: zoom and pan tools, undo zoom, a value cursor, and line or point styles.
- **Analysis tabs**: each with its own channels and its own table or graph, to compare views side by side.
- **Inspector**: the properties stored in the file, and min, max, mean and standard deviation.
- **CSV export** of the selected channels over the range you're viewing.
- **Wide format support**: interleaved and big-endian data, strings, timestamps and booleans,
  files cut short by a crashed writer, and DAQmx raw data with linear scaling.
- **A sample file** built in, so you can try it before you have a log of your own.

## Using TDMSee

1. **Open a file.** Click **Open**, or choose **File › Open…**. On iPad you can also
   open a `.tdms` file straight from the Files app, and on the Mac from Finder.
   **File › Open Recent** lists the last five files. No file handy? Click
   **Open Sample File**.
2. **Pick channels.** Click channels in the sidebar to add or remove them. To narrow the
   list, type in the channel filter: `*` stands for any text and `?` for any one
   character, so `CAN*` finds names starting with CAN.
3. **Choose Table or Graph.**
4. **Export.** **Export CSV** saves the selected channels, over the range being shown.

A count such as `~1,200,000` is an estimate. It becomes exact once TDMSee has finished
reading through the file in the background, and you can keep working meanwhile.

<details>
<summary><b>Moving through a long recording</b></summary>

TDMSee shows one part of a channel at a time. The bar along the bottom controls which:

- **Drag the scrubber** to move through the recording, or click the track to jump there.
  Its width shows how much of the channel you're viewing.
- **Start** and **Points** set the exact position and length. Click **Apply** to load
  them. The menu beside Points has common sizes and the whole channel.
- **⏮** and **⏭** jump to the start and end, and the arrows step a window at a time.

</details>

<details>
<summary><b>Working with the graph</b></summary>

- **Zoom tool:** drag a rectangle to zoom into it, click to zoom in or out, or scroll.
  The magnifier button switches clicking between in and out; hold Option for the opposite.
- **Pan tool:** drag to move around, or scroll to move sideways.
- **Pinch**, or ⌘-scroll on the Mac, zooms around the pointer with either tool.
- **Zoom Axes** sets whether zooming changes both axes or only the x-axis.
- **Undo Zoom** (↶) goes back a step, and **Reset** shows everything again.
- **Cursor** shows each channel's value under the pointer. On iPad, touch or drag a finger
  across the plot to move it; pinch still zooms, and turning it off brings back drag-to-zoom.
- **Chart Style** draws lines, points or both.

Channels line up by when they were recorded, using the start time and offset stored in
the file. Zero is the start of the earliest channel shown. The legend marks a channel that
can't be lined up with the others because the file has no start time or sample rate for it.

</details>

<details>
<summary><b>Showing times in the table</b></summary>

Click **Index** at the top of the table's first column to show each row's time instead. On
the Mac, **View › Table Rows** has the same choice.

- **Elapsed Time (s)** is the same time as on the graph, with zero at the start of the
  earliest channel shown.
- **Date and Time** is when the sample was taken, in the time zone chosen in the toolbar.
  The file has to store a start time for this.

A row is the same sample number in every channel. Channels with different sample rates or
start times took that sample at different times, so the table puts channels that match side
by side, each group with its own time column. To see what channels did at the same moment,
use the graph.

A group whose channels have no start time shows elapsed time, and one with no sample rate
shows the index. CSV export always writes the index.

</details>

<details>
<summary><b>Tabs, properties and statistics</b></summary>

Click **+** to add a tab. Each tab has its own channels and its own table or graph.
Right-click a tab to rename it.

The inspector on the right shows the file's properties and each selected channel's
minimum, maximum, mean and standard deviation. Statistics cover only the range being
shown, not the whole channel. Decimal properties are rounded to nine significant digits.

</details>

<details>
<summary><b>How many digits are shown</b></summary>

Each column of the table gets the decimals its loaded values need, up to 15 significant
digits (9 for 32-bit floats). Where that takes more than six decimals, digits far below the
typical step from one row to the next are left out. Very large and very small values use
scientific notation. The graph's cursor and the statistics follow the same steps.

Right-click a number that was rounded, or touch and hold it, to copy the stored value. To
see all the digits, turn on **Always Show Full Precision** in the menu at the top of the
table's first column, or in the Mac's **View** menu. CSV exports always have every digit.

</details>

<details>
<summary><b>Keyboard shortcuts</b></summary>

These work on the Mac, and on iPad with a keyboard attached.

| Shortcut | Action |
|---|---|
| ⌘O | Open a file |
| ⇧⌘E | Export CSV |
| ⌘Return | Apply Start and Points |
| ⌘[ / ⌘] | Step back / forward |
| ⌘= / ⌘− / ⌘0 | Zoom in / out / reset |
| ⌘Z / ⇧⌘Z | Undo / redo zoom |
| ⌥⌘I | Show or hide the inspector |

</details>

## FAQ

<details>
<summary><b>Does it change my data or apply NI scaling?</b></summary>

TDMSee only reads files; it never writes to them. Linear scaling stored with DAQmx raw
data is applied. Other channels show the values as stored, without NI scaling properties.

</details>

<details>
<summary><b>What time zone are timestamps in?</b></summary>

UTC by default, shown as `yyyy-MM-dd HH:mm:ss.SSS`. To see them in your device's time zone,
choose **Local Time** from the clock menu in the toolbar. Local times end in their UTC
offset, such as `-05:00`. The choice also applies to CSV export. In the graph, timestamp
channels are plotted as seconds since 1970.

TDMS files store times in UTC and don't record the time zone they were made in, so TDMSee
can't show that one.

</details>

<details>
<summary><b>Do the statistics cover the whole channel?</b></summary>

No, only the range being shown. Set **Points** to the whole channel (from the menu
beside it) to get statistics for all of it.

</details>

<details>
<summary><b>Is there a Windows or Linux version?</b></summary>

Yes: [TDMSee-rs](https://github.com/bbergdoll/TDMSee-rs) is a Rust port of this app that
runs on Windows, macOS and Linux, and adds a command line tool.

</details>

## Building and contributing

You need Xcode 26 or later. There are no third-party dependencies and no pre-build step.
Copy the local settings file and put your own Apple Developer Team ID in it, then open
`TDMSee.xcodeproj` and run:

```sh
cp Config/Local.xcconfig.template Config/Local.xcconfig
```

The [developer guide](docs/DEVELOPMENT.md) covers signing, the project layout, the
sandbox settings, and how the TDMS reader works and why it's fast.

## Background

TDMSee was developed primarily to learn about Xcode and AI-assisted development.

## License

[MIT](LICENSE).

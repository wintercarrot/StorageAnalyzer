<div align="center">

# 📊 Storage Analyzer

**See what's eating your disk — a fast, native macOS disk usage analyzer with a treemap, inspired by WinDirStat.**

[![Platform](https://img.shields.io/badge/macOS-15%2B-000000?logo=apple&logoColor=white)](#requirements)
[![Swift](https://img.shields.io/badge/Swift-SwiftUI-F05138?logo=swift&logoColor=white)](https://developer.apple.com/xcode/swiftui/)
[![Build](https://github.com/wintercarrot/StorageAnalyzer/actions/workflows/release.yml/badge.svg)](https://github.com/wintercarrot/StorageAnalyzer/actions/workflows/release.yml)
[![Download](https://img.shields.io/github/v/release/wintercarrot/StorageAnalyzer?label=Download&color=2ea44f)](https://github.com/wintercarrot/StorageAnalyzer/releases/latest)
[![Ko-fi](https://img.shields.io/badge/Ko--fi-Buy%20me%20a%20coffee-FF5E5B?logo=ko-fi&logoColor=white)](https://ko-fi.com/wintercarrot)

</div>

---

## ✨ Features

- **🗺️ Treemap** — every file is a rectangle sized by how much space it takes, colored by file type. Big space hogs jump out immediately.
- **🌲 Directory tree** — folders sorted by size, with "% of parent" bars, sizes and file counts.
- **🎨 File type breakdown** — see which extensions (`.mov`, `.dmg`, `.photoslibrary`…) use the most space.
- **🔗 Linked views** — click a block in the treemap and the tree expands and jumps straight to that file.
- **🧹 Clean up in place** — Reveal in Finder, Open, Copy Path, or Move to Trash (with confirmation); totals update instantly without a rescan.
- **⚡ Lightweight** — native Swift, ~300 KB download, no Electron. The treemap is rendered once in the background and cached, so clicking and hovering stay instant even with millions of files.
- **🎯 Accurate** — counts real on-disk (allocated) size, skips symlinks, and stays on one volume so nothing is counted twice.

## 📥 Download

1. Grab **`StorageAnalyzer.zip`** from the [latest release](https://github.com/wintercarrot/StorageAnalyzer/releases/latest).
2. Unzip and drag **Storage Analyzer** into `/Applications`.
3. First launch: the app is not notarized, so **right-click → Open**, then confirm.
   (Or run `xattr -dr com.apple.quarantine "/Applications/StorageAnalyzer.app"`.)

> **Tip:** For complete results when scanning your whole disk, grant **Full Disk Access** in
> *System Settings › Privacy & Security › Full Disk Access*. Without it, protected folders are silently skipped.

## 🚀 Usage

| Action | How |
| --- | --- |
| Scan a folder | **⌘O**, or the *Home* / *Macintosh HD* buttons on the start screen |
| Rescan | **⌘R** |
| Expand a folder | Click the chevron or double-click the row |
| Find a file from the treemap | Click its block — the tree reveals it |
| File actions | Right-click a row or a treemap block |

## 🛠️ Build from source

Requires macOS 15+ and the Swift toolchain (Xcode **or** just the Command Line Tools: `xcode-select --install`).

```bash
git clone https://github.com/wintercarrot/StorageAnalyzer.git
cd StorageAnalyzer
./build_app.sh          # universal (Apple Silicon + Intel) release build
open StorageAnalyzer.app
```

`build_app.sh` produces `StorageAnalyzer.app` and a distributable `StorageAnalyzer.zip`.
For quick iteration, `swift run` works too.

### Releases

GitHub Actions builds every push. Pushing a tag like `v1.0.0` automatically publishes a release with the zip attached:

```bash
git tag v1.0.0 && git push origin v1.0.0
```

## 🧩 How it works

| File | Role |
| --- | --- |
| `Sources/StorageAnalyzer/Model.swift` | Background directory scanner, compact file tree, app state |
| `Sources/StorageAnalyzer/Treemap.swift` | Squarified treemap layout + Core Graphics renderer |
| `Sources/StorageAnalyzer/Views.swift` | SwiftUI interface: tree list, file type table, status bar |

The treemap uses the [squarified algorithm](https://www.win.tue.nl/~vanwijk/stm.pdf) (Bruls, Huizing & van Wijk) and cushion-style shading, the same idea that made WinDirStat's view so readable.

## 🤝 Contributing

Bug reports, ideas, and pull requests are welcome — open an [issue](https://github.com/wintercarrot/StorageAnalyzer/issues).

## ☕ Support

Storage Analyzer is free. If it helped you reclaim some gigabytes, you can
[buy me a coffee on Ko-fi](https://ko-fi.com/wintercarrot) ☕

---

<sub>Not affiliated with WinDirStat. Inspired by its excellent treemap approach.</sub>

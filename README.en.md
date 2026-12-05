# Craft SigmaTab for macOS

**An open-source desktop application for statistical analysis, visualisation and design of experiments on Mac.**

Craft SigmaTab brings data worksheets, charts and analysis results together in one project. The application runs locally; its interface is currently in Russian. This is an early alpha, and features and compatibility are still evolving.

Minitab was the inspiration and a functional reference for this project. Craft SigmaTab is an independent effort to make statistical analysis software friendly, accessible and free for experts around the world. The project is not officially affiliated with the developers of Minitab.

[Russian README](README.md) · [Project website](https://zerotoone.ru/) · [Download for macOS](https://zerotoone.ru/software/download/) · [Source and issues on GitVerse](https://gitverse.ru/ayakovenko/craft-sigmatab)

![Craft SigmaTab chart builder with a histogram](docs/screenshots/chart-builder.webp)

## What you can do

- Import CSV, TSV, XLSX and supported Minitab files; edit worksheets and save `.sigmatab` projects.
- Explore data with histograms, box plots, scatter plots and control charts.
- Use descriptive statistics, hypothesis tests, regression, analysis of variance and process capability analysis.
- Create and analyse supported experimental designs.

Support varies by file and feature; this alpha does not claim complete compatibility with Minitab. See the [detailed documentation](docs/craft-sigmatab-macos.md) and [Russian README](README.md).

| Distribution | Comparing groups |
| --- | --- |
| ![Histogram of cycle durations](docs/screenshots/distribution.webp) | ![Box plot by truck model](docs/screenshots/variability.webp) |

![Regression of cycle duration against loaded distance](docs/screenshots/regression.webp)

## Download

The current pre-release targets **macOS 14 or later on Apple Silicon**. [Download the DMG](https://zerotoone.ru/software/download/), open it and drag Craft SigmaTab into Applications.

The build is **not signed with an Apple Developer ID and has not been notarized**, so macOS may show a warning. See [Apple’s guidance on opening apps safely](https://support.apple.com/en-us/102445). Back up important data before using an alpha release.

## Build from source

You need macOS 14 or later and Xcode with Swift 6. Swift Package Manager downloads ZIPFoundation on first build. From the repository root, adjust the Xcode path if necessary:

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
macOS/build-app.sh
open 'dist/macOS/Craft SigmaTab.app'
```

The local build does not produce a Developer ID-signed or notarized installer. Run tests with `swift test --package-path macOS`; some comparison tests need external Minitab sample files that are not included. See the Russian README for details.

## Source, feedback and licence

The [GitVerse repository](https://gitverse.ru/ayakovenko/craft-sigmatab) is the reference source for the current public release. Please use its issues for bug reports and suggestions so discussions remain in one place. Reports should describe the version, macOS version, steps to reproduce and expected behaviour; do not attach private data.

Craft SigmaTab’s own source is distributed under the [MIT licence](LICENSE). Third-party dependencies retain their own licences. Screenshots and other assets are not automatically covered by the code licence.

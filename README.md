<p align="center">
  <img src="docs/app-icon.png" width="112" alt="Vesper app icon">
</p>

<h1 align="center">Vesper</h1>

<p align="center">A native iOS content hub</p>

<p align="center">
  <img src="https://img.shields.io/badge/iOS-27%2B-007AFF?style=flat-square" alt="Requires iOS 27 or later">
</p>

<p align="center">
  <a href="https://intradeus.github.io/http-protocol-redirector?r=altstore://source?url=https://raw.githubusercontent.com/DjangoCustard225/Vesper/main/altsource/source.json"><picture><source media="(max-width: 600px)" srcset="docs/buttons/altstore-compact.svg" width="30%"><img src="docs/buttons/altstore.svg" width="150" alt="Add to AltStore"></picture></a>
  <a href="https://intradeus.github.io/http-protocol-redirector?r=sidestore://source?url=https://raw.githubusercontent.com/DjangoCustard225/Vesper/main/altsource/source.json"><picture><source media="(max-width: 600px)" srcset="docs/buttons/sidestore-compact.svg" width="30%"><img src="docs/buttons/sidestore.svg" width="150" alt="Add to SideStore"></picture></a>
  <a href="https://intradeus.github.io/http-protocol-redirector?r=feather://source/https://raw.githubusercontent.com/DjangoCustard225/Vesper/main/altsource/source.json"><picture><source media="(max-width: 600px)" srcset="docs/buttons/feather-compact.svg" width="30%"><img src="docs/buttons/feather.svg" width="150" alt="Add to Feather"></picture></a>
</p>

<p align="center">
  <img src="docs/screenshots/vesper.png" width="100%" alt="Vesper on iPad in landscape and on iPhone">
</p>

<p align="center">
  <img src="docs/screenshots/discover.webp" width="24%" alt="Discover page with a featured movie and Continue Watching">
  <img src="docs/screenshots/episodes.webp" width="24%" alt="Show page with its episodes">
  <img src="docs/screenshots/library.webp" width="24%" alt="Library of saved movies and shows">
  <img src="docs/screenshots/search.webp" width="24%" alt="Search page with genres to browse">
</p>

<p align="center">
  <img src="docs/screenshots/player.webp" width="98%" alt="Video player in landscape">
</p>

## Features

- Stream through Stremio add-ons, including debrid, or your own Usenet provider.
- Play content using the built-in player, or in Infuse, Outplayer or VLC.
- Download videos to watch offline.
- Sync what you've watched with Trakt or SIMKL.

## Get started

1. Tap a button above to add Vesper to AltStore, SideStore or Feather, then install it from there. You can also [download the IPA](https://github.com/DjangoCustard225/Vesper/releases/latest/download/Vesper.ipa) and sign it yourself.
2. Open Vesper and follow the setup.
3. Add a source. Vesper doesn't come with any:
   - **Stremio add-on:** copy its install link, then paste it in **Settings → Sources → Add an Add-on**.
   - **Usenet:** enter your provider's details in **Settings → Sources → Usenet**. To search for releases without an add-on, also add an NZBFinder API key there.
4. Pick a title and press play.

You can also open an NZB file from **Settings → Sources → Usenet**.

In LiveContainer, turn on **Settings → Player → Show All Players** to use external players.

## Privacy

Vesper has no ads or analytics. Your library stays on your device, and sign-ins are kept in the iOS Keychain. If you connect Trakt or SIMKL, your watch history syncs with them.

## Build it yourself

On a Mac with Xcode 27, or on Linux with [xtool](https://github.com/xtool-org/xtool):

```sh
bash Scripts/BuildIPA.sh
```

The IPA is saved to `xtool/Vesper.ipa`. Your build won't include a TMDB key, so [get your own](https://www.themoviedb.org/settings/api) and add it when setup asks.

## Credits

Vesper is independent of Stremio. Playback uses [AetherEngine](https://github.com/superuser404notfound/AetherEngine), and Usenet support includes code from [SwiftNZB](https://github.com/valentinlehmann/swiftnzb) ([MIT license](Packages/UsenetEngine/LICENSE)). Other notices are in **Settings → About → Credits**. The player screenshot shows [Sintel](https://durian.blender.org), © Blender Foundation, [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/).

Vesper is available under the [MIT License](LICENSE).

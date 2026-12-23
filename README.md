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
  <a href="https://github.com/DjangoCustard225/Vesper/releases/latest/download/Vesper.ipa">Download the IPA</a>
</p>

<p align="center">
  <img src="docs/screenshots/vesper.png" width="100%" alt="Vesper on iPad in landscape and on iPhone">
</p>

## Features

- Stream through Stremio add-ons, including debrid, or your own Usenet provider.
- Play Dolby Vision and HDR in the built-in player, or open videos in Infuse, Outplayer or VLC.
- Download videos to watch offline.
- Sync what you've watched with Trakt or SIMKL.

## Get started

1. Tap a button above to add Vesper to AltStore, SideStore or Feather, then install it from there. You can also download the IPA and sign it yourself.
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

Vesper is independent of Stremio. Playback uses [AetherEngine](https://github.com/superuser404notfound/AetherEngine), and Usenet support includes code from SwiftNZB ([MIT license](Packages/UsenetEngine/LICENSE)). Other notices are in **Settings → About → Credits**.

Vesper is available under the [MIT License](LICENSE).

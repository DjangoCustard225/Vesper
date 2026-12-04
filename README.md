<p align="center">
  <img src="docs/app-icon.png" width="112" alt="Vesper app icon">
</p>

<h1 align="center">Vesper</h1>

<p align="center">
  <img src="https://img.shields.io/badge/iOS-27%2B-007AFF?style=flat-square" alt="Requires iOS 27 or later">
</p>

<p align="center">
  <a href="https://intradeus.github.io/http-protocol-redirector?r=altstore://source?url=https://raw.githubusercontent.com/DjangoCustard225/Vesper/main/altsource/source.json"><img src="docs/buttons/altstore.svg" height="54" alt="Add to AltStore"></a>
  <a href="https://intradeus.github.io/http-protocol-redirector?r=sidestore://source?url=https://raw.githubusercontent.com/DjangoCustard225/Vesper/main/altsource/source.json"><img src="docs/buttons/sidestore.svg" height="54" alt="Add to SideStore"></a>
  <a href="https://intradeus.github.io/http-protocol-redirector?r=feather://source/https://raw.githubusercontent.com/DjangoCustard225/Vesper/main/altsource/source.json"><img src="docs/buttons/feather.svg" height="54" alt="Add to Feather"></a>
</p>

Vesper is a media player written in Swift for iOS. It connects to external services and addons to display, stream and download content in a modern interface.

## Screenshots

<p align="center">
  <img src="altsource/screenshots/01-discover.jpg" width="32%" alt="Discover">
  <img src="altsource/screenshots/02-movie.jpg" width="32%" alt="Movie details">
  <img src="altsource/screenshots/03-series.jpg" width="32%" alt="Series details">
</p>

<p align="center">
  <img src="altsource/screenshots/04-library.jpg" width="32%" alt="Library">
  <img src="altsource/screenshots/05-settings.jpg" width="32%" alt="Settings">
  <img src="altsource/screenshots/06-search.jpg" width="32%" alt="Search">
</p>

## What you can do

- Browse movies and shows, cast and related titles.
- Stream from Stremio add-ons or your own Usenet provider.
- Use the built-in player, or use external players like VLC, Infuse or Outplayer.
- Download content to watch offline.
- Keep a library and sync watched history with Trakt or SIMKL.

## Get started

1. Add Vesper with the buttons at the top, or download the IPA from the [latest release](https://github.com/DjangoCustard225/Vesper/releases/latest). It needs **iOS 27 or later**, and the IPA is unsigned, so it needs signing before installation.
2. Add a TMDB API key in **Settings → TMDB**.
3. Optionally, configure the other services in the settings for an enriched experience.
4. Add an add-on in **Settings → Add-ons** or a Usenet provider in **Settings → Usenet**.
5. Open a title, tap **Play** and choose a source.

In LiveContainer, turn on **Settings → Video Player → Show all external players**. Vesper doesn't include content or support torrents.

## Privacy

Your library and resume points stay on your device. Credentials are stored in iOS Keychain. Vesper has no ads or analytics.

## Credits

Vesper is independent of Stremio. Playback uses [AetherEngine](https://github.com/superuser404notfound/AetherEngine) and Usenet downloading is adapted from SwiftNZB. Other notices are in **Settings → About → Credits**. Licensed under [MIT](LICENSE).

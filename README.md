# Muse for Mac

Native macOS app (SwiftUI), same account, library, playlists and downloads as the other Muse apps.

- macOS 13 Ventura or newer, Intel and Apple Silicon (one universal app).
- On macOS 26 Tahoe the player bar, buttons and Now Playing use **Liquid Glass**; older macOS gets the blurred material look.
- Sidebar (Home, Search, Songs, Albums, Artists, Liked, Downloads, Playlists), sortable Songs table,
  right-click menus with **Share** (copy link / AirDrop / Messages), lyrics and queue panel,
  full-window Now Playing, equalizer, crossfade, speaker picker, sleep timer, offline downloads,
  menu bar mini player, dock menu, media keys and Control Center.
- Keyboard: Space play/pause · ⌘← / ⌘→ previous/next · ⌘↑ / ⌘↓ volume · ⌘R repeat ·
  ⌥⌘L lyrics · ⌥⌘U queue · ⇧⌘F Now Playing · ⌘[ back · ⌘1/2/3 Home/Search/Liked · ⌘N new playlist · ⌘, settings.

Not in this version yet: Discord status, Rewind, Import playlist.

## Build

GitHub Actions (`.github/workflows/macos.yml`) builds it on every push to `main`: XcodeGen → universal Release build → ad-hoc signature → `Muse.dmg` (artifact **Muse-dmg**).

On a Mac by hand:

```sh
brew install xcodegen
xcodegen generate
xcodebuild -project Muse.xcodeproj -scheme Muse -configuration Release ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO CODE_SIGN_IDENTITY="-" build
```

## Install (no Apple developer account → ad-hoc signed)

Open `Muse.dmg`, drag Muse to Applications. The first time: right-click Muse → **Open** → Open
(or System Settings → Privacy & Security → **Open Anyway**). After that it opens normally.

## Updates

The app reads `https://usemuse.space/app/download/macos.json` (`{"version","url","notes"}`) and shows
"New version" in the sidebar and Settings. Put `Muse.dmg` and `macos.json` in `data/updates` on the server.

## Data on the Mac

`~/Library/Application Support/Muse/`: `session` (sign-in, readable only by you) and `Downloads/`.

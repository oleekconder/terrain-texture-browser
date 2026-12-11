# Terrain Texture Browser for Terrain3D

A texture library in the bottom panel of the Godot editor. Every texture pack and PBR texture set in
your project shows up as a thumbnail; one click puts it on your Terrain3D.

## Features

- **One click.** Select a slot in Terrain3D's texture dock, click a thumbnail in the browser, and it
  replaces that slot. With no slot selected, the click adds the texture. Click a texture again to
  remove it. Shift+click always adds a new slot. Every action can be undone.
- **See what's on the terrain.** Textures already in use get a green frame and their slot number;
  the selected slot has an orange frame.
- **Any PBR pack works.** Folders with ordinary maps (Color / Normal / Roughness / Height / AO, HDRP mask,
  ORM, RMA, Unity metallic-smoothness ...) are packed into Terrain3D's format the first time you use
  them. Naming from Poly Haven, ambientCG, Quixel, Poliigon, Substance, Unity and Unreal is understood.
- **Even without names.** If file names say nothing, the maps are recognised from the pixels
  (marked `PBR?` so you can check them).
- **Fix it by hand.** Right-click a set to choose which file is which, tick DirectX normals or
  smoothness. The choice is saved next to the textures (`terrain_browser.json`) and travels with them.
- **8 free hand-painted textures** included to start with.

## Install

1. Install and enable **Terrain3D** (Asset Store tab, search "Terrain3D"). Without it the browser
   shows a button that opens the Asset Store on Terrain3D for you.
2. Copy `addons/terrain_texture_browser` into your project (or install it from the Asset Store).
3. Project > Project Settings > Plugins: enable **Terrain Texture Browser**.
4. Open the **Terrain Textures** tab in the bottom panel.

## Use

- Open a scene with a Terrain3D node.
- Copy texture packs or PBR folders anywhere into the project and press **Rescan**.
  Packs kept in `addons/` (Godot's recommended place for bought content) are found too;
  only plugin folders are skipped.
- All textures on one terrain must share one resolution (for example all 2K or all 1K):
  the browser tells you when they don't.

Packed copies of PBR sets are kept in `res://terrain_browser_packed`; delete that folder to repack.

## Updates

Once a day the browser reads a small version file from the internet. When a newer version exists,
a strip with a download link appears; nothing is downloaded or replaced by itself.
Turn it off in Editor Settings > `terrain_texture_browser/check_for_updates`.

Requires Godot 4.2+ and Terrain3D 1.0+.

## License

Code: MIT (see `LICENSE`). Sample textures: free to use in your projects, not to resell
(see `samples/LICENSE.txt`).

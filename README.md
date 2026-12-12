# XMB Wallpaper for macOS

A native macOS live wallpaper port of the **"PS3 XMB V2"** Wallpaper Engine scene
([Steam Workshop 2538713679](https://steamcommunity.com/sharedfiles/filedetails/?id=2538713679)), by way of the
KDE Plasma port [edgeyaw/ps3-xmb-v2-port](https://github.com/edgeyaw/ps3-xmb-v2-port). Swift + Metal, no
dependencies.

It draws the animated wave, the drifting sparkles and the soft out-of-focus dots behind your desktop icons on
every display and Space, and pauses whenever it's fully covered.

## Build

Needs only the Xcode Command Line Tools (`xcode-select --install`). Shaders are compiled at launch.

```sh
./build.sh            # builds build/XMB Wallpaper.app
./build.sh --install  # also installs it to ~/Applications
```

## Menu bar

- **Colour**: *Mac Wallpaper Blue* (default; the macOS default wallpaper's palette), the current month like a
  real PS3, or any fixed month
- **Night Colours**
- **Open at Login**
- **Quit**

Wave size and shape live at the top of `main.swift` (`waveMid`, `waveAmp`, `waveThick`, `particleScale`).

`XMBWallpaper --snapshot out.png [width height scale]` renders one frame to a PNG, for checking changes.

## How it works

| File | What it is |
|---|---|
| `Resources/Shaders.metal` | Background + wave + particle compositing (a line-for-line port of the KDE port's `xmb.frag`), and the particle shader |
| `main.swift` | Particle system (reimplementing Qt Quick Particles' emitters, colour tables and blending), renderer, desktop windows, menu |
| `Resources/Day.png`, `Night.png` | PS3 monthly colour strips |
| `Resources/Wallpaper.png` | 6x8 averaged palette of the macOS default wallpaper |
| `Resources/halo_6.png`, `colortable.png`, `opacity_*.png` | Particle sprite and lifetime tables |

## Credits and licence

- The wave shader, colour strips and particle settings come from **"PS3 XMB V2"** by its Steam Workshop author,
  via the KDE port.
- `halo_6.png` is Wallpaper Engine's built-in particle texture.
- The look is Sony's PlayStation 3 XMB.

For **personal use** only. Don't redistribute or make this repository public without the Workshop author's
permission.

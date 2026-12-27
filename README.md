<img src="docs/logo.png" width="128" alt="Pinselo logo">

# Pinselo

**English** · [Deutsch](README.de.md)

Remove objects and retouch skin on your Mac. Everything runs locally: the app makes no network connections.

> **Beta 0.1.0-beta.7**. Please work on copies of your photos.

![Pinselo with a marked area](docs/screenshot-en.png)

## Install

Requires a Mac with Apple silicon and macOS 13 or later. Tested on macOS 27 only so far.

1. Download `Pinselo-0.1.0-beta.7.dmg` from [Releases](https://github.com/pickluxx/pinselo/releases) and open it.
2. Drag **Pinselo** to **Applications**.

macOS blocks the first launch because the app is not notarized by Apple. Allow it under
*System Settings > Privacy & Security > Open Anyway*.

## Features

- **Remove objects:** paint over something and the LaMa model fills it in.
- **Find blemishes automatically:** skin blemishes, or dust spots if there is no face in the image. *Mark First* lets you check them before removal.
- **Skin & portrait:** evens out skin tone, keeps pores, protects eyes, brows and lips. Sliders update live.
- **Reduce shine:** tones down pale highlights on skin and keeps the pores.
- **Correction brush:** after a portrait retouch, paint to take the effect back or apply it again in places.
- **Dodge & Burn:** paint to lighten or darken, with a live preview. Flow per stroke, overall strength and tonal range are adjustable, and hues are kept. *Even Out Skin* softens light and dark patches automatically, *Sculpt Face* emphasizes light and shadow. Both create a layer you can adjust and keep painting on.
- **Healing brush:** paint over a spot, it is fixed when you let go.
- **Before/after split, undo, reset**, 8 and 16 bit, TIFF, PNG, JPEG and HEIC.
- English, German, French, Spanish, Italian and Dutch. Light and dark mode follow the system.

## Shortcuts

| Input | Effect |
|---|---|
| Cmd + `+`, Cmd + `-` | Zoom in, out |
| Cmd + 0, Cmd + 1 | Fit, actual size |
| B, E, J | Paint, erase, heal |
| X | Switch paint and erase, or dodge and burn |
| O, Shift + Cmd + D | Dodge & Burn |
| Option or right button + drag | Opposite brush |
| `,` and `.` | Smaller, larger brush |
| Shift + `,` and Shift + `.` | Harder, softer brush |
| Pinch, Cmd + scroll, mouse wheel | Zoom |
| Space + drag, two-finger scroll | Pan |
| Y | After, split, before |
| Shift + Cmd + E, Shift + Cmd + H | Remove Objects, Skin & Portrait |
| Shift + Cmd + A | Run automatic |
| Return | Run tool |
| Cmd + D, Shift + Cmd + I | Clear, invert mask |
| Cmd + Z, Shift + Cmd + Z | Undo, redo |
| Cmd + R | Reset |
| Cmd + O, Cmd + S | Open, save as |
| Esc | Stop processing |

## Known limits

- LaMa works at 768 x 768 pixels per area. Large holes in high-resolution images come out softer than their surroundings.
- The automatic mode finds blemishes and dust, not larger objects. It cannot tell moles from blemishes.
- Automatic detection has been tested on drawn test images, not on a wide range of real portraits.
- The translations have not been reviewed by native speakers.

## Build

Only the Xcode Command Line Tools are needed:

```bash
./build_app.sh
./native/Tests/run.sh
```

The Photoshop filter in `plugin` is experimental. It needs the Adobe Photoshop SDK and has only been tested against a
simulated host, never in Photoshop. See [README.de.md](README.de.md#photoshop-plugin-experimentell).

Third-party components: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

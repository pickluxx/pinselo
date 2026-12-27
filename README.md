<img src="docs/logo.png" width="128" alt="Pinselo logo">

# Pinselo: free photo retouching app for Mac

**English** · [Deutsch](README.de.md)

Pinselo is a free, open-source photo editor for macOS that **removes objects, pimples and blemishes** and **retouches
portraits**. It smooths skin while keeping the pores, reduces shine and offers dodge & burn. The AI runs offline on your
Mac: no account, no subscription, and your photos are never uploaded.

**Version 1.0.1** · [Download](https://github.com/pickluxx/pinselo/releases/latest) · [Report a problem](https://github.com/pickluxx/pinselo/issues)

![Portrait retouching on a Mac with Pinselo, before and after view](docs/portrait-en.jpg)

Two clicks, no manual work: *Remove Blemishes*, then *Retouch Portrait*.

| Before | After |
|---|---|
| ![Portrait of a man with pimples before retouching](docs/face-1-before.jpg) | ![The same portrait with pimples removed](docs/face-1-after.jpg) |
| ![Portrait of a woman with blemishes and shiny skin](docs/face-2-before.jpg) | ![The same portrait after skin retouching](docs/face-2-after.jpg) |
| ![Portrait of an older woman before retouching](docs/face-3-before.jpg) | ![The same portrait with natural skin texture kept](docs/face-3-after.jpg) |

| Remove blemishes automatically | Dodge & Burn |
|---|---|
| ![Remove blemishes automatically](docs/remove-en.jpg) | ![Dodge & Burn](docs/dodge-burn-en.jpg) |

![Mark blemishes first and check them before removal](docs/mark-en.jpg)

*The people in the screenshots are AI-generated.*

## Download and install

Requires a Mac with Apple silicon and macOS 13 or later. Tested on macOS 27 only so far.

1. Download `Pinselo-1.0.1.dmg` from [Releases](https://github.com/pickluxx/pinselo/releases) and open it.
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

## Updates and privacy

The app uses the internet only to check for updates. *Pinselo > Check for Updates …* asks GitHub for the latest version
number and links to the download. A daily check is off by default, you can turn it on in *About Pinselo*. No images and no
usage data are sent. As with any web request, GitHub sees your IP address.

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

## Questions

**Is Pinselo free?** Yes. It is open source under the MIT license, without ads, account or subscription.

**Are my photos uploaded?** No. All processing happens on your Mac and works without internet.

**How do I remove an object or person from a photo?** Open the photo, paint over the object and click *Remove*.

**Do I need Photoshop?** No. Pinselo is a standalone Mac app.

**Does it run on Intel Macs or Windows?** No, only on Macs with Apple silicon (M1 or later).

## Known limits

- LaMa works at 768 x 768 pixels per area. Large holes in high-resolution images come out softer than their surroundings.
- The automatic mode finds blemishes and dust, not larger objects. It cannot tell moles from blemishes.
- If a face has many spots, it removes red pimples and leaves brown freckles. In overexposed photos it cannot tell them apart and leaves most spots.
- Automatic portrait retouching has been checked on 14 real portraits with different skin tones, beards, glasses and light.
- Smoothing can soften freckles. Lower *Smoothing* or use the correction brush to bring them back.
- Without a face in the image, skin-colored surfaces such as brick walls can be mistaken for skin.
- Keep your originals: saving over the source file replaces it.
- The translations have not been reviewed by native speakers.

## Build

Only the Xcode Command Line Tools are needed:

```bash
./build_app.sh
./native/Tests/run.sh
```

The Photoshop filter in `plugin` is experimental. It needs the Adobe Photoshop SDK and has only been tested against a
simulated host, never in Photoshop. See [README.de.md](README.de.md#photoshop-plugin-experimentell).

## License

Pinselo is released under the [MIT license](LICENSE). Third-party components, including the LaMa model, keep their own
licenses: [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

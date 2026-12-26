# Third-party components

**LaMa (big-lama)**, resolution-robust large mask inpainting with Fourier convolutions, by Suvorov et al.
Source: https://github.com/advimman/lama, Apache License 2.0, see [licenses/LaMa-LICENSE.txt](licenses/LaMa-LICENSE.txt).

Changes: the pretrained weights were converted to Core ML (16-bit floating point, fixed input size 768 x 768)
with `native/Tools/convert_lama.py`, starting from the TorchScript export at https://github.com/Sanster/models.

Everything else in the app uses Apple's system frameworks only.
Adobe and Photoshop are trademarks of Adobe. This project is not affiliated with Adobe and contains no Adobe SDK code.

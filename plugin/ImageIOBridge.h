// Verlustfreie TIFF-Ein-/Ausgabe ausschließlich über Apple ImageIO/CoreGraphics.
#pragma once
#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

namespace lair {

struct Raster {
    int width = 0;
    int height = 0;
    int channels = 0;         // 1 (Grau) oder 3 (RGB), interleaved, ohne Zeilen-Padding
    int bits = 0;             // 8 oder 16 (voller Bereich 0..65535, Host-Byteorder)
    std::vector<uint8_t> pixels;

    size_t rowBytes() const { return size_t(width) * channels * (bits / 8); }
    uint8_t* row(int y) { return pixels.data() + size_t(y) * rowBytes(); }
    const uint8_t* row(int y) const { return pixels.data() + size_t(y) * rowBytes(); }
    void allocate(int w, int h, int c, int b) {
        width = w; height = h; channels = c; bits = b;
        pixels.assign(size_t(h) * rowBytes(), 0);
    }
    void release() { std::vector<uint8_t>().swap(pixels); }
};

// Beide Funktionen werfen std::runtime_error mit lesbarer Meldung.
void writeTiff(const std::string& path, const Raster& image, const std::vector<uint8_t>& icc);
Raster readTiffRGB(const std::string& path);

// Photoshop speichert 16 Bit als 0..32768. Beide Abbildungen sind zusammen verlustfrei.
inline uint16_t photoshopTo16(uint16_t v) {
    const uint32_t c = v > 32768u ? 32768u : v;
    return uint16_t((c * 65535u + 16384u) / 32768u);
}
inline uint16_t photoshopFrom16(uint16_t v) {
    return uint16_t((uint32_t(v) * 32768u + 32767u) / 65535u);
}

}  // namespace lair

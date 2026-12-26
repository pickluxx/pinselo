#include "ImageIOBridge.h"

#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>

#include <stdexcept>

namespace lair {
namespace {

// Minimaler RAII-Halter für Core-Foundation-Objekte.
template <typename T>
class CF {
public:
    explicit CF(T ref = nullptr) : ref_(ref) {}
    ~CF() { if (ref_) CFRelease(ref_); }
    CF(const CF&) = delete;
    CF& operator=(const CF&) = delete;
    T get() const { return ref_; }
    explicit operator bool() const { return ref_ != nullptr; }
private:
    T ref_;
};

CFURLRef fileURL(const std::string& path) {
    return CFURLCreateFromFileSystemRepresentation(
        kCFAllocatorDefault, reinterpret_cast<const UInt8*>(path.data()), CFIndex(path.size()), false);
}

CGColorSpaceRef makeColorSpace(int channels, const std::vector<uint8_t>& icc) {
    if (channels == 1) return CGColorSpaceCreateDeviceGray();
    if (!icc.empty()) {
        CF<CFDataRef> data(CFDataCreate(kCFAllocatorDefault, icc.data(), CFIndex(icc.size())));
        CGColorSpaceRef cs = data ? CGColorSpaceCreateWithICCData(data.get()) : nullptr;
        if (cs && CGColorSpaceGetNumberOfComponents(cs) == 3) return cs;
        if (cs) CGColorSpaceRelease(cs);
    }
    return CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
}

}  // namespace

void writeTiff(const std::string& path, const Raster& img, const std::vector<uint8_t>& icc) {
    CF<CGColorSpaceRef> space(makeColorSpace(img.channels, icc));
    // Kein Kopieren: der Provider zeigt direkt auf den Raster-Speicher.
    CF<CGDataProviderRef> provider(
        CGDataProviderCreateWithData(nullptr, img.pixels.data(), img.pixels.size(), nullptr));
    const CGBitmapInfo info = CGBitmapInfo(kCGImageAlphaNone) |
        CGBitmapInfo(img.bits == 16 ? kCGBitmapByteOrder16Little : kCGBitmapByteOrderDefault);
    CF<CGImageRef> image(CGImageCreate(
        size_t(img.width), size_t(img.height), size_t(img.bits), size_t(img.bits * img.channels),
        img.rowBytes(), space.get(), info, provider.get(), nullptr, false, kCGRenderingIntentDefault));
    if (!image) throw std::runtime_error("CGImage konnte nicht erzeugt werden.");

    CF<CFURLRef> url(fileURL(path));
    CF<CGImageDestinationRef> dest(
        CGImageDestinationCreateWithURL(url.get(), CFSTR("public.tiff"), 1, nullptr));
    if (!dest) throw std::runtime_error("TIFF-Datei konnte nicht angelegt werden: " + path);

    const int compression = 1;  // 1 = unkomprimiert: verlustfrei und am schnellsten
    CF<CFNumberRef> compNumber(CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &compression));
    const void* tiffKeys[] = {kCGImagePropertyTIFFCompression};
    const void* tiffValues[] = {compNumber.get()};
    CF<CFDictionaryRef> tiff(CFDictionaryCreate(kCFAllocatorDefault, tiffKeys, tiffValues, 1,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks));
    const void* keys[] = {kCGImagePropertyTIFFDictionary};
    const void* values[] = {tiff.get()};
    CF<CFDictionaryRef> props(CFDictionaryCreate(kCFAllocatorDefault, keys, values, 1,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks));

    CGImageDestinationAddImage(dest.get(), image.get(), props.get());
    if (!CGImageDestinationFinalize(dest.get()))
        throw std::runtime_error("TIFF-Datei konnte nicht geschrieben werden (Speicherplatz?): " + path);
}

Raster readTiffRGB(const std::string& path) {
    CF<CFURLRef> url(fileURL(path));
    const void* keys[] = {kCGImageSourceShouldCache, kCGImageSourceShouldAllowFloat};
    const void* values[] = {kCFBooleanFalse, kCFBooleanFalse};
    CF<CFDictionaryRef> options(CFDictionaryCreate(kCFAllocatorDefault, keys, values, 2,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks));
    CF<CGImageSourceRef> source(CGImageSourceCreateWithURL(url.get(), options.get()));
    CF<CGImageRef> image(source ? CGImageSourceCreateImageAtIndex(source.get(), 0, options.get()) : nullptr);
    if (!image) throw std::runtime_error("Das Ergebnisbild konnte nicht gelesen werden: " + path);

    const CGImageRef im = image.get();
    const int bits = int(CGImageGetBitsPerComponent(im));
    const int bytes = bits / 8;
    const size_t bpp = CGImageGetBitsPerPixel(im) / 8;
    const CGBitmapInfo order = CGImageGetBitmapInfo(im) & kCGBitmapByteOrderMask;
    const CGImageAlphaInfo alpha = CGImageGetAlphaInfo(im);
    const bool alphaFirst = alpha == kCGImageAlphaFirst || alpha == kCGImageAlphaPremultipliedFirst ||
                            alpha == kCGImageAlphaNoneSkipFirst;
    const bool orderOk = bits == 8 ? order == kCGBitmapByteOrderDefault || order == kCGBitmapByteOrder32Big
                                   : order != kCGBitmapByteOrder32Little && order != kCGBitmapByteOrder32Big;
    if ((bits != 8 && bits != 16) || bpp < size_t(3 * bytes) || alphaFirst || !orderOk ||
        CGColorSpaceGetModel(CGImageGetColorSpace(im)) != kCGColorSpaceModelRGB)
        throw std::runtime_error("Unerwartetes Pixelformat im Ergebnisbild.");

    // Rohdaten ohne Farbumrechnung: der DataProvider liefert die gespeicherten Werte.
    CF<CFDataRef> data(CGDataProviderCopyData(CGImageGetDataProvider(im)));
    const size_t rowBytes = CGImageGetBytesPerRow(im);
    Raster out;
    out.allocate(int(CGImageGetWidth(im)), int(CGImageGetHeight(im)), 3, bits);
    if (!data || size_t(CFDataGetLength(data.get())) <
                     rowBytes * size_t(out.height - 1) + bpp * size_t(out.width))
        throw std::runtime_error("Das Ergebnisbild ist unvollständig.");

    const uint8_t* base = CFDataGetBytePtr(data.get());
    const bool bigEndian = bits == 16 && order != kCGBitmapByteOrder16Little;
    for (int y = 0; y < out.height; ++y) {
        const uint8_t* src = base + size_t(y) * rowBytes;
        uint8_t* dst = out.row(y);
        if (bits == 8) {
            for (int x = 0; x < out.width; ++x, src += bpp, dst += 3) {
                dst[0] = src[0]; dst[1] = src[1]; dst[2] = src[2];
            }
        } else {
            auto* dst16 = reinterpret_cast<uint16_t*>(dst);
            for (int x = 0; x < out.width; ++x, src += bpp, dst16 += 3)
                for (int c = 0; c < 3; ++c) {
                    const uint8_t a = src[2 * c], b = src[2 * c + 1];
                    dst16[c] = bigEndian ? uint16_t((a << 8) | b) : uint16_t((b << 8) | a);
                }
        }
    }
    return out;
}

}  // namespace lair

// Lädt das gebaute Bundle wie Photoshop und prüft den kompletten Datenweg.
// Aufruf: mock_host <Pfad zur Mach-O im Bundle> <Ordner mit der App>
#include "PIDefines.h"
#include "PIFilter.h"
#include "../plugin/ImageIOBridge.h"
#include "../plugin/PluginTerminology.h"

#include <chrono>
#include <cstdio>
#include <cstring>
#include <dlfcn.h>
#include <map>
#include <string>
#include <unistd.h>
#include <vector>

typedef void (*EntryPoint)(const int16, FilterRecordPtr, intptr_t*, int16*);

static int gFailures = 0;
#define CHECK(cond, name) do { const bool ok = (cond); printf("  %s %s\n", ok ? "ok  " : "FAIL", name); if (!ok) ++gFailures; } while (0)

// ---- Handles und Deskriptoren
struct FakeHandle { Ptr p; int32 size; };
static Handle hNew(int32 n) { auto* h = new FakeHandle{new char[size_t(n) + 1](), n}; return reinterpret_cast<Handle>(h); }
static void hDispose(Handle h) { auto* f = reinterpret_cast<FakeHandle*>(h); delete[] f->p; delete f; }
static int32 hSize(Handle h) { return reinterpret_cast<FakeHandle*>(h)->size; }
static Ptr hLock(Handle h, Boolean) { return reinterpret_cast<FakeHandle*>(h)->p; }
static void hUnlock(Handle) {}
static HandleProcs gHandles{hNew, hDispose, hSize, hLock, hUnlock};

static std::string gWriting;
static bool gReadDone;
static PIDescriptorHandle gReading;
static PIWriteDescriptor openW() { gWriting.clear(); return reinterpret_cast<PIWriteDescriptor>(1); }
static OSErr closeW(PIWriteDescriptor, PIDescriptorHandle* out) {
    *out = hNew(int32(gWriting.size())); memcpy(hLock(*out, false), gWriting.data(), gWriting.size()); return 0; }
static OSErr putText(PIWriteDescriptor, DescriptorKeyID k, Handle h) {
    if (k == lairKeyRecipe) gWriting.assign(hLock(h, false), size_t(hSize(h))); return 0; }
static PIReadDescriptor openR(PIDescriptorHandle h, DescriptorKeyID*) { gReading = h; gReadDone = false; return reinterpret_cast<PIReadDescriptor>(1); }
static OSErr closeR(PIReadDescriptor) { return 0; }
static Boolean getKey(PIReadDescriptor, DescriptorKeyID* k, DescriptorTypeID* t, int32* f) {
    if (gReadDone) return false; gReadDone = true; *k = lairKeyRecipe; *t = 'TEXT'; *f = 0; return true; }
static OSErr getText(PIReadDescriptor, Handle* out) {
    *out = hNew(hSize(gReading)); memcpy(hLock(*out, false), hLock(gReading, false), size_t(hSize(gReading))); return 0; }
static WriteDescriptorProcs gWrite{openW, closeW, putText};
static ReadDescriptorProcs gRead{openR, closeR, getKey, getText};

// ---- Dokument
struct Doc {
    int w, h, planes, depth;
    std::vector<uint8_t> px, sel;
    VRect bounds;
    int bps() const { return depth / 8; }
    uint8_t* at(int x, int y, int c) { return &px[((size_t(y) * w + x) * planes + c) * bps()]; }
};
static Doc* gDoc;
static FilterRecord gRec;
static BigDocumentStruct gBig;
static std::vector<uint8_t> gIn, gOut, gMask;
static VRect gOutRect;
static int gOutLo, gOutHi;
static std::chrono::steady_clock::time_point gAbortAt;
static bool gAbortSet;

static bool empty(const VRect& r) { return r.right <= r.left || r.bottom <= r.top; }

static void flushOut() {
    if (empty(gOutRect)) return;
    const int b = gDoc->bps(), n = gOutHi - gOutLo + 1, w = gOutRect.right - gOutRect.left;
    for (int y = gOutRect.top; y < gOutRect.bottom; ++y)
        for (int x = gOutRect.left; x < gOutRect.right; ++x) {
            const size_t o = (size_t(y - gOutRect.top) * w + (x - gOutRect.left)) * n * b;
            const int s = gDoc->sel.empty() ? 255 : gDoc->sel[size_t(y) * gDoc->w + x];
            for (int c = 0; c < n; ++c) {
                uint8_t* d = gDoc->at(x, y, gOutLo + c);
                if (b == 1) *d = uint8_t((*d * (255 - s) + gOut[o + c] * s + 127) / 255);
                else {
                    uint16_t oldv, newv; memcpy(&oldv, d, 2); memcpy(&newv, &gOut[o + c * 2], 2);
                    const uint16_t v = uint16_t((uint32_t(oldv) * (255 - s) + uint32_t(newv) * s + 127) / 255); memcpy(d, &v, 2);
                }
            }
        }
    gOutRect = {};
}

static OSErr advanceState() {
    flushOut();
    const int b = gDoc->bps();
    const VRect in = gBig.inRect32, out = gBig.outRect32, m = gBig.maskRect32;
    gRec.inData = gRec.outData = gRec.maskData = nullptr;
    if (!empty(in)) {
        const int n = gRec.inHiPlane - gRec.inLoPlane + 1, w = in.right - in.left;
        gRec.inRowBytes = w * n * b + 6;                       // absichtlich mit Padding
        gIn.assign(size_t(gRec.inRowBytes) * (in.bottom - in.top), 0xEE);
        for (int y = in.top; y < in.bottom; ++y) for (int x = in.left; x < in.right; ++x)
            memcpy(&gIn[size_t(y - in.top) * gRec.inRowBytes + size_t(x - in.left) * n * b], gDoc->at(x, y, gRec.inLoPlane), size_t(n * b));
        gRec.inData = gIn.data();
    }
    if (!empty(m) && !gDoc->sel.empty()) {
        const int w = m.right - m.left;
        gRec.maskRowBytes = w + 3;
        gMask.assign(size_t(gRec.maskRowBytes) * (m.bottom - m.top), 0xEE);
        for (int y = m.top; y < m.bottom; ++y) memcpy(&gMask[size_t(y - m.top) * gRec.maskRowBytes], &gDoc->sel[size_t(y) * gDoc->w + m.left], size_t(w));
        gRec.maskData = gMask.data();
    }
    if (!empty(out)) {
        gOutRect = out; gOutLo = gRec.outLoPlane; gOutHi = gRec.outHiPlane;
        gRec.outRowBytes = (out.right - out.left) * (gOutHi - gOutLo + 1) * b;
        gOut.assign(size_t(gRec.outRowBytes) * (out.bottom - out.top), 0);
        gRec.outData = gOut.data();
    }
    return 0;
}
static Boolean testAbort() { return gAbortSet && std::chrono::steady_clock::now() >= gAbortAt; }
static void progress(int32, int32) {}

static Str255 gError;
static PIDescriptorParameters gParams;

static Doc makeDoc(int w, int h, int planes, int depth, bool selection) {
    Doc d{w, h, planes, depth, {}, {}, {0, 0, h, w}};
    d.px.resize(size_t(w) * h * planes * (depth / 8));
    uint32_t seed = 7;
    for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) for (int c = 0; c < planes; ++c) {
        seed = seed * 1664525u + 1013904223u;
        if (depth == 8) *d.at(x, y, c) = uint8_t(seed >> 24);
        else { const uint16_t v = uint16_t((seed >> 8) % 32769u); memcpy(d.at(x, y, c), &v, 2); }
    }
    if (selection) {
        d.sel.assign(size_t(w) * h, 0);
        d.bounds = {h / 4, w / 4, h / 2, w / 2};
        for (int y = d.bounds.top; y < d.bounds.bottom; ++y) for (int x = d.bounds.left; x < d.bounds.right; ++x) d.sel[size_t(y) * w + x] = 255;
    }
    return d;
}

static int16 runFilter(EntryPoint entry, Doc& doc, int abortAfterMs = -1) {
    gDoc = &doc;
    memset(&gRec, 0, sizeof gRec); memset(&gBig, 0, sizeof gBig); gOutRect = {}; gError[0] = 0;
    gRec.abortProc = testAbort; gRec.progressProc = progress; gRec.advanceState = advanceState;
    gRec.handleProcs = &gHandles; gRec.descriptorParameters = &gParams; gRec.errorString = &gError;
    gRec.bigDocumentData = &gBig; gRec.depth = doc.depth; gRec.planes = int16(doc.planes);
    gRec.haveMask = !doc.sel.empty(); gRec.inLayerPlanes = 3; gRec.inTransparencyMask = doc.planes > 3;
    gBig.imageSize32 = {doc.h, doc.w}; gBig.filterRect32 = doc.bounds;
    gParams.writeDescriptorProcs = &gWrite; gParams.readDescriptorProcs = &gRead;
    gAbortSet = abortAfterMs >= 0; gAbortAt = std::chrono::steady_clock::now() + std::chrono::milliseconds(abortAfterMs);
    intptr_t data = 0; int16 result = 0;
    for (int16 s : {int16(filterSelectorParameters), int16(filterSelectorPrepare), int16(filterSelectorStart), int16(filterSelectorFinish)}) {
        entry(s, &gRec, &data, &result);
        if (result) return result;
        if (s == filterSelectorStart) flushOut();
    }
    return 0;
}
static std::string error() { return std::string(reinterpret_cast<char*>(gError) + 1, gError[0]); }
static void resetDescriptor(int16 playInfo) {
    if (gParams.descriptor) hDispose(gParams.descriptor);
    gParams.descriptor = nullptr; gParams.playInfo = playInfo;
}
static void mode(const char* m) { setenv("FAKE_APP_MODE", m, 1); }

int main(int argc, char** argv) {
    if (argc < 3) return 64;
    setenv("PINSELO_APP_DIR", argv[2], 1);
    void* lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!lib) { printf("dlopen: %s\n", dlerror()); return 1; }
    auto entry = reinterpret_cast<EntryPoint>(dlsym(lib, "PluginMain"));
    if (!entry) { puts("PluginMain fehlt"); return 1; }

    if (argc > 3 && !strcmp(argv[3], "--replay")) {            // echte App, ohne Fenster
        FILE* f = fopen(argv[4], "rb"); std::string r; char buf[4096]; size_t n;
        while ((n = fread(buf, 1, sizeof buf, f)) > 0) r.append(buf, n);
        fclose(f);
        for (int depth : {8, 16}) {
            Doc d = makeDoc(400, 300, 4, depth, false), before = d;
            resetDescriptor(plugInDialogDontDisplay);
            gParams.descriptor = hNew(int32(r.size())); memcpy(hLock(gParams.descriptor, false), r.data(), r.size());
            const int16 res = runFilter(entry, d);
            printf("Replay %d Bit: result=%d %s\n", depth, res, error().c_str());
            CHECK(res == 0, "echte App laeuft ohne Fenster");
            CHECK(d.px != before.px, "Pixel im Maskenbereich geaendert");
            bool same = true;
            for (int y = 0; y < 300; ++y) for (int x = 0; x < 400; ++x)
                if (x < 60 || y < 60 || x >= 340 || y >= 240) same &= !memcmp(d.at(x, y, 0), before.at(x, y, 0), size_t(4 * d.bps()));
            CHECK(same, "Pixel ausserhalb bitgenau unveraendert");
        }
        return gFailures != 0;
    }

    puts("16-Bit-Umrechnung");
    bool exact = true;
    for (uint32_t v = 0; v <= 32768; ++v) exact &= lair::photoshopFrom16(lair::photoshopTo16(uint16_t(v))) == v;
    CHECK(exact, "alle 32769 Werte verlustfrei");

    for (int depth : {8, 16}) for (int planes : {3, 4}) for (bool sel : {false, true}) {
        printf("%d Bit, %d Kanaele, Auswahl=%d\n", depth, planes, sel);
        Doc d = makeDoc(1237, 911, planes, depth, sel), before = d;
        resetDescriptor(plugInDialogDontDisplay);
        mode("identity");
        CHECK(runFilter(entry, d) == 0 && d.px == before.px, "Durchreichen bitgenau");
        resetDescriptor(plugInDialogDontDisplay);
        mode("invert");
        const int16 r = runFilter(entry, d);
        bool good = r == 0;
        for (int y = 0; y < d.h && good; ++y) for (int x = 0; x < d.w && good; ++x) {
            const bool inside = !sel || d.sel[size_t(y) * d.w + x];
            for (int c = 0; c < planes; ++c) {
                int a, b;
                if (depth == 8) { a = *before.at(x, y, c); b = *d.at(x, y, c); }
                else { uint16_t s, t; memcpy(&s, before.at(x, y, c), 2); memcpy(&t, d.at(x, y, c), 2); a = s; b = t; }
                const int want = (inside && c < 3) ? (depth == 8 ? 255 : 32768) - a : a;
                if (abs(b - want) > (depth == 8 ? 0 : 1)) good = false;
            }
        }
        CHECK(good, "Aenderung kommt an, Alpha und Umgebung unveraendert");
        CHECK(gParams.descriptor && hSize(gParams.descriptor) > 0, "Rezept im Deskriptor");
    }

    puts("Smartfilter");
    Doc d = makeDoc(200, 150, 4, 8, false), before = d;
    resetDescriptor(plugInDialogDontDisplay);
    mode("report");                                       // Rezept meldet, wie die App gestartet wurde
    runFilter(entry, d);
    CHECK(std::string(hLock(gParams.descriptor, false)) == "window:none", "erster Aufruf mit Fenster");
    runFilter(entry, d);
    CHECK(std::string(hLock(gParams.descriptor, false)) == "headless:window:none", "Neuberechnung ohne Fenster, Rezept uebergeben");
    gParams.playInfo = plugInDialogDisplay;
    runFilter(entry, d);
    CHECK(std::string(hLock(gParams.descriptor, false)) == "window:headless:window:none", "Doppelklick oeffnet Fenster mit Rezept");

    puts("Abbruch und Fehler");
    d = before; resetDescriptor(plugInDialogDontDisplay);
    mode("cancel");
    CHECK(runFilter(entry, d) == -128 && d.px == before.px && !gParams.descriptor, "Abbrechen = userCanceled, nichts geaendert");
    mode("hang");
    auto t0 = std::chrono::steady_clock::now();
    const int16 r = runFilter(entry, d, 600);
    const double s = std::chrono::duration<double>(std::chrono::steady_clock::now() - t0).count();
    CHECK(r == -128 && s < 4, "Esc in Photoshop beendet die App");
    CHECK(system("pgrep -f 'fake_apps/Pinselo.app' >/dev/null") != 0, "kein Prozess bleibt zurueck");
    mode("error");
    CHECK(runFilter(entry, d) == -30904 && error() == "Testfehler", "Fehlertext erreicht Photoshop");
    mode("crash");
    CHECK(runFilter(entry, d) == -30904 && error().find("unerwartet") != std::string::npos && d.px == before.px, "Absturz wird als Fehler gemeldet");
    mode("wrongsize");
    CHECK(runFilter(entry, d) == -30904 && d.px == before.px, "falsche Bildgroesse abgelehnt");
    resetDescriptor(plugInDialogSilent);
    CHECK(runFilter(entry, d) == 0 && d.px == before.px, "stiller Lauf ohne Rezept aendert nichts");

    printf("\n%s (%d Fehler)\n", gFailures ? "FEHLGESCHLAGEN" : "ALLE TESTS OK", gFailures);
    return gFailures != 0;
}

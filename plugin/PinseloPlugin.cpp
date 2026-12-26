// Pinselo: Photoshop-Filter, der das Bild an die externe Retusche-App übergibt.
//
// Ablauf (alles in filterSelectorStart):
//   Pixel + Auswahl lesen -> TIFF in ein privates Temp-Verzeichnis -> App starten und
//   warten -> Ergebnis-TIFF lesen -> Pixel zurückschreiben.
// Das Rezept der App (Masken, Regler) landet im Aktions-Deskriptor. Photoshop speichert
// ihn im Smartfilter. Rendert Photoshop den Smartfilter neu, läuft die App ohne Fenster.

#include "PIDefines.h"
#include "PIFilter.h"

#include "ImageIOBridge.h"
#include "PluginTerminology.h"

#include <CoreFoundation/CoreFoundation.h>

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <csignal>
#include <cstring>
#include <fstream>
#include <iterator>
#include <stdexcept>
#include <string>
#include <vector>

#include <dirent.h>
#include <fcntl.h>
#include <pwd.h>
#include <spawn.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

extern char** environ;

namespace {

constexpr int16 kNoErr = 0;
constexpr int16 kUserCanceled = -128;
constexpr int16 kReportString = -30904;      // errReportString
constexpr int kExitApply = 0;                // Vertrag mit App.swift
constexpr int kExitCancel = 2;
constexpr int64_t kStripBytes = 16 * 1024 * 1024;

FilterRecordPtr gFR = nullptr;
std::string gPendingRecipe;                  // von Start nach Finish

struct HostError {                           // Fehlercode des Hosts unverändert weiterreichen
    int16 code;
};

// ---------------------------------------------------------------- Hilfen

std::string readFile(const std::string& path) {
    std::ifstream in(path, std::ios::binary);
    return std::string(std::istreambuf_iterator<char>(in), std::istreambuf_iterator<char>());
}

void writeFile(const std::string& path, const std::string& text) {
    std::ofstream out(path, std::ios::binary);
    out << text;
    out.close();
    if (!out) throw std::runtime_error("Temporäre Datei konnte nicht geschrieben werden.");
}


// Privates Verzeichnis (0700), wird samt Inhalt beim Verlassen gelöscht.
class SessionDir {
public:
    SessionDir() {
        char base[1024] = {0};
        if (confstr(_CS_DARWIN_USER_TEMP_DIR, base, sizeof base) == 0) strcpy(base, "/tmp/");
        std::string tpl = std::string(base) + "PinseloPlugin.XXXXXX";
        std::vector<char> buffer(tpl.begin(), tpl.end());
        buffer.push_back('\0');
        if (!mkdtemp(buffer.data()))
            throw std::runtime_error("Temporäres Verzeichnis konnte nicht angelegt werden.");
        path_ = buffer.data();
    }
    ~SessionDir() {
        if (DIR* dir = opendir(path_.c_str())) {
            while (dirent* entry = readdir(dir)) {
                const std::string name = entry->d_name;
                if (name != "." && name != "..") unlink((path_ + "/" + name).c_str());
            }
            closedir(dir);
        }
        rmdir(path_.c_str());
    }
    SessionDir(const SessionDir&) = delete;
    SessionDir& operator=(const SessionDir&) = delete;
    std::string file(const char* name) const { return path_ + "/" + name; }
    const std::string& path() const { return path_; }
private:
    std::string path_;
};

void setErrorString(const std::string& utf8) {
    if (!gFR->errorString) return;
    auto* out = reinterpret_cast<unsigned char*>(gFR->errorString);
    out[0] = 0;
    CFStringRef s = CFStringCreateWithBytes(nullptr, reinterpret_cast<const UInt8*>(utf8.data()),
                                            CFIndex(utf8.size()), kCFStringEncodingUTF8, false);
    if (!s) return;
    CFIndex used = 0;
    CFStringGetBytes(s, CFRangeMake(0, CFStringGetLength(s)), kCFStringEncodingMacRoman, '?', false,
                     out + 1, 255, &used);
    out[0] = static_cast<unsigned char>(used);
    CFRelease(s);
}

// ---------------------------------------------------------------- Geometrie

struct Box {
    int32_t top = 0, left = 0, bottom = 0, right = 0;
    int32_t width() const { return right - left; }
    int32_t height() const { return bottom - top; }
};

bool big() { return gFR->bigDocumentData != nullptr; }

template <typename R>
void assign(R& rect, const Box& b) {
    using T = decltype(rect.top);
    rect.top = T(b.top); rect.left = T(b.left); rect.bottom = T(b.bottom); rect.right = T(b.right);
}

template <typename R>
Box toBox(const R& r) { return Box{int32_t(r.top), int32_t(r.left), int32_t(r.bottom), int32_t(r.right)}; }

Box imageBounds() {
    if (big()) return Box{0, 0, gFR->bigDocumentData->imageSize32.v, gFR->bigDocumentData->imageSize32.h};
    return Box{0, 0, gFR->imageSize.v, gFR->imageSize.h};
}
Box filterBounds() { return big() ? toBox(gFR->bigDocumentData->filterRect32) : toBox(gFR->filterRect); }
void setInRect(const Box& b) { if (big()) assign(gFR->bigDocumentData->inRect32, b); else assign(gFR->inRect, b); }
void setOutRect(const Box& b) { if (big()) assign(gFR->bigDocumentData->outRect32, b); else assign(gFR->outRect, b); }
void setMaskRect(const Box& b) { if (big()) assign(gFR->bigDocumentData->maskRect32, b); else assign(gFR->maskRect, b); }

void clearRects() { setInRect({}); setOutRect({}); setMaskRect({}); }

void advance() {
    if (!gFR->advanceState) throw std::runtime_error("Diese Photoshop-Version wird nicht unterstützt.");
    const OSErr err = gFR->advanceState();
    if (err != 0) throw HostError{int16(err)};
}

void progress(int64_t done, int64_t total) {
    if (gFR->progressProc && total > 0) gFR->progressProc(int32(done * 1000 / total), 1000);
    if (gFR->abortProc && gFR->abortProc()) throw HostError{kUserCanceled};
}

int32_t stripRows(int64_t rowBytes) {
    return int32_t(std::max<int64_t>(1, std::min<int64_t>(4096, kStripBytes / std::max<int64_t>(1, rowBytes))));
}

// ---------------------------------------------------------------- Pixel lesen / schreiben

// Liest das gesamte Bild, auch außerhalb der Auswahl: Inpainting braucht den Kontext.
void readPixels(lair::Raster& rgb, lair::Raster& alpha) {
    const Box image = imageBounds();
    const int bytes = gFR->depth / 8;
    const bool hasAlpha = gFR->inTransparencyMask > 0 && gFR->inLayerPlanes >= 3;
    const int planes = hasAlpha ? 4 : 3;      // Ebenenkanäle, danach die Transparenz
    rgb.allocate(image.width(), image.height(), 3, gFR->depth);
    if (hasAlpha) alpha.allocate(image.width(), image.height(), 1, 8);

    const int32_t step = stripRows(int64_t(image.width()) * planes * bytes);
    for (int32_t y = 0; y < image.bottom; y += step) {
        const Box strip{y, 0, std::min(y + step, image.bottom), image.right};
        clearRects();
        setInRect(strip);
        gFR->inLoPlane = 0;
        gFR->inHiPlane = int16(planes - 1);
        advance();
        if (!gFR->inData) throw std::runtime_error("Photoshop hat keine Bilddaten geliefert.");
        for (int32_t r = strip.top; r < strip.bottom; ++r) {
            const uint8_t* src = static_cast<const uint8_t*>(gFR->inData) + int64_t(r - strip.top) * gFR->inRowBytes;
            uint8_t* a = hasAlpha ? alpha.row(r) : nullptr;
            if (bytes == 1) {
                uint8_t* dst = rgb.row(r);
                for (int32_t x = 0; x < image.right; ++x, src += planes, dst += 3) {
                    dst[0] = src[0]; dst[1] = src[1]; dst[2] = src[2];
                    if (a) a[x] = src[3];
                }
            } else {
                auto* s = reinterpret_cast<const uint16_t*>(src);
                auto* dst = reinterpret_cast<uint16_t*>(rgb.row(r));
                for (int32_t x = 0; x < image.right; ++x, s += planes, dst += 3) {
                    for (int c = 0; c < 3; ++c) dst[c] = lair::photoshopTo16(s[c]);
                    if (a) a[x] = uint8_t(lair::photoshopTo16(s[3]) >> 8);
                }
            }
        }
        progress(strip.bottom, image.bottom);
    }
}

// Die Auswahl liefert Photoshop immer mit 8 Bit, unabhängig von der Dokumenttiefe.
bool readSelection(lair::Raster& selection) {
    if (!gFR->haveMask) return false;
    const Box image = imageBounds();
    const Box area = filterBounds();          // außerhalb ist die Auswahl leer
    selection.allocate(image.width(), image.height(), 1, 8);
    const int32_t step = stripRows(area.width());
    for (int32_t y = area.top; y < area.bottom; y += step) {
        const Box strip{y, area.left, std::min(y + step, area.bottom), area.right};
        clearRects();
        // Einige Photoshop-Versionen liefern maskData nur zusammen mit Bilddaten.
        setInRect(strip);
        gFR->inLoPlane = gFR->inHiPlane = 0;
        setMaskRect(strip);
        advance();
        if (!gFR->maskData) throw std::runtime_error("Photoshop hat die Auswahl nicht geliefert.");
        for (int32_t r = strip.top; r < strip.bottom; ++r)
            memcpy(selection.row(r) + area.left,
                   static_cast<const uint8_t*>(gFR->maskData) + int64_t(r - strip.top) * gFR->maskRowBytes,
                   size_t(area.width()));
        progress(strip.bottom - area.top, area.height());
    }
    return true;
}

// Schreibt nur RGB. Transparenz bleibt unverändert, die Auswahl wendet Photoshop an (autoMask).
void writePixels(const lair::Raster& rgb) {
    const Box area = filterBounds();
    const int bytes = gFR->depth / 8;
    const int32_t step = stripRows(int64_t(area.width()) * 3 * bytes);
    for (int32_t y = area.top; y < area.bottom; y += step) {
        const Box strip{y, area.left, std::min(y + step, area.bottom), area.right};
        clearRects();
        setOutRect(strip);
        gFR->outLoPlane = 0;
        gFR->outHiPlane = 2;
        advance();
        if (!gFR->outData) throw std::runtime_error("Photoshop hat keinen Ausgabepuffer geliefert.");
        for (int32_t r = strip.top; r < strip.bottom; ++r) {
            uint8_t* dst = static_cast<uint8_t*>(gFR->outData) + int64_t(r - strip.top) * gFR->outRowBytes;
            const uint8_t* src = rgb.row(r) + size_t(area.left) * 3 * bytes;
            if (bytes == 1) {
                memcpy(dst, src, size_t(area.width()) * 3);
            } else {
                auto* s = reinterpret_cast<const uint16_t*>(src);
                auto* d = reinterpret_cast<uint16_t*>(dst);
                for (int64_t i = 0; i < int64_t(area.width()) * 3; ++i) d[i] = lair::photoshopFrom16(s[i]);
            }
        }
        progress(strip.bottom - area.top, area.height());
    }
    clearRects();                             // den letzten Streifen übernimmt Photoshop nach der Rückkehr
}

std::vector<uint8_t> readICC() {
    std::vector<uint8_t> icc;
    if (gFR->canUseICCProfiles && gFR->iCCprofileData && gFR->iCCprofileSize > 0 && gFR->handleProcs) {
        if (Ptr p = gFR->handleProcs->lockProc(gFR->iCCprofileData, false)) {
            auto* bytes = reinterpret_cast<const uint8_t*>(p);
            icc.assign(bytes, bytes + gFR->iCCprofileSize);
        }
        gFR->handleProcs->unlockProc(gFR->iCCprofileData);
    }
    return icc;
}

// ---------------------------------------------------------------- Smartfilter-Rezept

std::string readRecipe() {
    std::string recipe;
    PIDescriptorParameters* params = gFR->descriptorParameters;
    if (!params || !params->descriptor || !params->readDescriptorProcs || !gFR->handleProcs) return recipe;
    ReadDescriptorProcs* procs = params->readDescriptorProcs;
    DescriptorKeyID wanted[] = {lairKeyRecipe, 0};
    PIReadDescriptor token = procs->openReadDescriptorProc(params->descriptor, wanted);
    if (!token) return recipe;
    DescriptorKeyID key = 0;
    DescriptorTypeID type = 0;
    int32 flags = 0;
    while (procs->getKeyProc(token, &key, &type, &flags)) {
        if (key != lairKeyRecipe) continue;
        Handle text = nullptr;
        if (procs->getTextProc(token, &text) == 0 && text) {
            const int32 size = gFR->handleProcs->getSizeProc(text);
            if (Ptr p = gFR->handleProcs->lockProc(text, false)) recipe.assign(p, size_t(size));
            gFR->handleProcs->unlockProc(text);
            gFR->handleProcs->disposeProc(text);
        }
    }
    procs->closeReadDescriptorProc(token);
    return recipe;
}

void writeRecipe(const std::string& recipe) {
    PIDescriptorParameters* params = gFR->descriptorParameters;
    if (recipe.empty() || !params || !params->writeDescriptorProcs || !gFR->handleProcs) return;
    WriteDescriptorProcs* procs = params->writeDescriptorProcs;
    Handle text = gFR->handleProcs->newProc(int32(recipe.size()));
    if (!text) return;
    if (Ptr p = gFR->handleProcs->lockProc(text, false)) memcpy(p, recipe.data(), recipe.size());
    gFR->handleProcs->unlockProc(text);

    PIWriteDescriptor token = procs->openWriteDescriptorProc();
    if (!token) { gFR->handleProcs->disposeProc(text); return; }
    procs->putTextProc(token, lairKeyRecipe, text);
    // 'text' wird bewusst nicht freigegeben: Das SDK legt nicht fest, ob der Host das Handle
    // übernimmt. Ein kleines Leck je Anwendung ist harmlos, ein Double-Free nicht.
    PIDescriptorHandle descriptor = nullptr;
    if (procs->closeWriteDescriptorProc(token, &descriptor) == 0 && descriptor) {
        if (params->descriptor) gFR->handleProcs->disposeProc(params->descriptor);
        params->descriptor = descriptor;
        params->recordInfo = plugInDialogOptional;
    }
}

// Fenster zeigen? Mit gespeichertem Rezept entscheidet Photoshop (Doppelklick auf den
// Smartfilter = anzeigen, Neuberechnung = nicht anzeigen).
bool wantsWindow(const std::string& recipe) {
    const PIDescriptorParameters* params = gFR->descriptorParameters;
    if (!params) return true;
    if (recipe.empty()) return params->playInfo != plugInDialogSilent;
    return params->playInfo == plugInDialogDisplay;
}

// ---------------------------------------------------------------- Externe App

std::string locateApp() {
    const std::string binary = "/Pinselo.app/Contents/MacOS/Pinselo";
    std::vector<std::string> roots;
    if (const char* overridden = getenv("PINSELO_APP_DIR")) roots.push_back(overridden);
    roots.push_back("/Applications");
    if (const passwd* pw = getpwuid(getuid())) roots.push_back(std::string(pw->pw_dir) + "/Applications");
    for (const std::string& root : roots)
        if (access((root + binary).c_str(), X_OK) == 0) return root + binary;
    throw std::runtime_error("Bitte zuerst „Pinselo“ in den Ordner Programme legen.");
}

class ChildProcess {
public:
    ChildProcess(const std::string& app, const SessionDir& session, bool headless) {
        std::vector<std::string> args = {app, "--session", session.path()};
        if (headless) args.push_back("--headless");
        std::vector<char*> argv;
        for (std::string& a : args) argv.push_back(a.data());
        argv.push_back(nullptr);

        posix_spawn_file_actions_t files;
        posix_spawn_file_actions_init(&files);
        const std::string log = session.file("app.log");
        posix_spawn_file_actions_addopen(&files, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
        posix_spawn_file_actions_addopen(&files, STDOUT_FILENO, log.c_str(), O_WRONLY | O_CREAT | O_TRUNC, 0600);
        posix_spawn_file_actions_adddup2(&files, STDOUT_FILENO, STDERR_FILENO);

        // Keine Photoshop-Dateideskriptoren vererben, Signale zurücksetzen.
        posix_spawnattr_t attr;
        posix_spawnattr_init(&attr);
        sigset_t none, all;
        sigemptyset(&none);
        sigfillset(&all);
        posix_spawnattr_setsigmask(&attr, &none);
        posix_spawnattr_setsigdefault(&attr, &all);
        posix_spawnattr_setflags(&attr, short(POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK |
                                              POSIX_SPAWN_SETSIGDEF));
        const int err = posix_spawn(&pid_, app.c_str(), &files, &attr, argv.data(), environ);
        posix_spawnattr_destroy(&attr);
        posix_spawn_file_actions_destroy(&files);
        if (err != 0) {
            pid_ = -1;
            throw std::runtime_error(std::string("Die Retusche-App konnte nicht starten: ") + strerror(err));
        }
    }

    ~ChildProcess() {                          // greift auch bei Exceptions: nie Waisen zurücklassen
        if (pid_ <= 0) return;
        kill(pid_, SIGTERM);
        for (int i = 0; i < 40; ++i) {
            if (poll()) return;
            usleep(50 * 1000);
        }
        kill(pid_, SIGKILL);
        while (waitpid(pid_, nullptr, 0) < 0 && errno == EINTR) {}
    }

    // Wartet und lässt Photoshop dabei Ereignisse verarbeiten. Liefert den Exit-Code.
    int wait() {
        while (!poll()) {
            if (gFR->abortProc && gFR->abortProc()) throw HostError{kUserCanceled};
            usleep(50 * 1000);
        }
        return WIFEXITED(status_) ? WEXITSTATUS(status_) : 128 + WTERMSIG(status_);
    }

    ChildProcess(const ChildProcess&) = delete;
    ChildProcess& operator=(const ChildProcess&) = delete;

private:
    bool poll() {
        const pid_t r = waitpid(pid_, &status_, WNOHANG);
        if (r == 0 || (r < 0 && errno == EINTR)) return false;
        if (r < 0) status_ = 1 << 8;           // Status verloren: als Fehler werten
        pid_ = -1;
        return true;
    }
    pid_t pid_ = -1;
    int status_ = 0;
};

// Log für die Fehlersuche aufheben, die Sitzungsdateien werden ja gelöscht.
void keepLog(const SessionDir& session) {
    if (const passwd* pw = getpwuid(getuid())) {
        std::ofstream out(std::string(pw->pw_dir) + "/Library/Logs/PinseloPlugin.log", std::ios::binary);
        out << readFile(session.file("app.log"));
    }
}

// ---------------------------------------------------------------- Selektoren

void doPrepare() {
    gPendingRecipe.clear();
}

void doStart() {
    gPendingRecipe.clear();
    if (gFR->depth != 8 && gFR->depth != 16)
        throw std::runtime_error("Bitte das Dokument auf 8 oder 16 Bit pro Kanal umstellen.");
    if (gFR->planes < 3)
        throw std::runtime_error("Der Filter arbeitet auf RGB-Ebenen, nicht auf Masken oder Kanälen.");

    const std::string app = locateApp();
    const std::string recipe = readRecipe();
    const bool window = wantsWindow(recipe);
    if (!window && recipe.empty()) { clearRects(); return; }   // stiller Lauf ohne Rezept: nichts zu tun

    SessionDir session;
    int width = 0, height = 0;
    {
        lair::Raster rgb, alpha, selection;
        readPixels(rgb, alpha);
        const bool selected = readSelection(selection);
        clearRects();
        lair::writeTiff(session.file("input.tif"), rgb, readICC());
        if (!alpha.pixels.empty()) lair::writeTiff(session.file("alpha.tif"), alpha, {});
        if (selected) lair::writeTiff(session.file("selection.tif"), selection, {});
        width = rgb.width;
        height = rgb.height;
    }                                          // Speicher freigeben, bevor das KI-Modell lädt
    if (!recipe.empty()) writeFile(session.file("recipe.json"), recipe);

    int code = 0;
    {
        ChildProcess child(app, session, !window);
        code = child.wait();
    }
    if (code == kExitCancel) throw HostError{kUserCanceled};
    if (code != kExitApply) {
        keepLog(session);
        const std::string message = readFile(session.file("error.txt"));
        throw std::runtime_error(message.empty()
            ? "Die Retusche-App wurde unerwartet beendet. Details: ~/Library/Logs/PinseloPlugin.log"
            : message);
    }

    const lair::Raster result = lair::readTiffRGB(session.file("output.tif"));
    if (result.width != width || result.height != height || result.bits != gFR->depth)
        throw std::runtime_error("Das Ergebnisbild passt nicht zum Dokument.");
    writePixels(result);
    gPendingRecipe = readFile(session.file("recipe_out.json"));
}

void doFinish() {
    writeRecipe(gPendingRecipe);
    gPendingRecipe.clear();
}

void doAbout() {
    CFUserNotificationDisplayNotice(0, kCFUserNotificationNoteAlertLevel, nullptr, nullptr, nullptr,
        CFSTR("Pinselo"), CFSTR("Pinselo\nLokale KI-Retusche ohne Cloud."), nullptr);
}

}  // namespace

DLLExport __attribute__((visibility("default"))) MACPASCAL void PluginMain(
    const int16 selector, FilterRecordPtr filterRecord, intptr_t* /*data*/, int16* result) {
    *result = kNoErr;
    if (selector == filterSelectorAbout) {     // hier ist filterRecord kein FilterRecord
        doAbout();
        return;
    }
    gFR = filterRecord;
    try {
        if (big()) gFR->bigDocumentData->PluginUsing32BitCoordinates = true;
        switch (selector) {
            case filterSelectorParameters: break;
            case filterSelectorPrepare:    doPrepare(); break;
            case filterSelectorStart:      doStart(); break;
            case filterSelectorContinue:   clearRects(); break;
            case filterSelectorFinish:     doFinish(); break;
            default:                       *result = filterBadParameters; break;
        }
    } catch (const HostError& e) {
        clearRects();
        *result = e.code;
    } catch (const std::exception& e) {        // Exceptions dürfen Photoshop nie erreichen
        clearRects();
        setErrorString(e.what());
        *result = kReportString;
    } catch (...) {
        clearRects();
        setErrorString("Unbekannter Fehler in Pinselo.");
        *result = kReportString;
    }
    gFR = nullptr;
}

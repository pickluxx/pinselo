// TEST-ERSATZ für das Adobe Photoshop SDK. Eigenständig geschrieben, nur die vom Plugin
// benutzten Felder. Das Speicherlayout entspricht NICHT dem echten FilterRecord:
// Ein damit gebautes Plugin funktioniert nur mit tests/mock_host.cpp.
#pragma once
#include <CoreServices/CoreServices.h>
#include <cstdint>

#ifndef MACPASCAL
#define MACPASCAL
#endif
typedef int16_t int16;
typedef int32_t int32;
typedef uint32_t uint32;

struct VPoint { int32 v, h; };
struct VRect { int32 top, left, bottom, right; };

enum { filterSelectorAbout, filterSelectorParameters, filterSelectorPrepare,
       filterSelectorStart, filterSelectorContinue, filterSelectorFinish };
#define filterBadParameters -30100

typedef Boolean (*TestAbortProc)();
typedef void (*ProgressProc)(int32, int32);
typedef OSErr (*AdvanceStateProc)();

struct HandleProcs {
    Handle (*newProc)(int32);
    void (*disposeProc)(Handle);
    int32 (*getSizeProc)(Handle);
    Ptr (*lockProc)(Handle, Boolean);
    void (*unlockProc)(Handle);
};

typedef uint32 DescriptorKeyID;
typedef uint32 DescriptorTypeID;
typedef Handle PIDescriptorHandle;
typedef struct OpaqueWrite* PIWriteDescriptor;
typedef struct OpaqueRead* PIReadDescriptor;
enum { plugInDialogOptional, plugInDialogRequired, plugInDialogNone };
enum { plugInDialogDontDisplay, plugInDialogDisplay, plugInDialogSilent };

struct WriteDescriptorProcs {
    PIWriteDescriptor (*openWriteDescriptorProc)();
    OSErr (*closeWriteDescriptorProc)(PIWriteDescriptor, PIDescriptorHandle*);
    OSErr (*putTextProc)(PIWriteDescriptor, DescriptorKeyID, Handle);
};
struct ReadDescriptorProcs {
    PIReadDescriptor (*openReadDescriptorProc)(PIDescriptorHandle, DescriptorKeyID*);
    OSErr (*closeReadDescriptorProc)(PIReadDescriptor);
    Boolean (*getKeyProc)(PIReadDescriptor, DescriptorKeyID*, DescriptorTypeID*, int32*);
    OSErr (*getTextProc)(PIReadDescriptor, Handle*);
};
struct PIDescriptorParameters {
    int16 playInfo, recordInfo;
    PIDescriptorHandle descriptor;
    WriteDescriptorProcs* writeDescriptorProcs;
    ReadDescriptorProcs* readDescriptorProcs;
};

struct BigDocumentStruct {
    int32 PluginUsing32BitCoordinates;
    VPoint imageSize32;
    VRect filterRect32, inRect32, outRect32, maskRect32;
};

struct FilterRecord {
    TestAbortProc abortProc;
    ProgressProc progressProc;
    Point imageSize;
    int16 planes;
    Rect filterRect, inRect, outRect, maskRect;
    int16 inLoPlane, inHiPlane, outLoPlane, outHiPlane;
    void* inData; int32 inRowBytes;
    void* outData; int32 outRowBytes;
    void* maskData; int32 maskRowBytes;
    Boolean haveMask;
    HandleProcs* handleProcs;
    AdvanceStateProc advanceState;
    int16 inLayerPlanes, inTransparencyMask;
    PIDescriptorParameters* descriptorParameters;
    Str255* errorString;
    int32 depth;
    Handle iCCprofileData; int32 iCCprofileSize; int32 canUseICCProfiles;
    BigDocumentStruct* bigDocumentData;
};
typedef FilterRecord* FilterRecordPtr;

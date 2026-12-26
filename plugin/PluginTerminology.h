// Gemeinsame Konstanten für PinseloPlugin.cpp (Clang) und PinseloPlugin.r (Rez).
#ifndef PINSELO_TERMINOLOGY_H
#define PINSELO_TERMINOLOGY_H

#define lairPluginName   "Pinselo"
#define lairVendorName   "Pinselo"

#define lairResourceID   16000
#define lairSuiteID      'LAIR'
#define lairClassID      'LAIR'
#define lairEventID      'laRt'
#define lairUniqueID     "6f0a3d0e-54e1-4d0f-9a55-2c1b7f3f6e21"

// Einziger Skript-Parameter: das Rezept (ASCII-JSON mit Masken und Reglerwerten).
// Photoshop speichert ihn im Smartfilter und in Aktionen.
#define lairKeyRecipe    'laRc'

#endif

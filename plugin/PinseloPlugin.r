// PiPL + aete für "Filter > Pinselo > Pinselo...".
// CMake ruft Rez mit -d __PIMac__=1 auf; PIDefines.h wird deshalb nicht benötigt.

#include <Carbon.r>          // Apple: 'aete'-Template
#include "PIGeneral.r"       // Adobe: PiPL-Template
#include "PluginTerminology.h"

resource 'PiPL' (lairResourceID, lairPluginName, purgeable)
{
    {
        Kind { Filter },
        Name { lairPluginName "..." },
        Category { lairVendorName },
        Version { (latestFilterVersion << 16) | latestFilterSubVersion },

        // Universal Binary: beide Einstiegspunkte in einer Ressource.
        CodeMacARM64 { "PluginMain" },
        CodeMacIntel64 { "PluginMain" },

        SupportedModes
        {
            noBitmap, noGrayScale,
            noIndexedColor, doesSupportRGBColor,
            noCMYKColor, noHSLColor,
            noHSBColor, noMultichannel,
            noDuotone, noLABColor
        },

        // RGB 8 Bit und RGB 16 Bit. 32 Bit (RGB96Mode) bleibt ausgegraut.
        EnableInfo { "in (PSHOP_ImageMode, RGBMode, RGB48Mode)" },

        PlugInMaxSize { 300000, 300000 },

        // Smartfilter-Unterstützung
        FilterLayerSupport { doesSupportFilterLayers },

        HasTerminology
        {
            lairClassID,
            lairEventID,
            lairResourceID,
            lairUniqueID
        },

        // Reihenfolge fest vorgegeben, 7 Fälle. Photoshop übergibt unverrechnete
        // Farbwerte (StraightData) und maskiert die Ausgabe selbst mit der Auswahl.
        FilterCaseInfo
        {
            {
                /* 1 Flaches Bild, keine Auswahl */
                inStraightData, outStraightData,
                doNotWriteOutsideSelection, doesNotFilterLayerMasks,
                doesNotWorkWithBlankData, copySourceToDestination,

                /* 2 Flaches Bild mit Auswahl */
                inStraightData, outStraightData,
                doNotWriteOutsideSelection, doesNotFilterLayerMasks,
                doesNotWorkWithBlankData, copySourceToDestination,

                /* 3 Schwebende Auswahl */
                inStraightData, outStraightData,
                doNotWriteOutsideSelection, doesNotFilterLayerMasks,
                doesNotWorkWithBlankData, copySourceToDestination,

                /* 4 Editierbare Transparenz, keine Auswahl */
                inStraightData, outStraightData,
                doNotWriteOutsideSelection, doesNotFilterLayerMasks,
                doesNotWorkWithBlankData, copySourceToDestination,

                /* 5 Editierbare Transparenz mit Auswahl */
                inStraightData, outStraightData,
                doNotWriteOutsideSelection, doesNotFilterLayerMasks,
                doesNotWorkWithBlankData, copySourceToDestination,

                /* 6 Geschützte Transparenz, keine Auswahl */
                inStraightData, outStraightData,
                doNotWriteOutsideSelection, doesNotFilterLayerMasks,
                doesNotWorkWithBlankData, copySourceToDestination,

                /* 7 Geschützte Transparenz mit Auswahl */
                inStraightData, outStraightData,
                doNotWriteOutsideSelection, doesNotFilterLayerMasks,
                doesNotWorkWithBlankData, copySourceToDestination
            }
        }
    }
};

// Skript-Wörterbuch. Ohne dieses speichert Photoshop das Rezept nicht im Smartfilter.
resource 'aete' (lairResourceID, lairPluginName " dictionary", purgeable)
{
    1, 0, english, roman,
    {
        lairVendorName, "Lokale KI-Retusche", lairSuiteID, 1, 1,
        {
            lairPluginName, "Lokale KI-Retusche",
            lairClassID, lairEventID,
            noReply, "",
            replyRequired, singleItem, notEnumerated, notTightBindingFunction,
            enumsAreConstants, enumListCanRepeat, replyIsValue, reserved,
            reserved, reserved, reserved, reserved,
            verbEvent, reserved, reserved, reserved,
            '#ImR', "",                       // direkter Parameter: das Bild
            directParamOptional, singleItem, enumerated, changesState,
            enumsAreConstants, enumListCanRepeat, directParamIsValue, directParamIsTarget,
            reserved, reserved, reserved, reserved,
            reserved, reserved, reserved, reserved,
            {
                "Recipe", lairKeyRecipe, 'TEXT', "Retusche-Schritte als JSON",
                optional, singleItem, notEnumerated, reserved,
                enumsAreConstants, enumListCanRepeat, paramIsValue, notParamIsTarget,
                reserved, reserved, reserved, reserved,
                prepositionParam, notFeminine, notMasculine, singular
            }
        },
        { },
        { },
        { }
    }
};

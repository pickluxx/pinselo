// TEST-ERSATZ für Adobes PiPL-Template (eigenständig geschrieben, nur benutzte Eigenschaften).
#define latestFilterVersion 4
#define latestFilterSubVersion 0
type 'PiPL' {
    longint = 0;
    longint = $$CountOf(properties);
    wide array properties {
        switch {
            case Kind:
                literal longint = '8BIM'; key literal longint = 'kind'; longint = 0; longint = 4;
                literal longint Filter = '8BFM';
            case Name:
                literal longint = '8BIM'; key literal longint = 'name'; longint = 0;
                nameLen: longint = (nameEnd[$$ArrayIndex(properties)] - nameBegin[$$ArrayIndex(properties)]) / 8;
                nameBegin: pstring; align long; nameEnd:;
            case Category:
                literal longint = '8BIM'; key literal longint = 'catg'; longint = 0;
                longint = (catEnd[$$ArrayIndex(properties)] - catBegin[$$ArrayIndex(properties)]) / 8;
                catBegin: pstring; align long; catEnd:;
            case Version:
                literal longint = '8BIM'; key literal longint = 'vers'; longint = 0; longint = 4; longint;
            case CodeMacARM64:
                literal longint = '8BIM'; key literal longint = 'ma64'; longint = 0;
                longint = (armEnd[$$ArrayIndex(properties)] - armBegin[$$ArrayIndex(properties)]) / 8;
                armBegin: cstring; align long; armEnd:;
            case CodeMacIntel64:
                literal longint = '8BIM'; key literal longint = 'mi64'; longint = 0;
                longint = (intEnd[$$ArrayIndex(properties)] - intBegin[$$ArrayIndex(properties)]) / 8;
                intBegin: cstring; align long; intEnd:;
            case SupportedModes:
                literal longint = '8BIM'; key literal longint = 'mode'; longint = 0; longint = 4;
                boolean noBitmap, doesSupportBitmap;
                boolean noGrayScale, doesSupportGrayScale;
                boolean noIndexedColor, doesSupportIndexedColor;
                boolean noRGBColor, doesSupportRGBColor;
                boolean noCMYKColor, doesSupportCMYKColor;
                boolean noHSLColor, doesSupportHSLColor;
                boolean noHSBColor, doesSupportHSBColor;
                boolean noMultichannel, doesSupportMultichannel;
                boolean noDuotone, doesSupportDuotone;
                boolean noLABColor, doesSupportLABColor;
                align long;
            case EnableInfo:
                literal longint = '8BIM'; key literal longint = 'enbl'; longint = 0;
                longint = (enEnd[$$ArrayIndex(properties)] - enBegin[$$ArrayIndex(properties)]) / 8;
                enBegin: cstring; align long; enEnd:;
            case PlugInMaxSize:
                literal longint = '8BIM'; key literal longint = 'mxsz'; longint = 0; longint = 8; longint; longint;
            case FilterLayerSupport:
                literal longint = '8BIM'; key literal longint = 'fsup'; longint = 0; longint = 4;
                boolean noFilterLayers, doesSupportFilterLayers; align long;
            case HasTerminology:
                literal longint = '8BIM'; key literal longint = 'hstm'; longint = 0;
                longint = (termEnd[$$ArrayIndex(properties)] - termBegin[$$ArrayIndex(properties)]) / 8;
                termBegin: literal longint; literal longint; integer; cstring; align long; termEnd:;
            case FilterCaseInfo:
                literal longint = '8BIM'; key literal longint = 'fici'; longint = 0; longint = 28;
                array [7] {
                    byte inCantFilter = 0, inStraightData = 1;
                    byte outCantFilter = 0, outStraightData = 1;
                    fill bit[4];
                    boolean doNotWriteOutsideSelection, writeOutsideSelection;
                    boolean doesNotFilterLayerMasks, filtersLayerMasks;
                    boolean doesNotWorkWithBlankData, worksWithBlankData;
                    boolean copySourceToDestination, doNotCopySourceToDestination;
                    fill byte;
                };
        };
    };
};

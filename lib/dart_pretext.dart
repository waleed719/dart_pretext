/// A framework-agnostic text analysis and line-layout engine.
///
/// Supply a [Font] that can measure a string, call [prepare] once, then lay the
/// text out at any width as often as you like.
library;

export 'src/layout.dart';
export 'src/font.dart';
export 'src/analysis.dart'
    show
        WhiteSpaceMode,
        SegmentBreakKind,
        isProhibitedLineStart,
        isProhibitedLineEnd;
export 'src/measurement.dart'
    show
        EngineProfile,
        getEngineProfile,
        setEngineProfile,
        clearMeasurementCaches,
        setMeasurementCacheBudget,
        debugSegmentCacheSize;

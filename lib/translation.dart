/// Symbolic equations for Dart collection loops.
///
/// This is a source translation API. Check the Dart types separately. The
/// equations describe normal execution with finite, stable inputs, total
/// deterministic callbacks and ordinary SDK collection operations.
library;

export 'src/translation.dart'
    show CollectionEquation, UnsupportedTranslation, translateCollection;

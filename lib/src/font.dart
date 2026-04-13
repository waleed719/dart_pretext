/// An abstract font interface isolating text measurement from Flutter UI dependencies.
abstract class Font {
  /// Returns the pixel width of the given string segment when rendered with this font.
  double measureWidth(String seg);
}

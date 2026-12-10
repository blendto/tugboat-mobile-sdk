/// Controls which visible content is redacted from captured screenshots.
///
/// Every level except [explicitOnly] also redacts textures (video, camera)
/// and platform views (web views, maps): content the SDK cannot see into.
enum TugboatScreenshotMaskLevel {
  /// Redact only subtrees wrapped in `TugboatSensitive`.
  explicitOnly,

  /// Redact all text, editable fields, and media: `Image` widgets, decoration
  /// images (`DecorationImage`, such as `CircleAvatar.backgroundImage`),
  /// textures, platform views, and a `CustomPaint` with no child.
  ///
  /// Text with `TextOverflow.visible` is redacted where it paints, also past
  /// its box.
  allTextAndMedia,

  /// Redact all text and editable fields.
  allText,

  /// Redact non-actionable text while leaving control labels visible.
  allTextExceptActionable,

  /// Redact only inputs likely to contain private values.
  sensitiveInputsOnly,

  /// Redact non-asset images (such as `Image.network`, `Image.file`,
  /// `Image.memory`, or a `DecorationImage` with one of those providers) plus
  /// sensitive inputs, leaving text and bundled asset graphics visible.
  ///
  /// Custom-painted content is not classified by this mode; wrap it in
  /// `TugboatSensitive` when needed.
  nonAssetImagesOnly,
}

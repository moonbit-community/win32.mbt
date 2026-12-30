///|
/// Shared denial-of-service limits for library, CLI, fixtures, and fuzzing.
#derive(Debug, Eq)
pub(all) struct ParserLimits {
  max_file_size : Int32
  max_stream_size : Int32
  max_blob_size : Int32
  max_table_rows : Int32
  max_signature_depth : Int32
  max_attribute_depth : Int32
  max_generic_args : Int32
  max_single_allocation : Int32
}

///|
/// Defaults cover the 24,328,704-byte vendored maximum with explicit margin.
pub fn ParserLimits::default_for_winmd() -> ParserLimits {
  {
    max_file_size: 64 * 1024 * 1024,
    max_stream_size: 32 * 1024 * 1024,
    max_blob_size: 16 * 1024 * 1024,
    max_table_rows: 8 * 1024 * 1024,
    max_signature_depth: 128,
    max_attribute_depth: 128,
    max_generic_args: 4096,
    max_single_allocation: 64 * 1024 * 1024,
  }
}

///|
/// Override only the file-size budget; all other defaults remain identical.
pub fn ParserLimits::with_max_file_size(
  self : ParserLimits,
  value : Int32,
) -> ParserLimits {
  { ..self, max_file_size: value, }
}

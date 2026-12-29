///|
#derive(Debug, Eq)
pub(all) suberror BindgenError {
  BindgenError(String)
}

///|
fn[T] bindgen_fail(message : String) -> T raise BindgenError {
  raise BindgenError(message)
}

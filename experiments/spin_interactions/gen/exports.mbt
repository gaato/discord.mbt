// Keep the component ABI separate from the files produced by wit-bindgen.

///|
#doc(hidden)
#export_name("cabi_realloc")
pub fn cabi_realloc(
  offset : Int32,
  size : Int32,
  alignment : Int32,
  new_size : Int32,
) -> Int32 {
  mbt_ffi_cabi_realloc(offset, size, alignment, new_size)
}

///|
#doc(hidden)
#export_name("wasi:http/incoming-handler@0.2.6#handle")
pub fn handle(request : Int32, response_out : Int32) -> Unit {
  wasmExportHandle(request, response_out)
}

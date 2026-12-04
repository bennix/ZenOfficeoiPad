//! In-process iOS ABI for the existing workbook engine. No subprocess or Python runtime.
mod protocol {
    #![allow(dead_code)]
    include!(concat!(env!("CARGO_MANIFEST_DIR"), "/../../../apps/sheets/native/xlsx-engine/src/main.rs"));
    use std::cell::RefCell;
    thread_local! {
        static STATE: RefCell<(WorkbookSessions, RecalcCache)> = RefCell::new((WorkbookSessions::new(), RecalcCache::new()));
    }
    pub fn request(json: &str) -> String {
        STATE.with(|state| {
            let mut state = state.borrow_mut();
            let (sessions, cache) = &mut *state;
            serde_json::to_string(&handle_line(json, sessions, cache)).unwrap_or_else(|_| r#"{"ok":false,"error":{"message":"serialization failed"}}"#.into())
        })
    }
}
use std::ffi::{CStr, CString};
use std::os::raw::c_char;

/// Caller passes valid NUL-terminated UTF-8, and frees the result with ios_xlsx_free.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ios_xlsx_request(input: *const c_char) -> *mut c_char {
    if input.is_null() { return std::ptr::null_mut(); }
    let result = std::panic::catch_unwind(|| {
        let input = unsafe { CStr::from_ptr(input) }.to_str().unwrap_or("");
        protocol::request(input)
    }).unwrap_or_else(|_| r#"{"ok":false,"error":{"message":"workbook engine panic"}}"#.into());
    CString::new(result).unwrap().into_raw()
}
#[unsafe(no_mangle)]
pub unsafe extern "C" fn ios_xlsx_free(value: *mut c_char) {
    if !value.is_null() { drop(unsafe { CString::from_raw(value) }); }
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn invalid_requests_return_errors_without_unwinding_across_ffi() {
        let input = CString::new("not json").unwrap();
        let result = unsafe { ios_xlsx_request(input.as_ptr()) };
        assert!(!result.is_null());
        let json: serde_json::Value = serde_json::from_str(unsafe { CStr::from_ptr(result) }.to_str().unwrap()).unwrap();
        assert_eq!(json["ok"], false);
        unsafe { ios_xlsx_free(result) };
    }
}

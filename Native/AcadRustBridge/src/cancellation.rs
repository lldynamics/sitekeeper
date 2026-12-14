use std::io::{self, Read, Seek, SeekFrom};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::Arc;

#[derive(Clone, Default)]
pub struct SkCadCancellation(Arc<AtomicBool>);

impl SkCadCancellation {
    pub(crate) fn cancel(&self) {
        self.0.store(true, Ordering::Relaxed);
    }

    pub(crate) fn is_cancelled(&self) -> bool {
        self.0.load(Ordering::Relaxed)
    }

    #[inline]
    pub(crate) fn checkpoint(&self) {
        if self.is_cancelled() {
            // Some parsers recover from read errors or provide a void progress callback.
            // Unwind Rust frames without invoking the panic hook. The open boundary
            // catches this and returns Cancelled before anything crosses the C ABI.
            std::panic::resume_unwind(Box::new(Cancelled));
        }
    }
}

pub(crate) struct Cancelled;

pub(crate) struct CancellableStream<R> {
    stream: R,
    cancellation: SkCadCancellation,
}

impl<R> CancellableStream<R> {
    pub(crate) fn new(stream: R, cancellation: &SkCadCancellation) -> Self {
        Self {
            stream,
            cancellation: cancellation.clone(),
        }
    }
}

impl<R: Read> Read for CancellableStream<R> {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        self.cancellation.checkpoint();
        self.stream.read(buf)
    }
}

impl<R: Seek> Seek for CancellableStream<R> {
    fn seek(&mut self, from: SeekFrom) -> io::Result<u64> {
        self.cancellation.checkpoint();
        self.stream.seek(from)
    }
}

#[no_mangle]
pub extern "C" fn sk_cad_cancellation_create() -> *const SkCadCancellation {
    Box::into_raw(Box::new(SkCadCancellation::default()))
}

/// # Safety
/// The token must be null or a live pointer from `sk_cad_cancellation_create`.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_cancellation_request(token: *const SkCadCancellation) {
    if let Some(token) = unsafe { token.as_ref() } {
        token.cancel();
    }
}

/// # Safety
/// The token must be null or a live pointer from `sk_cad_cancellation_create`.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_cancellation_requested(token: *const SkCadCancellation) -> bool {
    unsafe { token.as_ref() }.is_some_and(SkCadCancellation::is_cancelled)
}

/// # Safety
/// A non-null token must come from `sk_cad_cancellation_create` and have no other users.
#[no_mangle]
pub unsafe extern "C" fn sk_cad_cancellation_free(token: *const SkCadCancellation) {
    if !token.is_null() {
        drop(unsafe { Box::from_raw(token.cast_mut()) });
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Cursor;
    use std::panic::{catch_unwind, AssertUnwindSafe};

    #[test]
    fn cancellation_stops_a_stream_that_has_already_started() {
        let cancellation = SkCadCancellation::default();
        let mut stream = CancellableStream::new(Cursor::new(b"drawing"), &cancellation);
        let mut byte = [0];
        stream.read_exact(&mut byte).unwrap();
        assert_eq!(byte, [b'd']);

        cancellation.cancel();
        let read = catch_unwind(AssertUnwindSafe(|| stream.read_exact(&mut byte))).unwrap_err();
        let seek = catch_unwind(AssertUnwindSafe(|| stream.seek(SeekFrom::Start(0)))).unwrap_err();
        assert!(read.is::<Cancelled>());
        assert!(seek.is::<Cancelled>());
        assert_eq!(stream.stream.position(), 1);
    }
}
